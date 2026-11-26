import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/sentinel_provider.dart';
import '../theme.dart';
import '../widgets/bento_card.dart';
import '../widgets/crash_detail_sheet.dart';

class IncidentsScreen extends ConsumerWidget {
  const IncidentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sentinelProvider);
    final ctrl = ref.read(sentinelProvider.notifier);
    final incidents = state.snapshot.incidents;
    final hasCloudConfig = state.apiBaseUrl.isNotEmpty && state.apiToken.isNotEmpty;

    return RefreshIndicator(
      color: AppTheme.accentBlue,
      backgroundColor: AppTheme.cardSurface,
      onRefresh: () => ctrl.refreshIncidents(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 108),
        children: [
        const Text(
          'Incident Logs',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Out-of-band outages & boot post-mortem verdicts (cached offline)',
          style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 16),
        if (incidents.isEmpty)
          const BentoCard(
            child: Text(
              'No incidents recorded yet.',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          )
        else
          ...incidents.map((inc) {
            final isActive = !inc.isResolved;
            final color = isActive
                ? AppTheme.offlineRed
                : (inc.confirmedCause == 'NETWORK_OR_TUNNEL_DROP'
                    ? AppTheme.accentBlue
                    : AppTheme.warningAmber);
            final dt = DateTime.fromMillisecondsSinceEpoch(inc.startedAt);
            final dateLabel =
                '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
                '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: BentoCard(
                borderColor: isActive ? AppTheme.offlineRed.withValues(alpha: 0.55) : null,
                onTap: () => showCrashDetailSheet(
                  context,
                  incident: inc,
                  node: state.node,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: color,
                            boxShadow: [BoxShadow(color: color, blurRadius: 6)],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            formatCauseLabel(inc.displayCause),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        Text(
                          inc.durationSec == null ? 'ACTIVE' : _formatDuration(inc.durationSec!),
                          style: AppTheme.tabularStyle(
                            fontSize: 12,
                            color: color,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      inc.evidenceLogs.isNotEmpty
                          ? inc.evidenceLogs.first
                          : 'Awaiting boot post-mortem evidence...',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.monoStyle(fontSize: 11.5),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          dateLabel,
                          style: AppTheme.tabularStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: AppTheme.textMuted,
                          ),
                        ),
                        const Spacer(),
                        const Text(
                          'Inspect Logs →',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.accentBlue,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
        if (hasCloudConfig) ...[
          const SizedBox(height: 4),
          OutlinedButton(
            onPressed: () => ctrl.refreshIncidents(loadMore: true),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.accentBlue,
              side: const BorderSide(color: AppTheme.cardBorder),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Load Older Incidents'),
          ),
        ],
      ],
      ),
    );
  }

  static String _formatDuration(int sec) {
    final m = sec ~/ 60;
    final s = sec % 60;
    if (m == 0) return '${s}s';
    return '${m}m ${s}s';
  }
}
