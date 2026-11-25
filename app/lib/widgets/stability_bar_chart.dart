import 'package:flutter/material.dart';

import '../data/models.dart';
import '../theme.dart';
import 'bento_card.dart';

class StabilityBarChart extends StatelessWidget {
  final List<DailyStability> days;
  final int selectedIndex;
  final ValueChanged<int> onSelectDay;

  const StabilityBarChart({
    super.key,
    required this.days,
    required this.selectedIndex,
    required this.onSelectDay,
  });

  @override
  Widget build(BuildContext context) {
    final safeIdx = days.isEmpty ? 0 : selectedIndex.clamp(0, days.length - 1);

    return BentoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '7-Day Stability',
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
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: Colors.white.withValues(alpha: 0.06),
                  border: Border.all(color: AppTheme.cardBorder),
                ),
                child: Text(
                  'This Week',
                  style: AppTheme.tabularStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 138,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(days.length, (i) {
                final item = days[i];
                final isSelected = i == safeIdx;
                final ratio = (item.uptimePercent / 100.0).clamp(0.18, 1.0);

                return Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onSelectDay(i),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        SizedBox(
                          height: 26,
                          child: isSelected
                              ? Center(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF1E293B),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: AppTheme.accentBlue.withValues(alpha: 0.45),
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: AppTheme.accentCobalt.withValues(alpha: 0.3),
                                          blurRadius: 8,
                                        ),
                                      ],
                                    ),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        '${item.uptimeHours.toStringAsFixed(1)}h',
                                        style: AppTheme.tabularStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: 11,
                          height: 78,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          alignment: Alignment.bottomCenter,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 280),
                            width: 11,
                            height: 78 * ratio,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: isSelected
                                    ? const [AppTheme.accentBlue, AppTheme.accentCobalt]
                                    : [
                                        AppTheme.accentCobalt.withValues(alpha: 0.9),
                                        AppTheme.glowBlue.withValues(alpha: 0.8),
                                      ],
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: (isSelected ? AppTheme.accentBlue : AppTheme.glowBlue)
                                      .withValues(alpha: isSelected ? 0.55 : 0.3),
                                  blurRadius: isSelected ? 12 : 6,
                                  spreadRadius: isSelected ? 1 : 0,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          item.day,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                            color: isSelected ? AppTheme.textPrimary : AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}
