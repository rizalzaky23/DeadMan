import test from 'node:test';
import assert from 'node:assert/strict';
import {
  computeDailyStability,
  inferPreMortemCause,
  isNetworkDropRecovery,
} from '../src/diagnosis.ts';
import worker from '../src/index.ts';

test('inferPreMortemCause prioritizes thermal then OOM then power loss', () => {
  assert.equal(
    inferPreMortemCause({ temp_cpu_c: 90, ram_percent: 98, ac_online: 1, battery_present: 0 }),
    'SUSPECTED_THERMAL',
  );
  assert.equal(
    inferPreMortemCause({ temp_cpu_c: 45, ram_percent: 96, ac_online: 1, battery_present: 0 }),
    'SUSPECTED_OS_CRASH',
  );
  assert.equal(
    inferPreMortemCause({ temp_cpu_c: 39, ram_percent: 24, ac_online: 1, battery_present: 0 }),
    'SUSPECTED_POWER_LOSS',
  );
});

test('isNetworkDropRecovery distinguishes continuous uptime from reboot', () => {
  assert.equal(isNetworkDropRecovery(5000, 120), true);
  assert.equal(isNetworkDropRecovery(35, 120), false);
});

test('computeDailyStability calculates 7-day uptime percentages accurately', () => {
  const nowMs = Date.UTC(2026, 10, 25, 12, 0, 0); // 12:00 UTC on Nov 25 (12h elapsed)
  const todayStart = Date.UTC(2026, 10, 25, 0, 0, 0);
  const sixHoursMs = 6 * 3600 * 1000;

  const stats = computeDailyStability(
    [{ started_at: todayStart, ended_at: todayStart + sixHoursMs }],
    nowMs,
  );

  assert.equal(stats.length, 7);
  assert.equal(stats[6].date, '2026-11-25');
  assert.equal(stats[6].uptime_percent, 50);
  assert.equal(stats[6].uptime_hours, 6);
  assert.equal(stats[5].uptime_percent, 100);

  // With UTC+7 (+420 min), 12:00 UTC is 19:00 WIB (19h elapsed).
  const wibStats = computeDailyStability([], nowMs, 420);
  assert.equal(wibStats[6].uptime_hours, 19);

  // Overlapping duplicate incidents must not double-count downtime.
  const overlapStats = computeDailyStability(
    [
      { started_at: todayStart, ended_at: todayStart + sixHoursMs },
      { started_at: todayStart + 60_000, ended_at: todayStart + sixHoursMs },
    ],
    nowMs,
  );
  assert.equal(overlapStats[6].uptime_percent, 50);
  assert.equal(overlapStats[6].uptime_hours, 6);
});

test('worker auth, offline_buffer heartbeat, cron watchdog, and post-mortem reconciliation', async () => {
  const nodes = new Map();
  const incidents = new Map();
  const telemetry = [];

  const mockDb = {
    prepare(sql) {
      let args = [];
      const stmt = {
        bind(...v) {
          args = v;
          return stmt;
        },
        async first() {
          if (sql.includes('FROM node_status WHERE node_id')) {
            return nodes.get(args[0]) ?? null;
          }
          if (sql.includes('FROM incidents WHERE node_id = ? AND is_resolved = 0')) {
            const list = [...incidents.values()]
              .filter((i) => i.node_id === args[0] && i.is_resolved === 0)
              .sort((a, b) => b.started_at - a.started_at);
            return list[0] ?? null;
          }
          if (sql.includes('FROM incidents WHERE id = ?')) {
            return incidents.get(args[0]) ?? null;
          }
          return null;
        },
        async all() {
          if (sql.includes("FROM node_status WHERE status = 'ONLINE' AND last_heartbeat_at <")) {
            return {
              results: [...nodes.values()].filter(
                (n) => n.status === 'ONLINE' && n.last_heartbeat_at < args[0],
              ),
            };
          }
          if (sql.includes('FROM incidents WHERE node_id = ? ORDER BY started_at DESC')) {
            return {
              results: [...incidents.values()]
                .filter((i) => i.node_id === args[0])
                .sort((a, b) => b.started_at - a.started_at),
            };
          }
          if (sql.includes('FROM incidents WHERE node_id = ? AND (ended_at IS NULL OR ended_at >=')) {
            return {
              results: [...incidents.values()].filter(
                (i) => i.node_id === args[0] && (i.ended_at == null || i.ended_at >= args[1]),
              ),
            };
          }
          if (sql.includes('FROM telemetry_points WHERE node_id = ?')) {
            return {
              results: telemetry.filter((t) => t.node_id === args[0] && t.recorded_at >= args[1]).reverse(),
            };
          }
          if (sql.includes('FROM device_tokens')) return { results: [] };
          return { results: [] };
        },
        async run() {
          if (sql.startsWith('INSERT INTO node_status')) {
            nodes.set(args[0], {
              node_id: args[0],
              hostname: args[1],
              status: 'ONLINE',
              last_heartbeat_at: args[2],
              uptime_sec: args[3],
              cpu_percent: args[4],
              load_avg_1m: args[5],
              ram_percent: args[6],
              disk_root_percent: args[7],
              efivars_percent: args[8],
              temp_cpu_c: args[9],
              temp_ssd_c: args[10],
              temp_gpu_c: args[11],
              ac_online: args[12],
              battery_present: args[13],
              active_incident_id: args[14],
              power_off_retract_count: nodes.get(args[0])?.power_off_retract_count ?? 0,
            });
          } else if (sql.startsWith('INSERT INTO telemetry_points')) {
            telemetry.push({ node_id: args[0], recorded_at: args[1] });
          } else if (sql.startsWith('INSERT INTO incidents')) {
            if (sql.includes('NETWORK_OR_TUNNEL_DROP')) {
              incidents.set(args[0], {
                id: args[0],
                node_id: args[1],
                started_at: args[2],
                ended_at: args[3],
                duration_sec: args[4],
                confirmed_cause: 'NETWORK_OR_TUNNEL_DROP',
                is_resolved: 1,
              });
            } else {
              incidents.set(args[0], {
                id: args[0],
                node_id: args[1],
                started_at: args[2],
                suspected_cause: args[3],
                is_resolved: 0,
              });
            }
          } else if (sql.includes("SET status = 'OFFLINE'")) {
            const n = nodes.get(args[1]);
            if (n && n.last_heartbeat_at < args[2]) {
              n.status = 'OFFLINE';
              n.active_incident_id = args[0];
            }
          } else if (sql.includes('UPDATE incidents')) {
            const inc = incidents.get(args[4]);
            if (inc) {
              inc.ended_at = args[0];
              inc.duration_sec = args[1];
              inc.confirmed_cause = args[2];
              inc.evidence_logs = args[3];
              inc.is_resolved = 1;
            }
          } else if (sql.includes('power_off_retract_count = ?')) {
            const n = nodes.get(args[1]);
            if (n) {
              n.active_incident_id = null;
              n.power_off_retract_count = args[0];
            }
          }
          return {};
        },
      };
      return stmt;
    },
  };

  const env = { DB: mockDb, AGENT_TOKEN: 'secret-agent', CLIENT_TOKEN: 'secret-client' };

  // 1. Unauthorized heartbeat rejected
  const unauth = await worker.fetch(
    new Request('https://example.com/api/heartbeat', { method: 'POST', body: '{}' }),
    env,
  );
  assert.equal(unauth.status, 401);

  // 2. Heartbeat with offline_started_at records NETWORK_OR_TUNNEL_DROP
  const now = Date.now();
  const hbResp = await worker.fetch(
    new Request('https://example.com/api/heartbeat', {
      method: 'POST',
      headers: { Authorization: 'Bearer secret-agent', 'Content-Type': 'application/json' },
      body: JSON.stringify({
        node_id: 'dell-01',
        uptime_sec: 5000,
        offline_started_at: now - 30_000,
      }),
    }),
    env,
  );
  assert.equal(hbResp.status, 200);
  assert.equal([...incidents.values()].filter((i) => i.confirmed_cause === 'NETWORK_OR_TUNNEL_DROP').length, 1);

  // 3. Stale node triggers Dead-Man's Switch cron -> OFFLINE
  nodes.get('dell-01').last_heartbeat_at = now - 90_000;
  await worker.scheduled({}, env);
  assert.equal(nodes.get('dell-01').status, 'OFFLINE');

  // 4. Post-mortem resolves active incident & stores power_off_retract_count
  const pmResp = await worker.fetch(
    new Request('https://example.com/api/incident/post-mortem', {
      method: 'POST',
      headers: { Authorization: 'Bearer secret-agent', 'Content-Type': 'application/json' },
      body: JSON.stringify({
        node_id: 'dell-01',
        boot_time: Date.now(),
        confirmed_cause: 'HARD_POWER_LOSS',
        evidence_logs: ['system.journal corrupted'],
        power_off_retract_count: 257,
      }),
    }),
    env,
  );
  assert.equal(pmResp.status, 200);
  assert.equal(nodes.get('dell-01').power_off_retract_count, 257);
  assert.equal(nodes.get('dell-01').active_incident_id, null);

  // 5. Fresh heartbeat brings node ONLINE, and dashboard computes live ONLINE/OFFLINE + defaults tz to GMT+7 (420)
  await worker.fetch(
    new Request('https://example.com/api/heartbeat', {
      method: 'POST',
      headers: { Authorization: 'Bearer secret-agent', 'Content-Type': 'application/json' },
      body: JSON.stringify({ node_id: 'dell-01', uptime_sec: 10 }),
    }),
    env,
  );
  const dashOnline = await worker.fetch(
    new Request('https://example.com/api/dashboard?node_id=dell-01', {
      headers: { Authorization: 'Bearer secret-client' },
    }),
    env,
  );
  assert.equal(dashOnline.status, 200);
  const onlineBody = await dashOnline.json();
  assert.equal(onlineBody.node_status.status, 'ONLINE');
  const expectedJktToday = new Date(Date.now() + 420 * 60_000).toISOString().slice(0, 10);
  assert.equal(onlineBody.daily_stability[6].date, expectedJktToday);

  // Even if D1 status row still says ONLINE, stale last_heartbeat_at (>60s) reports OFFLINE immediately.
  nodes.get('dell-01').status = 'ONLINE';
  nodes.get('dell-01').last_heartbeat_at = Date.now() - 90_000;
  const dashStale = await worker.fetch(
    new Request('https://example.com/api/dashboard?node_id=dell-01', {
      headers: { Authorization: 'Bearer secret-client' },
    }),
    env,
  );
  const staleBody = await dashStale.json();
  assert.equal(staleBody.node_status.status, 'OFFLINE');

  // 6. Stale open incident auto-resolves after uptime_sec >= 180 if post-mortem service never ran
  incidents.set('inc_orphan', {
    id: 'inc_orphan',
    node_id: 'dell-01',
    started_at: Date.now() - 600_000,
    suspected_cause: 'SUSPECTED_POWER_LOSS',
    is_resolved: 0,
  });
  nodes.get('dell-01').status = 'OFFLINE';
  nodes.get('dell-01').active_incident_id = 'inc_orphan';
  nodes.get('dell-01').last_heartbeat_at = Date.now() - 600_000;
  const recoverResp = await worker.fetch(
    new Request('https://example.com/api/heartbeat', {
      method: 'POST',
      headers: { Authorization: 'Bearer secret-agent', 'Content-Type': 'application/json' },
      body: JSON.stringify({ node_id: 'dell-01', uptime_sec: 200 }),
    }),
    env,
  );
  assert.equal(recoverResp.status, 200);
  assert.equal(nodes.get('dell-01').active_incident_id, null);
  assert.equal(incidents.get('inc_orphan').is_resolved, 1);
});

test('terminal relay enforces auth, command validation, polling, and result persistence', async () => {
  const cmds = new Map();
  const mockDb = {
    prepare(sql) {
      let args = [];
      const stmt = {
        bind(...v) {
          args = v;
          return stmt;
        },
        async first() {
          if (sql.includes('COUNT(*) as cnt FROM terminal_commands')) {
            const cnt = [...cmds.values()].filter(
              (c) => c.node_id === args[0] && (c.status === 'PENDING' || c.status === 'RUNNING'),
            ).length;
            return { cnt };
          }
          if (sql.includes('SELECT * FROM terminal_commands WHERE id = ?')) {
            return cmds.get(args[0]) ?? null;
          }
          if (sql.includes('SELECT id, command, created_at FROM terminal_commands')) {
            return [...cmds.values()].find((c) => c.node_id === args[0] && c.status === 'PENDING') ?? null;
          }
          return null;
        },
        async all() {
          return { results: [] };
        },
        async run() {
          if (sql.startsWith('INSERT INTO terminal_commands')) {
            cmds.set(args[0], {
              id: args[0],
              node_id: args[1],
              command: args[2],
              status: 'PENDING',
              created_at: args[3],
            });
          } else if (sql.includes("SET status = 'RUNNING'")) {
            const c = cmds.get(args[0]);
            if (c && c.status === 'PENDING') c.status = 'RUNNING';
          } else if (sql.includes('SET status = ?, output = ?')) {
            const c = cmds.get(args[5]);
            if (c && c.node_id === args[6]) {
              c.status = args[0];
              c.output = args[1];
              c.exit_code = args[2];
              c.cwd = args[3];
              c.completed_at = args[4];
            }
          }
          return {};
        },
      };
      return stmt;
    },
  };

  const env = { DB: mockDb, AGENT_TOKEN: 'agent-tok', CLIENT_TOKEN: 'client-tok' };

  // Client token cannot poll agent endpoint
  const wrongRole = await worker.fetch(
    new Request('https://example.com/api/terminal/poll?node_id=dell-01', {
      headers: { Authorization: 'Bearer client-tok' },
    }),
    env,
  );
  assert.equal(wrongRole.status, 401);

  // Null-byte command rejected
  const badCmd = await worker.fetch(
    new Request('https://example.com/api/terminal/exec', {
      method: 'POST',
      headers: { Authorization: 'Bearer client-tok', 'Content-Type': 'application/json' },
      body: JSON.stringify({ node_id: 'dell-01', command: 'ls\0rm' }),
    }),
    env,
  );
  assert.equal(badCmd.status, 400);

  // Enqueue -> Poll -> Result -> Fetch
  const execResp = await worker.fetch(
    new Request('https://example.com/api/terminal/exec', {
      method: 'POST',
      headers: { Authorization: 'Bearer client-tok', 'Content-Type': 'application/json' },
      body: JSON.stringify({ node_id: 'dell-01', command: 'uptime' }),
    }),
    env,
  );
  assert.equal(execResp.status, 200);
  const { id } = await execResp.json();

  const pollResp = await worker.fetch(
    new Request('https://example.com/api/terminal/poll?node_id=dell-01', {
      headers: { Authorization: 'Bearer agent-tok' },
    }),
    env,
  );
  const polled = await pollResp.json();
  assert.equal(polled.command.id, id);

  const resResp = await worker.fetch(
    new Request('https://example.com/api/terminal/result', {
      method: 'POST',
      headers: { Authorization: 'Bearer agent-tok', 'Content-Type': 'application/json' },
      body: JSON.stringify({
        id,
        node_id: 'dell-01',
        output: 'up 14 hours',
        exit_code: 0,
        cwd: '/home/rizal',
        status: 'DONE',
      }),
    }),
    env,
  );
  assert.equal(resResp.status, 200);

  const getResp = await worker.fetch(
    new Request(`https://example.com/api/terminal/command?id=${id}`, {
      headers: { Authorization: 'Bearer client-tok' },
    }),
    env,
  );
  const fetched = await getResp.json();
  assert.equal(fetched.status, 'DONE');
  assert.equal(fetched.output, 'up 14 hours');
});

test('scheduled runs bounded cleanup only at UTC minute 0', async () => {
  const deletes = [];
  const mockDb = {
    prepare(sql) {
      let args = [];
      const stmt = {
        bind(...v) {
          args = v;
          return stmt;
        },
        async all() {
          return { results: [] };
        },
        async run() {
          if (sql.startsWith('DELETE FROM')) {
            deletes.push({ sql, args });
          }
          return {};
        },
      };
      return stmt;
    },
  };
  const env = { DB: mockDb, AGENT_TOKEN: 'a', CLIENT_TOKEN: 'c' };

  await worker.scheduled({ scheduledTime: Date.UTC(2026, 10, 29, 10, 15) }, env);
  assert.equal(deletes.length, 0);

  const topOfHour = Date.UTC(2026, 10, 29, 10, 0);
  await worker.scheduled({ scheduledTime: topOfHour }, env);
  assert.equal(deletes.length, 2);
  assert.equal(deletes[0].sql.includes('telemetry_points'), true);
  assert.equal(deletes[0].sql.includes('LIMIT 2000'), true);
  assert.equal(deletes[0].args[0], topOfHour - 2 * 60 * 60 * 1000);
});
