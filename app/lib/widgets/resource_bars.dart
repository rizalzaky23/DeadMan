import 'package:flutter/material.dart';

import '../data/models.dart';
import '../theme.dart';
import 'bento_card.dart';
import 'glowing_circular_gauge.dart';

class ResourceUsageCard extends StatelessWidget {
  final NodeStatus node;

  const ResourceUsageCard({
    super.key,
    required this.node,
  });

  @override
  Widget build(BuildContext context) {
    final efiCritical = node.efivarsPercent >= 90;
    final statusLabel = efiCritical ? 'EFI Warn' : 'Optimal';
    final overallHealth = (100 - ((node.ramPercent + node.diskRootPercent) / 2)).clamp(10, 99).round();

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Resource Usage',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                efiCritical ? 'EFI > 90%' : 'Healthy',
                style: AppTheme.tabularStyle(
                  fontSize: 11,
                  color: efiCritical ? AppTheme.warningAmber : AppTheme.onlineGreen,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              GlowingCircularGauge(
                progress: overallHealth / 100.0,
                size: 86,
                strokeWidth: 7.5,
                gradientColors: const [AppTheme.accentBlue, AppTheme.accentCobalt],
                glowColor: AppTheme.accentCobalt,
                center: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$overallHealth%',
                      style: AppTheme.tabularStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      statusLabel,
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  children: [
                    _LinearResourceBar(
                      label: 'RAM',
                      percent: node.ramPercent,
                      color: AppTheme.accentCobalt,
                    ),
                    const SizedBox(height: 10),
                    _LinearResourceBar(
                      label: 'SSD Storage',
                      percent: node.diskRootPercent,
                      color: AppTheme.accentBlue,
                    ),
                    const SizedBox(height: 10),
                    _LinearResourceBar(
                      label: 'EFI Partition',
                      percent: node.efivarsPercent,
                      color: efiCritical ? AppTheme.warningAmber : AppTheme.accentCobalt,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LinearResourceBar extends StatelessWidget {
  final String label;
  final double percent;
  final Color color;

  const _LinearResourceBar({
    required this.label,
    required this.percent,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = (percent / 100.0).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
            Text(
              '${percent.round()}%',
              style: AppTheme.tabularStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: percent >= 90 ? AppTheme.warningAmber : AppTheme.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Container(
          height: 6,
          width: double.infinity,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: ratio,
            child: Container(
              height: 6,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(999),
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: 0.55),
                    blurRadius: 8,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
