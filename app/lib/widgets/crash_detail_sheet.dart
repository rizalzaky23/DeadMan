import 'dart:ui';
import 'package:flutter/material.dart';

import '../data/models.dart';
import '../theme.dart';

Future<void> showCrashDetailSheet(
  BuildContext context, {
  required IncidentRecord incident,
  required NodeStatus node,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _CrashDetailSheet(incident: incident, node: node),
  );
}

class _CrashDetailSheet extends StatelessWidget {
  final IncidentRecord incident;
  final NodeStatus node;

  const _CrashDetailSheet({
    required this.incident,
    required this.node,
  });

  @override
  Widget build(BuildContext context) {
    final isActive = !incident.isResolved;
    final badgeColor = isActive ? AppTheme.offlineRed : AppTheme.warningAmber;
    final causeText = formatCauseLabel(incident.displayCause);
    final summaryText = _describeCause(incident.displayCause, node.batteryPresent);

    return DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (context, scrollController) {
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              decoration: BoxDecoration(
                color: AppTheme.cardSurface.withValues(alpha: 0.94),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Crash Root Cause Detail',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: badgeColor.withValues(alpha: 0.5)),
                        ),
                        child: Text(
                          isActive ? 'ACTIVE OUTAGE' : 'POST-MORTEM',
                          style: AppTheme.tabularStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: badgeColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    summaryText,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecondary,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _DiagnosisBox(
                          title: 'Watchdog Hypothesis',
                          value: formatCauseLabel(incident.suspectedCause),
                          accent: AppTheme.glowOrange,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _DiagnosisBox(
                          title: 'Confirmed Cause',
                          value: incident.confirmedCause != null
                              ? causeText
                              : 'Pending Reboot',
                          accent: incident.confirmedCause != null
                              ? AppTheme.accentBlue
                              : AppTheme.offlineRed,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _MetaChip(
                        label: 'Started',
                        value: _formatClock(incident.startedAt),
                      ),
                      _MetaChip(
                        label: 'Duration',
                        value: _formatDuration(incident.durationSec),
                      ),
                      _MetaChip(
                        label: 'Last Temp',
                        value: '${(incident.lastTempC ?? node.tempCpuC).round()}°C',
                      ),
                      _MetaChip(
                        label: 'Battery',
                        value: node.batteryPresent ? 'Present' : 'Missing',
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Technical Evidence Logs',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF070A12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.cardBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: incident.evidenceLogs.isEmpty
                          ? [
                              Text(
                                'Waiting for server boot post-mortem report...',
                                style: AppTheme.monoStyle(),
                              ),
                            ]
                          : incident.evidenceLogs
                              .map(
                                (line) => Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text(
                                    '• $line',
                                    style: AppTheme.monoStyle(
                                      fontSize: 11.5,
                                      color: AppTheme.accentBlue.withValues(alpha: 0.9),
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static String _formatClock(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  static String _formatDuration(int? sec) {
    if (sec == null) return 'Ongoing';
    final m = sec ~/ 60;
    final s = sec % 60;
    if (m == 0) return '${s}s';
    return '${m}m ${s}s';
  }

  static String _describeCause(String code, bool batteryPresent) {
    switch (code) {
      case 'HARD_POWER_LOSS':
      case 'SUSPECTED_POWER_LOSS':
        return batteryPresent
            ? 'Hard Power Loss: system.journal uncleanly shut down without graceful shutdown.'
            : 'Hard Power Loss: system.journal uncleanly shut down & Battery Missing (instant AC power cut).';
      case 'THERMAL_SHUTDOWN':
      case 'SUSPECTED_THERMAL':
        return 'Thermal Trip: CPU/ACPI temperature crossed critical threshold prior to shutdown.';
      case 'KERNEL_OR_OOM_CRASH':
      case 'SUSPECTED_OS_CRASH':
        return 'OS Crash: Linux kernel panic or OOM killer triggered before heartbeat loss.';
      case 'NETWORK_OR_TUNNEL_DROP':
        return 'Network Drop: Server stayed powered on; only WAN or Cloudflare Tunnel dropped.';
      case 'CLEAN_SHUTDOWN':
        return 'Clean Shutdown: Server was halted or rebooted via system command.';
      default:
        return 'Diagnostic event recorded by SentinelNode Watchdog.';
    }
  }
}

String formatCauseLabel(String code) {
  return code.replaceAll('_', ' ');
}

class _DiagnosisBox extends StatelessWidget {
  final String title;
  final String value;
  final Color accent;

  const _DiagnosisBox({
    required this.title,
    required this.value,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  final String label;
  final String value;

  const _MetaChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.cardBorder),
      ),
      child: Text(
        '$label: $value',
        style: AppTheme.tabularStyle(fontSize: 11, color: AppTheme.textPrimary),
      ),
    );
  }
}
