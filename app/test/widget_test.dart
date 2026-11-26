import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sentinel_node/data/local_db.dart';
import 'package:sentinel_node/data/sentinel_provider.dart';
import 'package:sentinel_node/main.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Widget buildTestApp() {
    return ProviderScope(
      overrides: [
        localDbProvider.overrideWithValue(LocalDb(overridePath: inMemoryDatabasePath)),
      ],
      child: const SentinelNodeApp(),
    );
  }

  testWidgets('Dashboard renders Bento Grid metrics cleanly on phone viewport', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildTestApp());
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Dell Inspiron Server'), findsOneWidget);
    expect(find.text('39°C'), findsOneWidget);
    expect(find.text('Server Health'), findsOneWidget);
    expect(find.text('Watchdog Status'), findsOneWidget);
    expect(find.text('Post-Mortem Checks'), findsOneWidget);
    expect(find.text('CPU Load'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Resource Usage'), 200);
    await tester.pump();

    expect(find.text('7-Day Stability'), findsOneWidget);
    expect(find.text('Resource Usage'), findsOneWidget);
    expect(find.text('EFI Partition'), findsOneWidget);
    expect(find.text('96%'), findsOneWidget);
  });

  testWidgets('Simulating OFFLINE state shows POWER LOSS and opens Root Cause Detail sheet',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildTestApp());
    await tester.pump(const Duration(milliseconds: 200));

    // Navigate to Settings via FloatingGlassNavBar and trigger outage simulator.
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pump(const Duration(milliseconds: 150));

    await tester.tap(find.byType(Switch));
    await tester.pump(const Duration(milliseconds: 250));

    // Return to Dashboard.
    await tester.tap(find.bySemanticsLabel('Dashboard'));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('POWER LOSS'), findsOneWidget);
    expect(find.text('View Cause'), findsOneWidget);

    await tester.tap(find.text('View Cause'));
    await tester.pumpAndSettle();

    expect(find.text('Crash Root Cause Detail'), findsOneWidget);
    expect(find.text('Watchdog Hypothesis'), findsOneWidget);
    expect(find.text('Technical Evidence Logs'), findsOneWidget);
  });

  testWidgets('Terminal tab renders Powerlevel10k prompt and quick command chips', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildTestApp());
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.bySemanticsLabel('Terminal'));
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('Server Terminal'), findsOneWidget);
    expect(find.text('~'), findsOneWidget);
    expect(find.text('uptime'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Docker'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Docker Containers'), findsOneWidget);
  });
}
