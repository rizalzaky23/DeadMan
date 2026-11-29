import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/jakarta_time.dart';
import '../data/models.dart';
import '../data/sentinel_provider.dart';
import '../theme.dart';
import '../widgets/bento_card.dart';
import '../widgets/crash_detail_sheet.dart';
import '../widgets/glowing_circular_gauge.dart';
import '../widgets/glowing_sparkline.dart';
import '../widgets/resource_bars.dart';
import '../widgets/stability_bar_chart.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sentinelProvider);
    final ctrl = ref.read(sentinelProvider.notifier);
    final node = state.node;
    final isOffline = state.isOffline;

    final activeOrLatestIncident = state.snapshot.activeIncident ??
        (state.snapshot.incidents.isNotEmpty ? state.snapshot.incidents.first : null);

    final latencyValues = state.snapshot.sparklinePoints.map((p) => p.latencyMs.toDouble()).toList();
    final cpuValues = state.snapshot.sparklinePoints.map((p) => p.cpuPercent).toList();

    return RefreshIndicator(
      color: AppTheme.accentBlue,
      backgroundColor: AppTheme.cardSurface,
      onRefresh: ctrl.pingNow,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 108),
        children: [
          if (state.syncError != null) ...[
            _SyncErrorBanner(
              message: state.syncError!,
              isSyncing: state.isSyncing,
              onRetry: ctrl.pingNow,
            ),
            const SizedBox(height: 12),
          ],
          if (isOffline && activeOrLatestIncident != null) ...[
            _OfflineAlertBanner(
              incident: activeOrLatestIncident,
              downtimeSec: state.liveDowntimeSec,
              onTap: () => showCrashDetailSheet(
                context,
                incident: activeOrLatestIncident,
                node: node,
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Row 1 (6:4 Ratio): Node Identity + Sparkline | Temp & AC Power
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 6,
                  child: BentoCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _StatusBadge(isOffline: isOffline),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: AppTheme.cardBorder),
                                  ),
                                  child: Text(
                                    'Last: ${formatJakartaClock(node.lastHeartbeatAt, showZone: true)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.tabularStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w500,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          node.hostname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Heartbeat ${state.lastLatencyMs}ms • ${state.usingCachedOnly ? "Local Cache" : "Cloud Sync"}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.tabularStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w400,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        const SizedBox(height: 8),
                        GlowingSparkline(
                          values: latencyValues,
                          height: 46,
                          primaryColor: isOffline ? AppTheme.offlineRed : AppTheme.accentBlue,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 4,
                  child: BentoCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.thermostat_rounded,
                              size: 20,
                              color: node.tempCpuC >= 80
                                  ? AppTheme.offlineRed
                                  : AppTheme.warningAmber,
                            ),
                            const SizedBox(width: 4),
                            const Expanded(
                              child: Text(
                                'Thermal',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '${node.tempCpuC.round()}°C',
                            style: AppTheme.tabularStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w700,
                              height: 1.05,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${node.acOnline ? "AC Online" : "AC Offline"} • ${node.batteryPresent ? "Battery OK" : "No Battery"}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: node.batteryPresent ? AppTheme.textSecondary : AppTheme.warningAmber,
                          ),
                        ),
                        const Spacer(),
                        const SizedBox(height: 8),
                        Text(
                          'SSD: ${node.tempSsdC.round()}° • GPU: ${node.tempGpuC.round()}°',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.tabularStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w500,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Row 2 (1:1 Ratio): Server Health | Watchdog Status
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: BentoCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Server Health',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Center(
                          child: GlowingCircularGauge(
                            progress: state.uptimeHealthPercent / 100.0,
                            size: 86,
                            strokeWidth: 8,
                            gradientColors: const [AppTheme.accentBlue, AppTheme.accentPurple],
                            glowColor: AppTheme.accentCobalt,
                            center: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${state.uptimeHealthPercent}%',
                                  style: AppTheme.tabularStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  _healthLabel(state.uptimeHealthPercent),
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Spacer(),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _MiniStat(
                                label: 'Uptime',
                                value: _formatUptimeShort(node.uptimeSec),
                              ),
                            ),
                            Expanded(
                              child: _MiniStat(
                                label: 'Crashes (30d)',
                                value: '${_countCrashes30d(state.snapshot.incidents)}',
                                alignEnd: true,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: BentoCard(
                    padding: const EdgeInsets.all(14),
                    borderColor: isOffline
                        ? AppTheme.offlineRed.withValues(alpha: 0.55)
                        : null,
                    tintColor: isOffline ? const Color(0xFF211018) : null,
                    onTap: activeOrLatestIncident != null
                        ? () => showCrashDetailSheet(
                              context,
                              incident: activeOrLatestIncident,
                              node: node,
                            )
                        : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Watchdog Status',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: state.isSyncing ? null : ctrl.pingNow,
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: Icon(
                                  Icons.refresh_rounded,
                                  size: 16,
                                  color: state.isSyncing
                                      ? AppTheme.textMuted
                                      : AppTheme.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Center(
                          child: GlowingCircularGauge(
                            progress: isOffline
                                ? 1.0
                                : (state.watchdogCountdownSec / 15.0).clamp(0.08, 1.0),
                            size: 86,
                            strokeWidth: 8,
                            gradientColors: isOffline
                                ? const [AppTheme.offlineRed, AppTheme.glowOrange]
                                : const [AppTheme.glowOrange, AppTheme.accentPurple],
                            glowColor: isOffline ? AppTheme.offlineRed : AppTheme.glowOrange,
                            center: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                    child: Text(
                                      isOffline
                                          ? _formatHms(state.liveDowntimeSec)
                                          : '00:${state.watchdogCountdownSec.toString().padLeft(2, '0')}s',
                                      style: AppTheme.tabularStyle(
                                        fontSize: isOffline ? 13 : 15,
                                        fontWeight: FontWeight.w700,
                                        color: isOffline
                                            ? const Color(0xFFFCA5A5)
                                            : AppTheme.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                                Text(
                                  isOffline
                                      ? _shortOfflineLabel(activeOrLatestIncident?.suspectedCause)
                                      : 'Watching',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: isOffline ? FontWeight.w700 : FontWeight.w500,
                                    color: isOffline
                                        ? AppTheme.offlineRed
                                        : AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Spacer(),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          height: 32,
                          child: ElevatedButton(
                            onPressed: isOffline
                                ? () {
                                    if (activeOrLatestIncident != null) {
                                      showCrashDetailSheet(
                                        context,
                                        incident: activeOrLatestIncident,
                                        node: node,
                                      );
                                    }
                                  }
                                : ctrl.pingNow,
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              elevation: 0,
                              backgroundColor: isOffline
                                  ? AppTheme.offlineRed.withValues(alpha: 0.25)
                                  : Colors.white.withValues(alpha: 0.09),
                              foregroundColor: AppTheme.textPrimary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                                side: BorderSide(
                                  color: isOffline
                                      ? AppTheme.offlineRed.withValues(alpha: 0.6)
                                      : Colors.white.withValues(alpha: 0.14),
                                ),
                              ),
                            ),
                            child: Text(
                              isOffline
                                  ? 'View Cause'
                                  : (state.isSyncing ? 'Syncing...' : 'Ping Now'),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Row 3 (1:1 Ratio): Post-Mortem Checks | CPU Load Wave
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: BentoCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Post-Mortem Checks',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        ...state.postMortemChecks.map(
                          (item) => Padding(
                            padding: const EdgeInsets.only(bottom: 7),
                            child: Row(
                              children: [
                                Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: (item.healthy
                                            ? AppTheme.accentCobalt
                                            : AppTheme.offlineRed)
                                        .withValues(alpha: 0.2),
                                    border: Border.all(
                                      color: item.healthy
                                          ? AppTheme.accentBlue
                                          : AppTheme.offlineRed,
                                    ),
                                  ),
                                  child: Icon(
                                    item.healthy ? Icons.check_rounded : Icons.close_rounded,
                                    size: 12,
                                    color: item.healthy
                                        ? AppTheme.accentBlue
                                        : AppTheme.offlineRed,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    item.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: BentoCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'CPU Load',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '1m avg ${node.loadAvg1m.toStringAsFixed(2)}',
                          style: AppTheme.tabularStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: AppTheme.accentBlue,
                          ),
                        ),
                        const Spacer(),
                        GlowingSparkline(
                          values: cpuValues,
                          height: 58,
                          isWave: true,
                          showDots: false,
                        ),
                        const Spacer(),
                        Text(
                          'Load: ${_cpuLoadLabel(node.cpuPercent)} (${node.cpuPercent.toStringAsFixed(1)}%)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.tabularStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: node.cpuPercent < 40
                                ? AppTheme.onlineGreen
                                : AppTheme.warningAmber,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Row 4: 7-Day Stability Pill Bars & Resource Usage
          StabilityBarChart(
            days: state.snapshot.dailyStability,
            selectedIndex: state.selectedStabilityIndex,
            onSelectDay: ctrl.selectStabilityDay,
          ),
          const SizedBox(height: 12),
          ResourceUsageCard(node: node),
        ],
      ),
    );
  }

  static String _cpuLoadLabel(double cpu) {
    if (cpu < 30) return 'Low';
    if (cpu < 75) return 'Moderate';
    return 'High';
  }

  static String _healthLabel(double pct) {
    if (pct >= 95) return 'Optimal';
    if (pct >= 80) return 'Degraded';
    return 'Critical';
  }

  static int _countCrashes30d(List<IncidentRecord> incidents) {
    final cutoff = DateTime.now().millisecondsSinceEpoch - const Duration(days: 30).inMilliseconds;
    return incidents.where((i) {
      if (i.startedAt < cutoff) return false;
      final cause = i.confirmedCause ?? i.suspectedCause;
      return cause != 'CLEAN_SHUTDOWN' && cause != 'NETWORK_OR_TUNNEL_DROP';
    }).length;
  }

  static String _shortOfflineLabel(String? suspectedCause) {
    switch (suspectedCause) {
      case 'SUSPECTED_THERMAL':
      case 'THERMAL_SHUTDOWN':
        return 'THERMAL';
      case 'SUSPECTED_OS_CRASH':
      case 'KERNEL_OR_OOM_CRASH':
        return 'OS CRASH';
      default:
        return 'POWER LOSS';
    }
  }

  static String _formatUptimeShort(int sec) {
    final days = sec ~/ 86400;
    final hours = (sec % 86400) ~/ 3600;
    final mins = (sec % 3600) ~/ 60;
    if (days > 0) return '${days}d ${hours}h';
    if (hours > 0) return '${hours}h ${mins}m';
    return '${mins}m';
  }

  static String _formatHms(int sec) {
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final s = sec % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

class _StatusBadge extends StatelessWidget {
  final bool isOffline;

  const _StatusBadge({required this.isOffline});

  @override
  Widget build(BuildContext context) {
    final color = isOffline ? AppTheme.offlineRed : AppTheme.onlineGreen;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              boxShadow: [BoxShadow(color: color, blurRadius: 6)],
            ),
          ),
          const SizedBox(width: 5),
          Text(
            isOffline ? 'OFFLINE' : 'ONLINE',
            style: AppTheme.tabularStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;
  final bool alignEnd;

  const _MiniStat({
    required this.label,
    required this.value,
    this.alignEnd = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTheme.tabularStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _OfflineAlertBanner extends StatelessWidget {
  final IncidentRecord incident;
  final int downtimeSec;
  final VoidCallback onTap;

  const _OfflineAlertBanner({
    required this.incident,
    required this.downtimeSec,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return BentoCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      tintColor: const Color(0xFF280D14),
      borderColor: AppTheme.offlineRed.withValues(alpha: 0.65),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppTheme.offlineRed.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.bolt_rounded, color: AppTheme.offlineRed, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Suspected Cause: ${formatCauseLabel(incident.suspectedCause)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Node unreachable for ${downtimeSec ~/ 60}m ${downtimeSec % 60}s • Tap for evidence',
                  style: AppTheme.tabularStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: const Color(0xFFFCA5A5),
                  ),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppTheme.textSecondary),
        ],
      ),
    );
  }
}

class _SyncErrorBanner extends StatelessWidget {
  final String message;
  final bool isSyncing;
  final VoidCallback onRetry;

  const _SyncErrorBanner({
    required this.message,
    required this.isSyncing,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return BentoCard(
      onTap: isSyncing ? null : onRetry,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      tintColor: const Color(0xFF1F1610),
      borderColor: AppTheme.warningAmber.withValues(alpha: 0.55),
      child: Row(
        children: [
          const Icon(Icons.cloud_off_rounded, color: AppTheme.warningAmber, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isSyncing ? 'Checking server status...' : 'Sync failed (Local Cache) — tap to retry',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                Text(
                  message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          const Icon(Icons.refresh_rounded, color: AppTheme.warningAmber, size: 18),
        ],
      ),
    );
  }
}
