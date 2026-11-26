import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/sentinel_provider.dart';
import '../widgets/ambient_background.dart';
import '../widgets/floating_glass_nav.dart';
import 'dashboard_screen.dart';
import 'hardware_screen.dart';
import 'incidents_screen.dart';
import 'settings_screen.dart';
import 'terminal_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _tabIndex = 0;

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
                  HardwareScreen(),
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
