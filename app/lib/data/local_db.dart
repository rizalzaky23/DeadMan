import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'jakarta_time.dart';
import 'models.dart';

// shortcut: Uses direct sqflite with PRD Section 7 SQL schema instead of Drift codegen to stay minimal.
class LocalDb {
  final String? overridePath;
  Database? _db;

  LocalDb({this.overridePath});

  Future<Database> _open() async {
    if (_db != null && _db!.isOpen) return _db!;
    final dbPath = overridePath ?? p.join(await getDatabasesPath(), 'sentinel_node.db');
    _db = await openDatabase(
      dbPath,
      version: 3,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE node_status (
            node_id TEXT PRIMARY KEY,
            hostname TEXT NOT NULL,
            status TEXT NOT NULL,
            last_heartbeat_at INTEGER NOT NULL,
            uptime_sec INTEGER NOT NULL,
            cpu_percent REAL NOT NULL,
            load_avg_1m REAL NOT NULL,
            ram_percent REAL NOT NULL,
            disk_root_percent REAL NOT NULL,
            efivars_percent REAL NOT NULL,
            temp_cpu_c REAL NOT NULL,
            temp_ssd_c REAL NOT NULL,
            temp_gpu_c REAL NOT NULL,
            ac_online INTEGER NOT NULL,
            battery_present INTEGER NOT NULL,
            active_incident_id TEXT,
            power_off_retract_count INTEGER DEFAULT 0,
            containers_json TEXT DEFAULT '[]'
          )
        ''');

        await db.execute('''
          CREATE TABLE incidents (
            id TEXT PRIMARY KEY,
            node_id TEXT NOT NULL,
            started_at INTEGER NOT NULL,
            ended_at INTEGER,
            duration_sec INTEGER,
            suspected_cause TEXT NOT NULL,
            confirmed_cause TEXT,
            last_temp_c REAL,
            last_ram_percent REAL,
            last_ac_online INTEGER,
            evidence_logs TEXT,
            is_resolved INTEGER DEFAULT 0
          )
        ''');

        await db.execute('''
          CREATE TABLE telemetry_points (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            node_id TEXT NOT NULL,
            recorded_at INTEGER NOT NULL,
            cpu_percent REAL NOT NULL,
            temp_cpu_c REAL NOT NULL,
            latency_ms INTEGER NOT NULL
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE node_status ADD COLUMN power_off_retract_count INTEGER DEFAULT 0',
          );
        }
        if (oldVersion < 3) {
          await db.execute(
            "ALTER TABLE node_status ADD COLUMN containers_json TEXT DEFAULT '[]'",
          );
        }
      },
    );
    return _db!;
  }

  Future<DashboardSnapshot> loadCachedSnapshot(String nodeId) async {
    final db = await _open();
    final nodeRows = await db.query(
      'node_status',
      where: 'node_id = ?',
      whereArgs: [nodeId],
      limit: 1,
    );

    if (nodeRows.isEmpty) {
      final seed = DashboardSnapshot.seededDefault(nodeId: nodeId);
      if (nodeId == 'dell-inspiron-01') {
        await saveSnapshot(seed);
      }
      return seed;
    }

    final node = NodeStatus.fromMap(nodeRows.first);
    final incRows = await db.query(
      'incidents',
      where: 'node_id = ?',
      whereArgs: [nodeId],
      orderBy: 'started_at DESC',
      limit: 30,
    );
    final incidents = incRows.map(IncidentRecord.fromMap).toList();

    final sparkRows = await db.query(
      'telemetry_points',
      where: 'node_id = ?',
      whereArgs: [nodeId],
      orderBy: 'recorded_at DESC',
      limit: 240,
    );
    final sparkline = sparkRows.map(TelemetryPoint.fromMap).toList().reversed.toList();

    final activeIncident = node.activeIncidentId != null
        ? incidents.where((i) => i.id == node.activeIncidentId).firstOrNull
        : incidents.where((i) => !i.isResolved).firstOrNull;

    return DashboardSnapshot(
      nodeStatus: node,
      activeIncident: activeIncident,
      incidents: incidents,
      sparklinePoints: sparkline,
      dailyStability: _computeDailyFromIncidents(incidents),
    );
  }

  Future<void> saveSnapshot(DashboardSnapshot snapshot) async {
    final db = await _open();
    await db.transaction((txn) async {
      await txn.insert(
        'node_status',
        snapshot.nodeStatus.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      for (final inc in snapshot.incidents) {
        await txn.insert(
          'incidents',
          inc.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      if (snapshot.activeIncident != null) {
        await txn.insert(
          'incidents',
          snapshot.activeIncident!.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      if (snapshot.sparklinePoints.isNotEmpty) {
        await txn.delete(
          'telemetry_points',
          where: 'node_id = ?',
          whereArgs: [snapshot.nodeStatus.nodeId],
        );
        for (final pt in snapshot.sparklinePoints) {
          await txn.insert('telemetry_points', pt.toDbMap());
        }
      }
    });
  }

  List<DailyStability> _computeDailyFromIncidents(List<IncidentRecord> incidents) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final nowJkt = toJakartaDateTime(nowMs);
    const labels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final out = <DailyStability>[];

    for (var offset = 6; offset >= 0; offset--) {
      final dayJkt = DateTime.utc(nowJkt.year, nowJkt.month, nowJkt.day).subtract(Duration(days: offset));
      final dayStartMs = dayJkt.subtract(kJakartaOffset).millisecondsSinceEpoch;
      final dayEndMs = dayJkt.add(const Duration(days: 1)).subtract(kJakartaOffset).millisecondsSinceEpoch.clamp(0, nowMs);
      final windowMs = (dayEndMs - dayStartMs).clamp(1, 86400000);

      var downMs = 0;
      for (final inc in incidents) {
        final incEnd = inc.endedAt ?? nowMs;
        final overlapStart = inc.startedAt > dayStartMs ? inc.startedAt : dayStartMs;
        final overlapEnd = incEnd < dayEndMs ? incEnd : dayEndMs;
        if (overlapEnd > overlapStart) {
          downMs += overlapEnd - overlapStart;
        }
      }

      final clampedDown = downMs.clamp(0, windowMs);
      final pct = ((windowMs - clampedDown) / windowMs) * 100.0;
      final hrs = (windowMs - clampedDown) / 3600000.0;

      out.add(DailyStability(
        day: labels[dayJkt.weekday - 1],
        date: '${dayJkt.year}-${dayJkt.month.toString().padLeft(2, '0')}-${dayJkt.day.toString().padLeft(2, '0')}',
        uptimePercent: double.parse(pct.toStringAsFixed(1)),
        uptimeHours: double.parse(hrs.toStringAsFixed(1)),
      ));
    }
    return out;
  }

  Future<void> saveIncidents(List<IncidentRecord> incidents) async {
    if (incidents.isEmpty) return;
    final db = await _open();
    await db.transaction((txn) async {
      for (final inc in incidents) {
        await txn.insert(
          'incidents',
          inc.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  /// Updates SQLite directly from an FCM data payload (works in background/terminated isolate).
  Future<void> applyFcmPayload(Map<String, dynamic> data) async {
    final nodeId = data['node_id']?.toString();
    final status = data['status']?.toString().toUpperCase();
    if (nodeId == null || nodeId.isEmpty || status == null) return;

    final db = await _open();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final incidentId = data['incident_id']?.toString();
    final startedAt = int.tryParse(data['started_at']?.toString() ?? '') ?? nowMs;

    await db.transaction((txn) async {
      if (status == 'OFFLINE') {
        await txn.update(
          'node_status',
          {
            'status': 'OFFLINE',
            if (incidentId != null && incidentId.isNotEmpty) 'active_incident_id': incidentId,
          },
          where: 'node_id = ?',
          whereArgs: [nodeId],
        );
        if (incidentId != null && incidentId.isNotEmpty) {
          final suspected = data['suspected_cause']?.toString() ?? 'SUSPECTED_POWER_LOSS';
          await txn.insert(
            'incidents',
            IncidentRecord(
              id: incidentId,
              nodeId: nodeId,
              startedAt: startedAt,
              suspectedCause: suspected,
              evidenceLogs: const ['fcm: High-priority outage alert received from Watchdog'],
              isResolved: false,
            ).toDbMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      } else if (status == 'ONLINE') {
        await txn.update(
          'node_status',
          {'status': 'ONLINE', 'last_heartbeat_at': nowMs, 'active_incident_id': null},
          where: 'node_id = ?',
          whereArgs: [nodeId],
        );
        final confirmed = data['confirmed_cause']?.toString();
        if (incidentId != null && incidentId.isNotEmpty && confirmed != null) {
          final rows = await txn.query(
            'incidents',
            columns: ['started_at'],
            where: 'id = ?',
            whereArgs: [incidentId],
            limit: 1,
          );
          final incStart = rows.isNotEmpty ? (rows.first['started_at'] as num?)?.toInt() : null;
          final durationSec = incStart != null
              ? ((nowMs - incStart) / 1000).floor().clamp(0, 99999999)
              : null;
          await txn.update(
            'incidents',
            {
              'ended_at': nowMs,
              'duration_sec': ?durationSec,
              'confirmed_cause': confirmed,
              'is_resolved': 1,
            },
            where: 'id = ?',
            whereArgs: [incidentId],
          );
        }
      }
    });
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
