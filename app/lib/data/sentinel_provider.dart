import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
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

  List<PostMortemCheck> get postMortemChecks => [
        PostMortemCheck(
          label: 'Systemd Journal',
          statusText: isOffline ? 'Unclean' : 'Synced',
          healthy: !isOffline,
        ),
        const PostMortemCheck(
          label: 'SMART SSD',
          statusText: 'Passed',
          healthy: true,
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
  Timer? _ticker;
  bool _initialized = false;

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
      if (state.isOffline) {
        final started = state.snapshot.activeIncident?.startedAt ?? state.node.lastHeartbeatAt;
        final diffSec = ((nowMs - started) / 1000).floor().clamp(0, 9999999);
        state = state.copyWith(liveDowntimeSec: diffSec);
      } else {
        final next = state.watchdogCountdownSec <= 1 ? 15 : state.watchdogCountdownSec - 1;
        state = state.copyWith(watchdogCountdownSec: next, liveDowntimeSec: 0);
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
      token = prefs.getString('sentinel_api_token') ?? '';
      nodeId = prefs.getString('sentinel_node_id') ?? 'dell-inspiron-01';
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

    if (baseUrl.isNotEmpty && token.isNotEmpty) {
      await pingNow();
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
      state = state.copyWith(
        snapshot: res.snapshot,
        isSyncing: false,
        watchdogCountdownSec: 15,
        lastLatencyMs: res.latencyMs,
        usingCachedOnly: false,
      );
    } catch (e) {
      state = state.copyWith(
        isSyncing: false,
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
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('sentinel_api_url', apiBaseUrl.trim());
      await prefs.setString('sentinel_api_token', apiToken.trim());
      await prefs.setString('sentinel_node_id', nodeId.trim());
    } catch (_) {}

    state = state.copyWith(
      apiBaseUrl: apiBaseUrl.trim(),
      apiToken: apiToken.trim(),
      nodeId: nodeId.trim().isEmpty ? 'dell-inspiron-01' : nodeId.trim(),
    );
    await pingNow();
  }
}
