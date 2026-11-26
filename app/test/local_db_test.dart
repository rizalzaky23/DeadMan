import 'package:flutter_test/flutter_test.dart';
import 'package:sentinel_node/data/local_db.dart';
import 'package:sentinel_node/data/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('LocalDb seeds offline-first defaults and persists node/incident updates', () async {
    final db = LocalDb(overridePath: inMemoryDatabasePath);

    final initial = await db.loadCachedSnapshot('dell-inspiron-01');
    expect(initial.nodeStatus.hostname, 'Dell Inspiron Server');
    expect(initial.nodeStatus.efivarsPercent, 96.0);
    expect(initial.incidents, isNotEmpty);

    final offlineIncident = IncidentRecord(
      id: 'inc_test_offline',
      nodeId: 'dell-inspiron-01',
      startedAt: 1795623000000,
      suspectedCause: 'SUSPECTED_POWER_LOSS',
      lastTempC: 41.0,
      lastRamPercent: 25.0,
      lastAcOnline: false,
      evidenceLogs: const [
        'systemd-journald: system.journal corrupted or uncleanly shut down',
        'upower: battery-missing',
      ],
      isResolved: false,
    );

    final updated = DashboardSnapshot(
      nodeStatus: initial.nodeStatus.copyWith(
        status: 'OFFLINE',
        acOnline: false,
        activeIncidentId: offlineIncident.id,
      ),
      activeIncident: offlineIncident,
      incidents: [offlineIncident, ...initial.incidents],
      sparklinePoints: initial.sparklinePoints,
      dailyStability: initial.dailyStability,
    );

    await db.saveSnapshot(updated);
    final reloaded = await db.loadCachedSnapshot('dell-inspiron-01');

    expect(reloaded.nodeStatus.isOffline, isTrue);
    expect(reloaded.activeIncident?.id, 'inc_test_offline');
    expect(reloaded.activeIncident?.evidenceLogs.length, 2);
    expect(reloaded.sparklinePoints.length, initial.sparklinePoints.length);

    // FCM payload updates SQLite directly for background/terminated alerts.
    await db.applyFcmPayload({
      'node_id': 'dell-inspiron-01',
      'status': 'ONLINE',
      'incident_id': 'inc_test_offline',
      'confirmed_cause': 'HARD_POWER_LOSS',
    });
    final afterFcm = await db.loadCachedSnapshot('dell-inspiron-01');
    expect(afterFcm.nodeStatus.isOffline, isFalse);
    expect(afterFcm.incidents.first.confirmedCause, 'HARD_POWER_LOSS');
    expect(afterFcm.incidents.first.durationSec, isNotNull);

    // Sparkline cache preserves full 1-hour window (>60 up to 240 points).
    final manyPoints = List.generate(
      120,
      (i) => TelemetryPoint(
        nodeId: 'dell-inspiron-01',
        recordedAt: 1795623000000 + i * 15000,
        cpuPercent: 5.0,
        tempCpuC: 40.0,
        latencyMs: 25,
      ),
    );
    await db.saveSnapshot(DashboardSnapshot(
      nodeStatus: afterFcm.nodeStatus,
      activeIncident: null,
      incidents: afterFcm.incidents,
      sparklinePoints: manyPoints,
      dailyStability: afterFcm.dailyStability,
    ));
    final withFullHour = await db.loadCachedSnapshot('dell-inspiron-01');
    expect(withFullHour.sparklinePoints.length, 120);

    // API returning node_status: null for a new node must not show dell-inspiron-01 dummy data.
    final emptyApi = DashboardSnapshot.fromApiJson(
      {'node_status': null, 'recent_incidents': [], 'sparkline_points': [], 'daily_stability': []},
      fallbackNodeId: 'brand-new-node',
    );
    expect(emptyApi.nodeStatus.nodeId, 'brand-new-node');
    expect(emptyApi.nodeStatus.tempCpuC, 0);

    // Requesting a different nodeId must not return dell-inspiron-01 dummy data.
    final other = await db.loadCachedSnapshot('custom-node-02');
    expect(other.nodeStatus.nodeId, 'custom-node-02');
    expect(other.incidents, isEmpty);

    await db.close();
  });
}
