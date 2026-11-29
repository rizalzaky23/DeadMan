import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/sentinel_provider.dart';
import '../widgets/ambient_background.dart';
import '../widgets/floating_glass_nav.dart';
import 'dashboard_screen.dart';
import 'docker_screen.dart';
import 'incidents_screen.dart';
import 'settings_screen.dart';
import 'terminal_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> with WidgetsBindingObserver {
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final st = ref.read(sentinelProvider);
      if (st.apiBaseUrl.isNotEmpty && st.apiToken.isNotEmpty && !st.isSyncing) {
        ref.read(sentinelProvider.notifier).pingNow();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOffline = ref.watch(sentinelProvider.select((s) => s.isOffline));

    return Scaffold(
      body: AmbientBackground(
        isOffline: isOffline,
        child: Stack(
          children: [
            SafeArea(
              bottom: false,
              child: IndexedStack(
                index: _tabIndex,
                children: const [
                  DashboardScreen(),
                  IncidentsScreen(),
                  DockerHubScreen(),
                  TerminalScreen(),
                  SettingsScreen(),
                ],
              ),
            ),
            Positioned(
              left: 20,
              right: 20,
              bottom: MediaQuery.paddingOf(context).bottom + 14,
              child: FloatingGlassNavBar(
                currentIndex: _tabIndex,
                onTap: (idx) => setState(() => _tabIndex = idx),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
