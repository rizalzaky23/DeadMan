export interface NodeDiagnosisInput {
  temp_cpu_c: number;
  ram_percent: number;
  ac_online: number;
  battery_present: number;
}

export interface IncidentSpan {
  started_at: number;
  ended_at: number | null;
}

export interface DailyStabilityPoint {
  day: string;
  date: string;
  uptime_percent: number;
  uptime_hours: number;
}

const DAY_LABELS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const DAY_MS = 24 * 60 * 60 * 1000;

export function inferPreMortemCause(node: NodeDiagnosisInput): string {
  if (node.temp_cpu_c >= 88) {
    return 'SUSPECTED_THERMAL';
  }
  if (node.ram_percent >= 95) {
    return 'SUSPECTED_OS_CRASH';
  }
  return 'SUSPECTED_POWER_LOSS';
}

export function isNetworkDropRecovery(uptimeSec: number, downtimeSec: number): boolean {
  return uptimeSec > downtimeSec + 10;
}

export function computeDailyStability(
  incidents: IncidentSpan[],
  nowMs: number,
  tzOffsetMin = 0,
): DailyStabilityPoint[] {
  const result: DailyStabilityPoint[] = [];
  const offsetMs = tzOffsetMin * 60_000;
  const shiftedNow = nowMs + offsetMs;
  const endDayStartShifted = Math.floor(shiftedNow / DAY_MS) * DAY_MS;

  for (let offset = 6; offset >= 0; offset--) {
    const dayStartShifted = endDayStartShifted - offset * DAY_MS;
    const dayStart = dayStartShifted - offsetMs;
    const dayEnd = Math.min(dayStart + DAY_MS, nowMs);
    const totalWindowMs = Math.max(dayEnd - dayStart, 1);

    // Merge overlapping incident intervals within this day so duplicate records never double-count downtime.
    const spans: Array<[number, number]> = [];
    for (const inc of incidents) {
      const incStart = inc.started_at;
      const incEnd = inc.ended_at ?? nowMs;
      const overlapStart = Math.max(dayStart, incStart);
      const overlapEnd = Math.min(dayEnd, incEnd);
      if (overlapEnd > overlapStart) {
        spans.push([overlapStart, overlapEnd]);
      }
    }
    spans.sort((a, b) => a[0] - b[0]);

    let downMs = 0;
    let curStart = -1;
    let curEnd = -1;
    for (const [s, e] of spans) {
      if (curStart < 0) {
        curStart = s;
        curEnd = e;
      } else if (s <= curEnd) {
        curEnd = Math.max(curEnd, e);
      } else {
        downMs += curEnd - curStart;
        curStart = s;
        curEnd = e;
      }
    }
    if (curStart >= 0) downMs += curEnd - curStart;

    const clampedDown = Math.min(downMs, totalWindowMs);
    const uptimeRatio = (totalWindowMs - clampedDown) / totalWindowMs;
    const uptimePercent = Number((uptimeRatio * 100).toFixed(1));
    const uptimeHours = Number(((totalWindowMs - clampedDown) / 3600000).toFixed(1));
    const d = new Date(dayStartShifted);

    result.push({
      day: DAY_LABELS[d.getUTCDay()],
      date: d.toISOString().slice(0, 10),
      uptime_percent: uptimePercent,
      uptime_hours: uptimeHours,
    });
  }

  return result;
}
