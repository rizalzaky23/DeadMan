import test from 'node:test';
import assert from 'node:assert/strict';
import {
  computeDailyStability,
  inferPreMortemCause,
  isNetworkDropRecovery,
} from '../src/diagnosis.ts';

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
});
