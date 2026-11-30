import {
  computeDailyStability,
  inferPreMortemCause,
  isNetworkDropRecovery,
} from './diagnosis.ts';
import { sendFcmAlerts } from './fcm.ts';

interface D1Database {
  prepare(query: string): D1PreparedStatement;
}

interface D1PreparedStatement {
  bind(...values: unknown[]): D1PreparedStatement;
  first<T = Record<string, unknown>>(): Promise<T | null>;
  all<T = Record<string, unknown>>(): Promise<{ results: T[] }>;
  run(): Promise<unknown>;
}

export interface Env {
  DB: D1Database;
  AGENT_TOKEN: string;
  CLIENT_TOKEN: string;
  FCM_PROJECT_ID?: string;
  FCM_CLIENT_EMAIL?: string;
  FCM_PRIVATE_KEY?: string;
}

interface NodeStatusRow {
  node_id: string;
  hostname: string;
  status: string;
  last_heartbeat_at: number;
  uptime_sec: number;
  cpu_percent: number;
  load_avg_1m: number;
  ram_percent: number;
  disk_root_percent: number;
  efivars_percent: number;
  temp_cpu_c: number;
  temp_ssd_c: number;
  temp_gpu_c: number;
  ac_online: number;
  battery_present: number;
  active_incident_id: string | null;
  power_off_retract_count?: number;
  containers_json?: string;
}

const SEVEN_DAYS_MS = 7 * 24 * 60 * 60 * 1000;
const ONE_HOUR_MS = 60 * 60 * 1000;
const TWO_HOURS_MS = 2 * ONE_HOUR_MS;
const HEARTBEAT_TIMEOUT_MS = 60_000;
const TERMINAL_CMD_MAX_LEN = 512;
const TERMINAL_OUTPUT_MAX_LEN = 32_768;
const TERMINAL_EXPIRE_MS = 60_000;

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const path = url.pathname;

    if (request.method === 'POST' && path === '/api/heartbeat') {
      if (!isAuthorized(request, env.AGENT_TOKEN)) return jsonResponse({ error: 'unauthorized' }, 401);
      return handleHeartbeat(request, env);
    }

    if (request.method === 'POST' && path === '/api/incident/post-mortem') {
      if (!isAuthorized(request, env.AGENT_TOKEN)) return jsonResponse({ error: 'unauthorized' }, 401);
      return handlePostMortem(request, env);
    }

    if (request.method === 'GET' && path === '/api/dashboard') {
      if (!isAuthorized(request, env.CLIENT_TOKEN)) return jsonResponse({ error: 'unauthorized' }, 401);
      return handleDashboard(url, env);
    }

    if (request.method === 'GET' && path === '/api/incidents') {
      if (!isAuthorized(request, env.CLIENT_TOKEN)) return jsonResponse({ error: 'unauthorized' }, 401);
      return handleIncidents(url, env);
    }

    if (request.method === 'POST' && path === '/api/devices/register') {
      if (!isAuthorized(request, env.CLIENT_TOKEN)) return jsonResponse({ error: 'unauthorized' }, 401);
      return handleRegisterDevice(request, env);
    }

    if (request.method === 'POST' && path === '/api/terminal/exec') {
      if (!isAuthorized(request, env.CLIENT_TOKEN)) return jsonResponse({ error: 'unauthorized' }, 401);
      return handleTerminalExec(request, env);
    }

    if (request.method === 'GET' && path === '/api/terminal/command') {
      if (!isAuthorized(request, env.CLIENT_TOKEN)) return jsonResponse({ error: 'unauthorized' }, 401);
      return handleTerminalGetCommand(url, env);
    }

    if (request.method === 'GET' && path === '/api/terminal/poll') {
      if (!isAuthorized(request, env.AGENT_TOKEN)) return jsonResponse({ error: 'unauthorized' }, 401);
      return handleTerminalPoll(url, env);
    }

    if (request.method === 'POST' && path === '/api/terminal/result') {
      if (!isAuthorized(request, env.AGENT_TOKEN)) return jsonResponse({ error: 'unauthorized' }, 401);
      return handleTerminalResult(request, env);
    }

    return jsonResponse({ error: 'not_found' }, 404);
  },

  async scheduled(event: unknown, env: Env): Promise<void> {
    const scheduledTime = (event as { scheduledTime?: number } | null)?.scheduledTime;
    const now = typeof scheduledTime === 'number' ? scheduledTime : Date.now();
    if (new Date(now).getUTCMinutes() === 0) {
      await env.DB.prepare(
        `DELETE FROM telemetry_points WHERE id IN (
           SELECT id FROM telemetry_points WHERE recorded_at < ? LIMIT 2000
         )`,
      )
        .bind(now - TWO_HOURS_MS)
        .run();
      await env.DB.prepare(
        `DELETE FROM terminal_commands WHERE id IN (
           SELECT id FROM terminal_commands WHERE created_at < ? LIMIT 500
         )`,
      )
        .bind(now - SEVEN_DAYS_MS)
        .run();
    }

    const staleBefore = now - HEARTBEAT_TIMEOUT_MS;
    const { results } = await env.DB.prepare(
      `SELECT * FROM node_status WHERE status = 'ONLINE' AND last_heartbeat_at < ?`,
    )
      .bind(staleBefore)
      .all<NodeStatusRow>();

    if (results.length === 0) return;

    for (const node of results) {
      const incidentId = `inc_${crypto.randomUUID().slice(0, 8)}`;
      const suspected = inferPreMortemCause(node);

      await env.DB.prepare(
        `INSERT INTO incidents (id, node_id, started_at, suspected_cause, last_temp_c, last_ram_percent, last_ac_online, is_resolved)
         VALUES (?, ?, ?, ?, ?, ?, ?, 0)`,
      )
        .bind(
          incidentId,
          node.node_id,
          node.last_heartbeat_at,
          suspected,
          node.temp_cpu_c,
          node.ram_percent,
          node.ac_online,
        )
        .run();

      await env.DB.prepare(
        `UPDATE node_status SET status = 'OFFLINE', active_incident_id = ? WHERE node_id = ? AND last_heartbeat_at < ?`,
      )
        .bind(incidentId, node.node_id, staleBefore)
        .run();

      await notifyDevices(env, {
        title: `ALERT: ${node.hostname} OFFLINE`,
        body: `Heartbeat lost. Suspected cause: ${suspected}`,
        data: {
          node_id: node.node_id,
          status: 'OFFLINE',
          incident_id: incidentId,
          suspected_cause: suspected,
          started_at: String(node.last_heartbeat_at),
        },
      });
    }
  },
};

async function handleHeartbeat(request: Request, env: Env): Promise<Response> {
  const body = (await request.json().catch(() => null)) as Record<string, unknown> | null;
  if (!body || typeof body.node_id !== 'string' || typeof body.uptime_sec !== 'number') {
    return jsonResponse({ error: 'invalid_payload' }, 400);
  }

  const now = Date.now();
  const nodeId = body.node_id;
  const hostname = typeof body.hostname === 'string' && body.hostname ? body.hostname : nodeId;
  const uptimeSec = Math.max(0, Math.floor(body.uptime_sec));
  const clientTs = typeof body.timestamp === 'number' ? body.timestamp : now;
  const latencyMs = Math.max(1, Math.min(5000, Math.abs(now - clientTs)));

  const existing = await env.DB.prepare(`SELECT * FROM node_status WHERE node_id = ?`)
    .bind(nodeId)
    .first<NodeStatusRow>();

  let activeIncidentId = existing?.active_incident_id ?? null;
  const offlineStartedAt =
    typeof body.offline_started_at === 'number' && body.offline_started_at > 0 && body.offline_started_at < now
      ? Math.floor(body.offline_started_at)
      : null;

  const staleThresholdMs = 2 * 60_000;
  let handledOfflineBuffer = false;

  // If node recovered from OFFLINE without rebooting, classify as NETWORK_OR_TUNNEL_DROP.
  if (existing && existing.status === 'OFFLINE' && activeIncidentId) {
    const downtimeSec = Math.max(0, Math.floor((now - existing.last_heartbeat_at) / 1000));
    if (isNetworkDropRecovery(uptimeSec, downtimeSec)) {
      const evidence = [
        `uptime_sec=${uptimeSec}s exceeded downtime=${downtimeSec}s (no OS reboot occurred)`,
      ];
      if (offlineStartedAt !== null) {
        evidence.push(`agent offline_buffer.json reconciled (started_at=${offlineStartedAt})`);
      }
      await env.DB.prepare(
        `UPDATE incidents
         SET ended_at = ?, duration_sec = ?, confirmed_cause = 'NETWORK_OR_TUNNEL_DROP',
             evidence_logs = ?, is_resolved = 1
         WHERE id = ?`,
      )
        .bind(now, downtimeSec, JSON.stringify(evidence), activeIncidentId)
        .run();

      await notifyDevices(env, {
        title: `RECOVERED: ${hostname}`,
        body: `Server stayed online; network/tunnel dropped for ${downtimeSec}s.`,
        data: {
          node_id: nodeId,
          status: 'ONLINE',
          incident_id: activeIncidentId,
          confirmed_cause: 'NETWORK_OR_TUNNEL_DROP',
        },
      });
      activeIncidentId = null;
      handledOfflineBuffer = true;
    }
  }

  // Reconcile any orphaned unresolved incidents (ended_at IS NULL) while node is sending live heartbeats.
  const { results: openIncidents } = await env.DB.prepare(
    `SELECT id, started_at, suspected_cause FROM incidents WHERE node_id = ? AND is_resolved = 0`,
  )
    .bind(nodeId)
    .all<{ id: string; started_at: number; suspected_cause: string }>();

  for (const open of openIncidents) {
    // Allow a 2-minute grace window for sentinel-postmortem.service right after a real reboot.
    if (open.id === activeIncidentId && uptimeSec < 120 && now - open.started_at < staleThresholdMs) {
      continue;
    }
    const durSec = Math.max(0, Math.floor((now - open.started_at) / 1000));
    const isNetDrop = isNetworkDropRecovery(uptimeSec, durSec);
    const cause = isNetDrop ? 'NETWORK_OR_TUNNEL_DROP' : open.suspected_cause;
    const ev = isNetDrop
      ? [`auto-reconciled: uptime_sec=${uptimeSec}s exceeded downtime=${durSec}s (no OS reboot)`]
      : ['auto-resolved: node online without boot post-mortem report'];

    await env.DB.prepare(
      `UPDATE incidents
       SET ended_at = ?, duration_sec = ?, confirmed_cause = ?, evidence_logs = ?, is_resolved = 1
       WHERE id = ?`,
    )
      .bind(now, durSec, cause, JSON.stringify(ev), open.id)
      .run();

    if (open.id === activeIncidentId) {
      activeIncidentId = null;
    }
    if (offlineStartedAt !== null && Math.abs(open.started_at - offlineStartedAt) < staleThresholdMs) {
      handledOfflineBuffer = true;
    }
  }

  if (offlineStartedAt !== null && !handledOfflineBuffer) {
    // Short local network drop (< 60s cron window) reported via agent offline_buffer.json (FR-AGT-03).
    const durationSec = Math.max(1, Math.floor((now - offlineStartedAt) / 1000));
    if (isNetworkDropRecovery(uptimeSec, durationSec)) {
      const dup = await env.DB.prepare(
        `SELECT id FROM incidents WHERE node_id = ? AND ABS(started_at - ?) < ? LIMIT 1`,
      )
        .bind(nodeId, offlineStartedAt, staleThresholdMs)
        .first<{ id: string }>();
      if (!dup) {
        const incidentId = `inc_${crypto.randomUUID().slice(0, 8)}`;
        await env.DB.prepare(
          `INSERT INTO incidents (id, node_id, started_at, ended_at, duration_sec, suspected_cause, confirmed_cause, evidence_logs, is_resolved)
           VALUES (?, ?, ?, ?, ?, 'SUSPECTED_POWER_LOSS', 'NETWORK_OR_TUNNEL_DROP', ?, 1)`,
        )
          .bind(
            incidentId,
            nodeId,
            offlineStartedAt,
            now,
            durationSec,
            JSON.stringify([
              `agent offline_buffer.json reconciled after ${durationSec}s network drop`,
              `uptime_sec=${uptimeSec}s continuous without OS reboot`,
            ]),
          )
          .run();
      }
    }
  }

  // Close stale open incident if post-mortem service never ran after reboot.
  if (existing && activeIncidentId && uptimeSec >= 180) {
    const inc = await env.DB.prepare(
      `SELECT started_at, suspected_cause FROM incidents WHERE id = ?`,
    )
      .bind(activeIncidentId)
      .first<{ started_at: number; suspected_cause: string }>();
    const startedAt = inc?.started_at ?? existing.last_heartbeat_at;
    const endedAt = Math.max(startedAt, now - uptimeSec * 1000);
    const durationSec = Math.max(0, Math.floor((endedAt - startedAt) / 1000));
    await env.DB.prepare(
      `UPDATE incidents
       SET ended_at = ?, duration_sec = ?, confirmed_cause = ?,
           evidence_logs = ?, is_resolved = 1
       WHERE id = ?`,
    )
      .bind(
        endedAt,
        durationSec,
        inc?.suspected_cause ?? 'SUSPECTED_POWER_LOSS',
        JSON.stringify(['auto-resolved: node online without boot post-mortem report']),
        activeIncidentId,
      )
      .run();
    activeIncidentId = null;
  }

  const containersJson = Array.isArray(body.containers)
    ? JSON.stringify(body.containers.slice(0, 64))
    : (existing?.containers_json ?? '[]');

  await env.DB.prepare(
    `INSERT INTO node_status (
        node_id, hostname, status, last_heartbeat_at, uptime_sec, cpu_percent, load_avg_1m,
        ram_percent, disk_root_percent, efivars_percent, temp_cpu_c, temp_ssd_c, temp_gpu_c,
        ac_online, battery_present, active_incident_id, containers_json
     ) VALUES (?, ?, 'ONLINE', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
     ON CONFLICT(node_id) DO UPDATE SET
        hostname = excluded.hostname,
        status = 'ONLINE',
        last_heartbeat_at = excluded.last_heartbeat_at,
        uptime_sec = excluded.uptime_sec,
        cpu_percent = excluded.cpu_percent,
        load_avg_1m = excluded.load_avg_1m,
        ram_percent = excluded.ram_percent,
        disk_root_percent = excluded.disk_root_percent,
        efivars_percent = excluded.efivars_percent,
        temp_cpu_c = excluded.temp_cpu_c,
        temp_ssd_c = excluded.temp_ssd_c,
        temp_gpu_c = excluded.temp_gpu_c,
        ac_online = excluded.ac_online,
        battery_present = excluded.battery_present,
        active_incident_id = excluded.active_incident_id,
        containers_json = excluded.containers_json`,
  )
    .bind(
      nodeId,
      hostname,
      now,
      uptimeSec,
      num(body.cpu_percent),
      num(body.load_avg_1m),
      num(body.ram_percent),
      num(body.disk_root_percent),
      num(body.efivars_percent),
      num(body.temp_cpu_c),
      num(body.temp_ssd_c),
      num(body.temp_gpu_c),
      body.ac_online ? 1 : 0,
      body.battery_present ? 1 : 0,
      activeIncidentId,
      containersJson,
    )
    .run();

  await env.DB.prepare(
    `INSERT INTO telemetry_points (node_id, recorded_at, cpu_percent, temp_cpu_c, latency_ms)
     VALUES (?, ?, ?, ?, ?)`,
  )
    .bind(nodeId, now, num(body.cpu_percent), num(body.temp_cpu_c), latencyMs)
    .run();

  return jsonResponse({ status: 'ack', server_time: now });
}

async function handlePostMortem(request: Request, env: Env): Promise<Response> {
  const body = (await request.json().catch(() => null)) as Record<string, unknown> | null;
  if (!body || typeof body.node_id !== 'string' || typeof body.confirmed_cause !== 'string') {
    return jsonResponse({ error: 'invalid_payload' }, 400);
  }

  const nodeId = body.node_id;
  const bootTime = typeof body.boot_time === 'number' ? body.boot_time : Date.now();
  const evidence = Array.isArray(body.evidence_logs) ? body.evidence_logs : [];
  const retractCount =
    typeof body.power_off_retract_count === 'number' && body.power_off_retract_count >= 0
      ? Math.floor(body.power_off_retract_count)
      : null;

  const incident = await env.DB.prepare(
    `SELECT * FROM incidents WHERE node_id = ? AND is_resolved = 0 ORDER BY started_at DESC LIMIT 1`,
  )
    .bind(nodeId)
    .first<{ id: string; started_at: number }>();

  let incidentId = incident?.id;
  if (incident) {
    const durationSec = Math.max(0, Math.floor((bootTime - incident.started_at) / 1000));
    await env.DB.prepare(
      `UPDATE incidents
       SET ended_at = ?, duration_sec = ?, confirmed_cause = ?, evidence_logs = ?, is_resolved = 1
       WHERE id = ?`,
    )
      .bind(bootTime, durationSec, body.confirmed_cause, JSON.stringify(evidence), incident.id)
      .run();
  } else {
    incidentId = `inc_${crypto.randomUUID().slice(0, 8)}`;
    await env.DB.prepare(
      `INSERT INTO incidents (id, node_id, started_at, ended_at, duration_sec, suspected_cause, confirmed_cause, evidence_logs, is_resolved)
       VALUES (?, ?, ?, ?, 0, 'SUSPECTED_POWER_LOSS', ?, ?, 1)`,
    )
      .bind(incidentId, nodeId, bootTime, bootTime, body.confirmed_cause, JSON.stringify(evidence))
      .run();
  }

  if (retractCount !== null) {
    await env.DB.prepare(
      `UPDATE node_status SET active_incident_id = NULL, power_off_retract_count = ? WHERE node_id = ?`,
    )
      .bind(retractCount, nodeId)
      .run();
  } else {
    await env.DB.prepare(`UPDATE node_status SET active_incident_id = NULL WHERE node_id = ?`)
      .bind(nodeId)
      .run();
  }

  await notifyDevices(env, {
    title: `RECOVERED: ${nodeId}`,
    body: `Post-mortem confirmed: ${body.confirmed_cause}`,
    data: {
      node_id: nodeId,
      status: 'ONLINE',
      incident_id: incidentId ?? '',
      confirmed_cause: body.confirmed_cause,
    },
  });

  return jsonResponse({ incident_id: incidentId, updated: true });
}

async function handleDashboard(url: URL, env: Env): Promise<Response> {
  const nodeId = url.searchParams.get('node_id') ?? 'dell-inspiron-01';
  const rawTz = url.searchParams.get('tz_offset_min');
  const parsedTz = rawTz !== null ? Number.parseInt(rawTz, 10) : 420;
  const tzOffsetMin = Number.isFinite(parsedTz) ? parsedTz : 420;
  const now = Date.now();

  const node = await env.DB.prepare(`SELECT * FROM node_status WHERE node_id = ?`)
    .bind(nodeId)
    .first<NodeStatusRow>();

  const effectiveNode = node
    ? {
        ...node,
        status:
          node.last_heartbeat_at > 0 && now - node.last_heartbeat_at <= HEARTBEAT_TIMEOUT_MS
            ? 'ONLINE'
            : 'OFFLINE',
      }
    : null;

  const { results: recentIncidents } = await env.DB.prepare(
    `SELECT * FROM incidents WHERE node_id = ? ORDER BY started_at DESC LIMIT 10`,
  )
    .bind(nodeId)
    .all<Record<string, unknown>>();

  const { results: sevenDayIncidents } = await env.DB.prepare(
    `SELECT started_at, ended_at FROM incidents WHERE node_id = ? AND (ended_at IS NULL OR ended_at >= ?)`,
  )
    .bind(nodeId, now - SEVEN_DAYS_MS)
    .all<{ started_at: number; ended_at: number | null }>();

  const { results: sparklineDesc } = await env.DB.prepare(
    `SELECT id, node_id, recorded_at, cpu_percent, temp_cpu_c, latency_ms
     FROM telemetry_points WHERE node_id = ? AND recorded_at >= ? ORDER BY recorded_at DESC LIMIT 240`,
  )
    .bind(nodeId, now - ONE_HOUR_MS)
    .all<Record<string, unknown>>();

  const activeIncident = effectiveNode?.active_incident_id
    ? recentIncidents.find((i) => i.id === effectiveNode.active_incident_id) ?? null
    : null;

  return jsonResponse({
    node_status: effectiveNode,
    active_incident: activeIncident,
    recent_incidents: recentIncidents.slice(0, 5),
    sparkline_points: sparklineDesc.reverse(),
    daily_stability: computeDailyStability(sevenDayIncidents, now, tzOffsetMin),
  });
}

async function handleIncidents(url: URL, env: Env): Promise<Response> {
  const nodeId = url.searchParams.get('node_id') ?? 'dell-inspiron-01';
  const page = Math.max(1, Number.parseInt(url.searchParams.get('page') ?? '1', 10) || 1);
  const limit = 20;
  const offset = (page - 1) * limit;

  const { results } = await env.DB.prepare(
    `SELECT * FROM incidents WHERE node_id = ? ORDER BY started_at DESC LIMIT ? OFFSET ?`,
  )
    .bind(nodeId, limit, offset)
    .all();

  return jsonResponse({ page, incidents: results });
}

async function handleRegisterDevice(request: Request, env: Env): Promise<Response> {
  const body = (await request.json().catch(() => null)) as { token?: string } | null;
  if (!body || typeof body.token !== 'string' || body.token.length < 10) {
    return jsonResponse({ error: 'invalid_token' }, 400);
  }
  await env.DB.prepare(
    `INSERT INTO device_tokens (token, updated_at) VALUES (?, ?)
     ON CONFLICT(token) DO UPDATE SET updated_at = excluded.updated_at`,
  )
    .bind(body.token, Date.now())
    .run();
  return jsonResponse({ registered: true });
}

async function handleTerminalExec(request: Request, env: Env): Promise<Response> {
  const body = (await request.json().catch(() => null)) as {
    node_id?: string;
    command?: string;
  } | null;
  if (!body || typeof body.node_id !== 'string' || typeof body.command !== 'string') {
    return jsonResponse({ error: 'invalid_payload' }, 400);
  }
  const nodeId = body.node_id.trim();
  const command = body.command.trim();
  if (!nodeId || !command || command.length > TERMINAL_CMD_MAX_LEN || command.includes('\0')) {
    return jsonResponse({ error: 'invalid_command' }, 400);
  }

  const now = Date.now();
  // Expire stale pending commands so an offline server does not run old queued commands on boot.
  await env.DB.prepare(
    `UPDATE terminal_commands SET status = 'TIMEOUT', completed_at = ?
     WHERE node_id = ? AND status = 'PENDING' AND created_at < ?`,
  )
    .bind(now, nodeId, now - TERMINAL_EXPIRE_MS)
    .run();

  const pendingCount = await env.DB.prepare(
    `SELECT COUNT(*) as cnt FROM terminal_commands WHERE node_id = ? AND status IN ('PENDING', 'RUNNING')`,
  )
    .bind(nodeId)
    .first<{ cnt: number }>();
  if ((pendingCount?.cnt ?? 0) >= 5) {
    return jsonResponse({ error: 'queue_full' }, 429);
  }

  const id = `cmd_${crypto.randomUUID().slice(0, 10)}`;
  await env.DB.prepare(
    `INSERT INTO terminal_commands (id, node_id, command, status, created_at)
     VALUES (?, ?, ?, 'PENDING', ?)`,
  )
    .bind(id, nodeId, command, now)
    .run();

  return jsonResponse({ id, status: 'PENDING', created_at: now });
}

async function handleTerminalGetCommand(url: URL, env: Env): Promise<Response> {
  const id = url.searchParams.get('id') ?? '';
  if (!id) return jsonResponse({ error: 'missing_id' }, 400);

  const row = await env.DB.prepare(`SELECT * FROM terminal_commands WHERE id = ?`)
    .bind(id)
    .first<Record<string, unknown>>();
  if (!row) return jsonResponse({ error: 'not_found' }, 404);

  return jsonResponse(row);
}

async function handleTerminalPoll(url: URL, env: Env): Promise<Response> {
  const nodeId = url.searchParams.get('node_id') ?? '';
  if (!nodeId) return jsonResponse({ error: 'missing_node_id' }, 400);

  const now = Date.now();
  let next = await env.DB.prepare(
    `SELECT id, command, created_at FROM terminal_commands
     WHERE node_id = ? AND status = 'PENDING' ORDER BY created_at ASC LIMIT 1`,
  )
    .bind(nodeId)
    .first<{ id: string; command: string; created_at: number }>();

  if (!next) return jsonResponse({ command: null });

  if (next.created_at < now - TERMINAL_EXPIRE_MS) {
    await env.DB.prepare(
      `UPDATE terminal_commands SET status = 'TIMEOUT', completed_at = ?
       WHERE node_id = ? AND status = 'PENDING' AND created_at < ?`,
    )
      .bind(now, nodeId, now - TERMINAL_EXPIRE_MS)
      .run();

    next = await env.DB.prepare(
      `SELECT id, command, created_at FROM terminal_commands
       WHERE node_id = ? AND status = 'PENDING' ORDER BY created_at ASC LIMIT 1`,
    )
      .bind(nodeId)
      .first<{ id: string; command: string; created_at: number }>();

    if (!next) return jsonResponse({ command: null });
  }

  await env.DB.prepare(`UPDATE terminal_commands SET status = 'RUNNING' WHERE id = ? AND status = 'PENDING'`)
    .bind(next.id)
    .run();

  return jsonResponse({ command: { id: next.id, command: next.command } });
}

async function handleTerminalResult(request: Request, env: Env): Promise<Response> {
  const body = (await request.json().catch(() => null)) as {
    id?: string;
    node_id?: string;
    output?: string;
    exit_code?: number;
    cwd?: string;
    status?: string;
  } | null;
  if (!body || typeof body.id !== 'string' || typeof body.node_id !== 'string') {
    return jsonResponse({ error: 'invalid_payload' }, 400);
  }

  const allowedStatuses = new Set(['DONE', 'FAILED', 'TIMEOUT']);
  const status = typeof body.status === 'string' && allowedStatuses.has(body.status) ? body.status : 'DONE';
  const rawOutput = typeof body.output === 'string' ? body.output : '';
  const output = rawOutput.length > TERMINAL_OUTPUT_MAX_LEN
    ? `${rawOutput.slice(0, TERMINAL_OUTPUT_MAX_LEN)}\n...[truncated]`
    : rawOutput;
  const exitCode = typeof body.exit_code === 'number' && Number.isFinite(body.exit_code)
    ? Math.floor(body.exit_code)
    : 0;
  const cwd = typeof body.cwd === 'string' ? body.cwd.slice(0, 256) : '';

  await env.DB.prepare(
    `UPDATE terminal_commands
     SET status = ?, output = ?, exit_code = ?, cwd = ?, completed_at = ?
     WHERE id = ? AND node_id = ?`,
  )
    .bind(status, output, exitCode, cwd, Date.now(), body.id, body.node_id)
    .run();

  return jsonResponse({ updated: true });
}

async function getDeviceTokens(db: D1Database): Promise<string[]> {
  const { results } = await db.prepare(`SELECT token FROM device_tokens`).all<{ token: string }>();
  return results.map((r) => r.token);
}

function fcmConfig(env: Env) {
  return {
    projectId: env.FCM_PROJECT_ID,
    clientEmail: env.FCM_CLIENT_EMAIL,
    privateKey: env.FCM_PRIVATE_KEY,
  };
}

async function notifyDevices(
  env: Env,
  alert: { title: string; body: string; data: Record<string, string> },
): Promise<void> {
  try {
    const tokens = await getDeviceTokens(env.DB);
    const { invalidTokens } = await sendFcmAlerts(tokens, alert, fcmConfig(env));
    for (const stale of invalidTokens) {
      await env.DB.prepare(`DELETE FROM device_tokens WHERE token = ?`).bind(stale).run();
    }
  } catch (err) {
    console.error(`[FCM dispatch error] ${String(err)}`);
  }
}

function isAuthorized(request: Request, expectedToken: string): boolean {
  if (!expectedToken) return false;
  const auth = request.headers.get('Authorization') ?? '';
  const expected = `Bearer ${expectedToken}`;
  const a = new TextEncoder().encode(auth);
  const b = new TextEncoder().encode(expected);
  if (a.byteLength !== b.byteLength) return false;
  const subtle = crypto.subtle as SubtleCrypto & {
    timingSafeEqual?: (x: BufferSource, y: BufferSource) => boolean;
  };
  if (typeof subtle.timingSafeEqual === 'function') {
    return subtle.timingSafeEqual(a, b);
  }
  let diff = 0;
  for (let i = 0; i < a.byteLength; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}

function num(value: unknown): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : 0;
}

function jsonResponse(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}
