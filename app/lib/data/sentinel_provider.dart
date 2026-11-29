import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'fcm_service.dart';
import 'local_db.dart';
import 'models.dart';

class SentinelState {
  final DashboardSnapshot snapshot;
  final bool isLoadingCache;
  final bool isSyncing;
  final int watchdogCountdownSec;
  final int liveDowntimeSec;
  final int lastLatencyMs;
  final int selectedStabilityIndex;
  final String apiBaseUrl;
  final String apiToken;
  final String nodeId;
  final String? syncError;
  final bool usingCachedOnly;

  const SentinelState({
    required this.snapshot,
    this.isLoadingCache = false,
    this.isSyncing = false,
    this.watchdogCountdownSec = 15,
    this.liveDowntimeSec = 0,
    this.lastLatencyMs = 23,
    this.selectedStabilityIndex = 6,
    this.apiBaseUrl = '',
    this.apiToken = '',
    this.nodeId = 'dell-inspiron-01',
    this.syncError,
    this.usingCachedOnly = true,
  });

  NodeStatus get node => snapshot.nodeStatus;
  bool get isOffline => node.isOffline;

  double get uptimeHealthPercent {
    if (snapshot.dailyStability.isEmpty) return 98.5;
    final sum = snapshot.dailyStability.fold<double>(0, (acc, d) => acc + d.uptimePercent);
    return double.parse((sum / snapshot.dailyStability.length).toStringAsFixed(1));
  }

  List<PostMortemCheck> get postMortemChecks {
    final latest = snapshot.activeIncident ??
        (snapshot.incidents.isNotEmpty ? snapshot.incidents.first : null);
    final lastWasUnclean = isOffline ||
        (latest != null &&
            !latest.isResolved &&
            latest.suspectedCause == 'SUSPECTED_POWER_LOSS');
    final retract = node.powerOffRetractCount ?? 0;
    final ssdHealthy = node.tempSsdC < 65;

    return [
      PostMortemCheck(
        label: 'Systemd Journal',
        statusText: lastWasUnclean ? 'Unclean' : 'Synced',
        healthy: !lastWasUnclean,
      ),
      PostMortemCheck(
        label: 'SMART SSD',
        statusText: ssdHealthy
            ? (retract > 0 ? 'Passed ($retract cuts)' : 'Passed')
            : 'Hot (${node.tempSsdC.round()}°C)',
        healthy: ssdHealthy,
      ),
      PostMortemCheck(
        label: 'AC Power',
        statusText: node.acOnline && !isOffline ? 'Online' : 'Power Loss',
        healthy: node.acOnline && !isOffline,
      ),
      PostMortemCheck(
        label: 'Cloudflare Tunnel',
        statusText: isOffline ? 'Unreachable' : 'Active',
        healthy: !isOffline,
      ),
    ];
  }

  SentinelState copyWith({
    DashboardSnapshot? snapshot,
    bool? isLoadingCache,
    bool? isSyncing,
    int? watchdogCountdownSec,
    int? liveDowntimeSec,
    int? lastLatencyMs,
    int? selectedStabilityIndex,
    String? apiBaseUrl,
    String? apiToken,
    String? nodeId,
    String? syncError,
    bool clearSyncError = false,
    bool? usingCachedOnly,
  }) {
    return SentinelState(
      snapshot: snapshot ?? this.snapshot,
      isLoadingCache: isLoadingCache ?? this.isLoadingCache,
      isSyncing: isSyncing ?? this.isSyncing,
      watchdogCountdownSec: watchdogCountdownSec ?? this.watchdogCountdownSec,
      liveDowntimeSec: liveDowntimeSec ?? this.liveDowntimeSec,
      lastLatencyMs: lastLatencyMs ?? this.lastLatencyMs,
      selectedStabilityIndex: selectedStabilityIndex ?? this.selectedStabilityIndex,
      apiBaseUrl: apiBaseUrl ?? this.apiBaseUrl,
      apiToken: apiToken ?? this.apiToken,
      nodeId: nodeId ?? this.nodeId,
      syncError: clearSyncError ? null : (syncError ?? this.syncError),
      usingCachedOnly: usingCachedOnly ?? this.usingCachedOnly,
    );
  }
}

final localDbProvider = Provider<LocalDb>((ref) => LocalDb());
final apiClientProvider = Provider<SentinelApiClient>((ref) => SentinelApiClient());

final sentinelProvider = NotifierProvider<SentinelController, SentinelState>(
  SentinelController.new,
);

class SentinelController extends Notifier<SentinelState> {
  static const _secureStorage = FlutterSecureStorage();
  Timer? _ticker;
  bool _initialized = false;
  String? _fcmToken;
  int _incidentsPage = 1;

  @override
  SentinelState build() {
    ref.onDispose(() => _ticker?.cancel());
    if (!_initialized) {
      _initialized = true;
      Future.microtask(_bootstrapOfflineFirst);
      _startTicker();
    }
    return SentinelState(
      snapshot: DashboardSnapshot.seededDefault(),
      isLoadingCache: true,
    );
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final nextDowntimeSec = state.isOffline
          ? ((nowMs - (state.snapshot.activeIncident?.startedAt ?? state.node.lastHeartbeatAt)) / 1000)
              .floor()
              .clamp(0, 9999999)
          : 0;

      if (state.watchdogCountdownSec <= 1) {
        state = state.copyWith(watchdogCountdownSec: 15, liveDowntimeSec: nextDowntimeSec);
        if (state.apiBaseUrl.isNotEmpty && state.apiToken.isNotEmpty && !state.isSyncing) {
          unawaited(pingNow());
        }
      } else {
        state = state.copyWith(
          watchdogCountdownSec: state.watchdogCountdownSec - 1,
          liveDowntimeSec: nextDowntimeSec,
        );
      }
    });
  }

  Future<void> _bootstrapOfflineFirst() async {
    final db = ref.read(localDbProvider);
    var baseUrl = '';
    var token = '';
    var nodeId = 'dell-inspiron-01';

    try {
      final prefs = await SharedPreferences.getInstance();
      baseUrl = prefs.getString('sentinel_api_url') ?? '';
      nodeId = prefs.getString('sentinel_node_id') ?? 'dell-inspiron-01';
      try {
        token = (await _secureStorage.read(key: 'sentinel_api_token')) ?? '';
      } catch (_) {}
      // Migrate legacy plain-text token if present in SharedPreferences.
      if (token.isEmpty) {
        final legacy = prefs.getString('sentinel_api_token') ?? '';
        if (legacy.isNotEmpty) {
          token = legacy;
          try {
            await _secureStorage.write(key: 'sentinel_api_token', value: legacy);
            await prefs.remove('sentinel_api_token');
          } catch (_) {}
        }
      }
    } catch (_) {
      // Fallback safely when running in tests without platform channel mocks.
    }

    final cached = await db.loadCachedSnapshot(nodeId);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final downtimeSec = cached.nodeStatus.isOffline
        ? ((nowMs - (cached.activeIncident?.startedAt ?? cached.nodeStatus.lastHeartbeatAt)) / 1000)
            .floor()
            .clamp(0, 9999999)
        : 0;

    state = state.copyWith(
      snapshot: cached,
      isLoadingCache: false,
      apiBaseUrl: baseUrl,
      apiToken: token,
      nodeId: nodeId,
      liveDowntimeSec: downtimeSec,
      lastLatencyMs: cached.sparklinePoints.isNotEmpty ? cached.sparklinePoints.last.latencyMs : 23,
    );

    unawaited(
      FcmService.initialize(
        onToken: (fcmToken) async {
          _fcmToken = fcmToken;
          await _registerFcmTokenIfConfigured();
        },
        onMessage: (data) async {
          await ref.read(localDbProvider).applyFcmPayload(data);
          final refreshed = await ref.read(localDbProvider).loadCachedSnapshot(state.nodeId);
          state = state.copyWith(snapshot: refreshed);
          if (state.apiBaseUrl.isNotEmpty && state.apiToken.isNotEmpty) {
            await pingNow();
          }
        },
      ),
    );

    if (baseUrl.isNotEmpty && token.isNotEmpty) {
      await pingNow();
      await _registerFcmTokenIfConfigured();
    }
  }

  Future<void> _registerFcmTokenIfConfigured() async {
    final fcmToken = _fcmToken;
    if (fcmToken == null || fcmToken.isEmpty) return;
    if (state.apiBaseUrl.isEmpty || state.apiToken.isEmpty) return;
    try {
      await ref.read(apiClientProvider).registerDeviceToken(
            baseUrl: state.apiBaseUrl,
            token: state.apiToken,
            fcmToken: fcmToken,
          );
    } catch (_) {}
  }

  Future<void> refreshIncidents({bool loadMore = false}) async {
    if (state.apiBaseUrl.isEmpty || state.apiToken.isEmpty) return;
    final nextPage = loadMore ? _incidentsPage + 1 : 1;
    try {
      final fetched = await ref.read(apiClientProvider).fetchIncidents(
            baseUrl: state.apiBaseUrl,
            token: state.apiToken,
            nodeId: state.nodeId,
            page: nextPage,
          );
      if (fetched.isEmpty) return;
      _incidentsPage = nextPage;
      await ref.read(localDbProvider).saveIncidents(fetched);
      final cached = await ref.read(localDbProvider).loadCachedSnapshot(state.nodeId);
      state = state.copyWith(snapshot: cached, clearSyncError: true);
    } catch (e) {
      state = state.copyWith(syncError: 'Failed to load incidents (${e.toString()})');
    }
  }

  Future<void> pingNow() async {
    if (state.apiBaseUrl.isEmpty || state.apiToken.isEmpty) {
      // Local heartbeat refresh when cloud URL is not configured yet.
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (!state.isOffline) {
        final pts = List<TelemetryPoint>.from(state.snapshot.sparklinePoints);
        pts.add(TelemetryPoint(
          nodeId: state.nodeId,
          recordedAt: nowMs,
          cpuPercent: state.node.cpuPercent,
          tempCpuC: state.node.tempCpuC,
          latencyMs: 22,
        ));
        if (pts.length > 24) pts.removeAt(0);
        final updated = DashboardSnapshot(
          nodeStatus: state.node.copyWith(lastHeartbeatAt: nowMs),
          activeIncident: state.snapshot.activeIncident,
          incidents: state.snapshot.incidents,
          sparklinePoints: pts,
          dailyStability: state.snapshot.dailyStability,
        );
        await ref.read(localDbProvider).saveSnapshot(updated);
        state = state.copyWith(
          snapshot: updated,
          watchdogCountdownSec: 15,
          lastLatencyMs: 22,
          clearSyncError: true,
        );
      }
      return;
    }

    state = state.copyWith(isSyncing: true, clearSyncError: true);
    try {
      final res = await ref.read(apiClientProvider).fetchDashboard(
            baseUrl: state.apiBaseUrl,
            token: state.apiToken,
            nodeId: state.nodeId,
          );
      await ref.read(localDbProvider).saveSnapshot(res.snapshot);
      // Keep paginated incidents already cached in SQLite so 15s auto-sync does not truncate to 5.
      final merged = await ref.read(localDbProvider).loadCachedSnapshot(state.nodeId);
      final mergedSnapshot = DashboardSnapshot(
        nodeStatus: res.snapshot.nodeStatus,
        activeIncident: res.snapshot.activeIncident,
        incidents: merged.incidents.length > res.snapshot.incidents.length
            ? merged.incidents
            : res.snapshot.incidents,
        sparklinePoints: res.snapshot.sparklinePoints,
        dailyStability: res.snapshot.dailyStability,
      );
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final nextDowntimeSec = mergedSnapshot.nodeStatus.isOffline
          ? ((nowMs - (mergedSnapshot.activeIncident?.startedAt ?? mergedSnapshot.nodeStatus.lastHeartbeatAt)) / 1000)
              .floor()
              .clamp(0, 9999999)
          : 0;
      state = state.copyWith(
        snapshot: mergedSnapshot,
        isSyncing: false,
        watchdogCountdownSec: 15,
        liveDowntimeSec: nextDowntimeSec,
        lastLatencyMs: res.latencyMs,
        clearSyncError: true,
        usingCachedOnly: false,
      );
    } catch (e) {
      state = state.copyWith(
        isSyncing: false,
        watchdogCountdownSec: 15,
        syncError: 'Offline cache active (${e.toString()})',
        usingCachedOnly: true,
      );
    }
  }

  void selectStabilityDay(int index) {
    if (index >= 0 && index < state.snapshot.dailyStability.length) {
      state = state.copyWith(selectedStabilityIndex: index);
    }
  }

  /// Allows testing the ONLINE <-> OFFLINE outage visuals and root-cause sheet locally.
  Future<void> toggleSimulatedOutage() async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final db = ref.read(localDbProvider);

    if (!state.isOffline) {
      const outageStartOffsetSec = 2350; // 00:39:10 matching real Nov 24 outage
      final startedAt = nowMs - outageStartOffsetSec * 1000;
      final active = IncidentRecord(
        id: 'inc_sim_live',
        nodeId: state.nodeId,
        startedAt: startedAt,
        suspectedCause: 'SUSPECTED_POWER_LOSS',
        confirmedCause: null,
        lastTempC: state.node.tempCpuC,
        lastRamPercent: state.node.ramPercent,
        lastAcOnline: false,
        evidenceLogs: const [
          'watchdog: Heartbeat missed > 60s from dell-inspiron-01',
          'last_telemetry: temp_cpu=39.0C, ram=24.0%, battery_present=false',
          'hypothesis: Instant AC power loss (no battery backup detected)',
        ],
        isResolved: false,
      );
      final updated = DashboardSnapshot(
        nodeStatus: state.node.copyWith(
          status: 'OFFLINE',
          lastHeartbeatAt: startedAt,
          acOnline: false,
          activeIncidentId: active.id,
        ),
        activeIncident: active,
        incidents: [active, ...state.snapshot.incidents.where((i) => i.id != active.id)],
        sparklinePoints: state.snapshot.sparklinePoints,
        dailyStability: state.snapshot.dailyStability,
      );
      state = state.copyWith(
        snapshot: updated,
        liveDowntimeSec: outageStartOffsetSec,
      );
      await db.saveSnapshot(updated);
    } else {
      final recovered = state.snapshot.incidents.map((i) {
        if (i.id == 'inc_sim_live') {
          return IncidentRecord(
            id: i.id,
            nodeId: i.nodeId,
            startedAt: i.startedAt,
            endedAt: nowMs,
            durationSec: ((nowMs - i.startedAt) / 1000).floor(),
            suspectedCause: i.suspectedCause,
            confirmedCause: 'HARD_POWER_LOSS',
            lastTempC: i.lastTempC,
            lastRamPercent: i.lastRamPercent,
            lastAcOnline: i.lastAcOnline,
            evidenceLogs: const [
              'systemd-journald: system.journal corrupted or uncleanly shut down',
              'upower: battery-missing, line_power_AC restored',
              'SMART Power-Off_Retract_Count incremented to 256',
            ],
            isResolved: true,
          );
        }
        return i;
      }).toList();

      final updated = DashboardSnapshot(
        nodeStatus: state.node.copyWith(
          status: 'ONLINE',
          lastHeartbeatAt: nowMs,
          acOnline: true,
          clearActiveIncident: true,
        ),
        activeIncident: null,
        incidents: recovered,
        sparklinePoints: state.snapshot.sparklinePoints,
        dailyStability: state.snapshot.dailyStability,
      );
      state = state.copyWith(
        snapshot: updated,
        liveDowntimeSec: 0,
        watchdogCountdownSec: 15,
      );
      await db.saveSnapshot(updated);
    }
  }

  Future<void> updateConfig({
    required String apiBaseUrl,
    required String apiToken,
    required String nodeId,
  }) async {
    final cleanUrl = apiBaseUrl.trim();
    final cleanToken = apiToken.trim();
    final cleanNode = nodeId.trim().isEmpty ? 'dell-inspiron-01' : nodeId.trim();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('sentinel_api_url', cleanUrl);
      await prefs.setString('sentinel_node_id', cleanNode);
      try {
        await _secureStorage.write(key: 'sentinel_api_token', value: cleanToken);
      } catch (_) {
        await prefs.setString('sentinel_api_token', cleanToken);
      }
    } catch (_) {}

    final cached = await ref.read(localDbProvider).loadCachedSnapshot(cleanNode);
    _incidentsPage = 1;
    state = state.copyWith(
      snapshot: cached,
      apiBaseUrl: cleanUrl,
      apiToken: cleanToken,
      nodeId: cleanNode,
    );
    await pingNow();
    await _registerFcmTokenIfConfigured();
  }
}
