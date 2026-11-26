import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/sentinel_provider.dart';
import '../theme.dart';
import '../widgets/bento_card.dart';

class HardwareScreen extends ConsumerWidget {
  const HardwareScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final node = ref.watch(sentinelProvider).node;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 108),
      children: [
        const Text(
          'Hardware & SMART',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${node.hostname} • Physical power, thermal & NVMe/SATA telemetry',
          style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 16),
        BentoCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Power Supply & Battery Guard',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              _InfoRow(
                label: 'AC Adapter (ACPI0003)',
                value: node.acOnline ? 'Online' : 'Offline',
                valueColor: node.acOnline ? AppTheme.onlineGreen : AppTheme.offlineRed,
              ),
              _InfoRow(
                label: 'Internal Battery',
                value: node.batteryPresent ? 'Detected' : 'Missing (0%)',
                valueColor: node.batteryPresent ? AppTheme.onlineGreen : AppTheme.warningAmber,
              ),
              _InfoRow(
                label: 'Power Loss Risk',
                value: node.batteryPresent ? 'Protected (Battery Present)' : 'High without UPS / Battery',
                valueColor: node.batteryPresent ? AppTheme.onlineGreen : AppTheme.warningAmber,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        BentoCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Thermal Sensors (hwmon)',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              _InfoRow(
                label: 'CPU Package (coretemp)',
                value: '${node.tempCpuC.toStringAsFixed(1)} °C',
              ),
              _InfoRow(
                label: 'SSD Drive',
                value: '${node.tempSsdC.toStringAsFixed(1)} °C',
              ),
              _InfoRow(
                label: 'Discrete GPU',
                value: '${node.tempGpuC.toStringAsFixed(1)} °C',
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        BentoCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'SMART SSD & EFI Firmware',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              _InfoRow(
                label: 'SMART Thermal Status',
                value: node.tempSsdC >= 65 ? 'WARNING (${node.tempSsdC.round()}°C)' : 'PASSED',
                valueColor: node.tempSsdC >= 65 ? AppTheme.offlineRed : AppTheme.onlineGreen,
              ),
              _InfoRow(
                label: 'Power-Off Retract Count',
                value: (node.powerOffRetractCount ?? 0) > 0
                    ? '${node.powerOffRetractCount}'
                    : 'Pending post-mortem',
                valueColor: (node.powerOffRetractCount ?? 0) > 0
                    ? AppTheme.warningAmber
                    : AppTheme.textSecondary,
              ),
              _InfoRow(
                label: 'EFI Vars (/sys/firmware/efi)',
                value: '${node.efivarsPercent.round()}% used',
                valueColor: node.efivarsPercent >= 90 ? AppTheme.warningAmber : AppTheme.textPrimary,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;

  const _InfoRow({
    required this.label,
    required this.value,
    this.valueColor = AppTheme.textPrimary,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
          ),
          Text(
            value,
            style: AppTheme.tabularStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}
