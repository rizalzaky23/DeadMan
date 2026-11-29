import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentinel_node/data/api_client.dart';
import 'package:sentinel_node/data/jakarta_time.dart';
import 'package:sentinel_node/data/local_db.dart';
import 'package:sentinel_node/data/models.dart';
import 'package:sentinel_node/data/sentinel_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeApiClient extends SentinelApiClient {
  String nextStatus = 'OFFLINE';
  bool shouldThrow = false;
  int fetchCalls = 0;

  @override
  Future<({DashboardSnapshot snapshot, int latencyMs})> fetchDashboard({
    required String baseUrl,
    required String token,
    required String nodeId,
  }) async {
    fetchCalls++;
    if (shouldThrow) {
      throw Exception('timeout');
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final seed = DashboardSnapshot.seededDefault(nodeId: nodeId, nowMs: nowMs);
    return (
      snapshot: DashboardSnapshot(
        nodeStatus: seed.nodeStatus.copyWith(
          status: nextStatus,
          lastHeartbeatAt: nowMs - 2000,
          acOnline: nextStatus == 'ONLINE',
          clearActiveIncident: nextStatus == 'ONLINE',
        ),
        activeIncident: null,
        incidents: seed.incidents,
        sparklinePoints: seed.sparklinePoints,
        dailyStability: seed.dailyStability,
      ),
      latencyMs: 35,
    );
  }
}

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

  test('jakarta_time formats UTC timestamps explicitly in GMT+7 (WIB)', () {
    final utcMs = DateTime.utc(2026, 11, 29, 14, 49).millisecondsSinceEpoch;
    expect(formatJakartaClock(utcMs), '21:49');
    expect(formatJakartaClock(utcMs, showZone: true), '21:49 WIB');
    expect(formatJakartaDateTime(utcMs), '2026-11-29 21:49 WIB');
    expect(formatJakartaClock(0), '--:--');
    expect(formatJakartaDateTime(0), '--');
  });

  test('SentinelController recovers from OFFLINE cache to ONLINE on cloud sync', () async {
    final db = LocalDb(overridePath: inMemoryDatabasePath);
    final api = _FakeApiClient();
    final container = ProviderContainer(
      overrides: [
        localDbProvider.overrideWithValue(db),
        apiClientProvider.overrideWithValue(api),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    final ctrl = container.read(sentinelProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    await ctrl.updateConfig(
      apiBaseUrl: 'https://sentinel.example.workers.dev',
      apiToken: 'tok',
      nodeId: 'dell-inspiron-01',
    );
    expect(container.read(sentinelProvider).isOffline, isTrue);
    expect(container.read(sentinelProvider).usingCachedOnly, isFalse);

    // Simulate temporary network error -> sets syncError & usingCachedOnly=true
    api.shouldThrow = true;
    await ctrl.pingNow();
    expect(container.read(sentinelProvider).usingCachedOnly, isTrue);
    expect(container.read(sentinelProvider).syncError, isNotNull);

    // Next sync succeeds with ONLINE -> clears syncError and flips status to ONLINE
    api.shouldThrow = false;
    api.nextStatus = 'ONLINE';
    await ctrl.pingNow();
    final st = container.read(sentinelProvider);
    expect(st.isOffline, isFalse);
    expect(st.usingCachedOnly, isFalse);
    expect(st.syncError, isNull);
    expect(st.liveDowntimeSec, 0);
  });
}
