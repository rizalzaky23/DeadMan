import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/sentinel_provider.dart';
import '../theme.dart';
import '../widgets/bento_card.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _tokenCtrl;
  late final TextEditingController _nodeCtrl;
  bool _syncedFromBootstrap = false;

  @override
  void initState() {
    super.initState();
    final st = ref.read(sentinelProvider);
    _urlCtrl = TextEditingController(text: st.apiBaseUrl);
    _tokenCtrl = TextEditingController(text: st.apiToken);
    _nodeCtrl = TextEditingController(text: st.nodeId);
    _syncedFromBootstrap = !st.isLoadingCache;
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    _nodeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<SentinelState>(sentinelProvider, (prev, next) {
      if (!_syncedFromBootstrap && !next.isLoadingCache) {
        _syncedFromBootstrap = true;
        if (_urlCtrl.text.isEmpty && next.apiBaseUrl.isNotEmpty) {
          _urlCtrl.text = next.apiBaseUrl;
        }
        if (_tokenCtrl.text.isEmpty && next.apiToken.isNotEmpty) {
          _tokenCtrl.text = next.apiToken;
        }
        if (next.nodeId.isNotEmpty && _nodeCtrl.text != next.nodeId) {
          _nodeCtrl.text = next.nodeId;
        }
      }
    });

    final state = ref.watch(sentinelProvider);
    final ctrl = ref.read(sentinelProvider.notifier);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 108),
      children: [
        const Text(
          'Watchdog Settings',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Cloudflare Workers relay & offline-first test controls',
          style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 16),
        BentoCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Outage Visual Simulator',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Simulate Hard Power Loss',
                          style: TextStyle(fontSize: 13.5, color: AppTheme.textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          state.isOffline
                              ? 'State: OFFLINE (Red ambient glow & live downtime)'
                              : 'State: ONLINE (15s heartbeat countdown)',
                          style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Switch.adaptive(
                    value: state.isOffline,
                    activeTrackColor: AppTheme.offlineRed,
                    onChanged: (_) => ctrl.toggleSimulatedOutage(),
                  ),
                ],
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
                'Cloud Watchdog API',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              _GlassTextField(
                controller: _urlCtrl,
                label: 'Worker Base URL',
                hint: 'https://sentinel-cloud.yourname.workers.dev',
              ),
              const SizedBox(height: 10),
              _GlassTextField(
                controller: _tokenCtrl,
                label: 'Client Bearer Token',
                hint: 'Bearer token configured in Wrangler',
                obscure: true,
              ),
              const SizedBox(height: 10),
              _GlassTextField(
                controller: _nodeCtrl,
                label: 'Node ID',
                hint: 'dell-inspiron-01',
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () async {
                    await ctrl.updateConfig(
                      apiBaseUrl: _urlCtrl.text,
                      apiToken: _tokenCtrl.text,
                      nodeId: _nodeCtrl.text,
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Configuration saved & synced')),
                      );
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentCobalt,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Save & Sync Now'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _GlassTextField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String hint;
  final bool obscure;

  const _GlassTextField({
    required this.controller,
    required this.label,
    required this.hint,
    this.obscure = false,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        hintStyle: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.04),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppTheme.cardBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppTheme.cardBorder),
        ),
      ),
    );
  }
}
