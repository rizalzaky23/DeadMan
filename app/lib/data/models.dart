import 'dart:convert';

class DockerContainer {
  final String id;
  final String name;
  final String image;
  final String state; // running | exited | restarting | paused
  final String status;
  final String ports;

  const DockerContainer({
    required this.id,
    required this.name,
    required this.image,
    required this.state,
    required this.status,
    this.ports = '',
  });

  bool get isRunning => state.toLowerCase() == 'running';

  factory DockerContainer.fromMap(Map<String, dynamic> map) {
    return DockerContainer(
      id: map['id']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      image: map['image']?.toString() ?? '',
      state: (map['state']?.toString() ?? 'unknown').toLowerCase(),
      status: map['status']?.toString() ?? '',
      ports: map['ports']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'image': image,
        'state': state,
        'status': status,
        'ports': ports,
      };
}

class NodeStatus {
  final String nodeId;
  final String hostname;
  final String status; // 'ONLINE' | 'OFFLINE'
  final int lastHeartbeatAt; // Unix ms
  final int uptimeSec;
  final double cpuPercent;
  final double loadAvg1m;
  final double ramPercent;
  final double diskRootPercent;
  final double efivarsPercent;
  final double tempCpuC;
  final double tempSsdC;
  final double tempGpuC;
  final bool acOnline;
  final bool batteryPresent;
  final String? activeIncidentId;
  final int? powerOffRetractCount;
  final List<DockerContainer> containers;

  const NodeStatus({
    required this.nodeId,
    required this.hostname,
    required this.status,
    required this.lastHeartbeatAt,
    required this.uptimeSec,
    required this.cpuPercent,
    required this.loadAvg1m,
    required this.ramPercent,
    required this.diskRootPercent,
    required this.efivarsPercent,
    required this.tempCpuC,
    required this.tempSsdC,
    required this.tempGpuC,
    required this.acOnline,
    required this.batteryPresent,
    this.activeIncidentId,
    this.powerOffRetractCount,
    this.containers = const [],
  });

  bool get isOffline => status.toUpperCase() == 'OFFLINE';

  NodeStatus copyWith({
    String? status,
    int? lastHeartbeatAt,
    int? uptimeSec,
    double? cpuPercent,
    double? loadAvg1m,
    double? ramPercent,
    double? diskRootPercent,
    double? efivarsPercent,
    double? tempCpuC,
    double? tempSsdC,
    double? tempGpuC,
    bool? acOnline,
    bool? batteryPresent,
    String? activeIncidentId,
    bool clearActiveIncident = false,
    int? powerOffRetractCount,
    List<DockerContainer>? containers,
  }) {
    return NodeStatus(
      nodeId: nodeId,
      hostname: hostname,
      status: status ?? this.status,
      lastHeartbeatAt: lastHeartbeatAt ?? this.lastHeartbeatAt,
      uptimeSec: uptimeSec ?? this.uptimeSec,
      cpuPercent: cpuPercent ?? this.cpuPercent,
      loadAvg1m: loadAvg1m ?? this.loadAvg1m,
      ramPercent: ramPercent ?? this.ramPercent,
      diskRootPercent: diskRootPercent ?? this.diskRootPercent,
      efivarsPercent: efivarsPercent ?? this.efivarsPercent,
      tempCpuC: tempCpuC ?? this.tempCpuC,
      tempSsdC: tempSsdC ?? this.tempSsdC,
      tempGpuC: tempGpuC ?? this.tempGpuC,
      acOnline: acOnline ?? this.acOnline,
      batteryPresent: batteryPresent ?? this.batteryPresent,
      activeIncidentId: clearActiveIncident ? null : (activeIncidentId ?? this.activeIncidentId),
      powerOffRetractCount: powerOffRetractCount ?? this.powerOffRetractCount,
      containers: containers ?? this.containers,
    );
  }

  factory NodeStatus.fromMap(Map<String, dynamic> map) {
    final rawContainers = map['containers_json'] ?? map['containers'];
    List<DockerContainer> parsedContainers = const [];
    if (rawContainers is String && rawContainers.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawContainers);
        if (decoded is List) {
          parsedContainers = decoded
              .whereType<Map<String, dynamic>>()
              .map(DockerContainer.fromMap)
              .toList();
        }
      } catch (_) {}
    } else if (rawContainers is List) {
      parsedContainers = rawContainers
          .whereType<Map<String, dynamic>>()
          .map(DockerContainer.fromMap)
          .toList();
    }

    return NodeStatus(
      nodeId: map['node_id'] as String? ?? 'dell-inspiron-01',
      hostname: map['hostname'] as String? ?? 'Dell Inspiron Server',
      status: map['status'] as String? ?? 'ONLINE',
      lastHeartbeatAt: (map['last_heartbeat_at'] as num?)?.toInt() ?? 0,
      uptimeSec: (map['uptime_sec'] as num?)?.toInt() ?? 0,
      cpuPercent: (map['cpu_percent'] as num?)?.toDouble() ?? 0,
      loadAvg1m: (map['load_avg_1m'] as num?)?.toDouble() ?? 0,
      ramPercent: (map['ram_percent'] as num?)?.toDouble() ?? 0,
      diskRootPercent: (map['disk_root_percent'] as num?)?.toDouble() ?? 0,
      efivarsPercent: (map['efivars_percent'] as num?)?.toDouble() ?? 0,
      tempCpuC: (map['temp_cpu_c'] as num?)?.toDouble() ?? 0,
      tempSsdC: (map['temp_ssd_c'] as num?)?.toDouble() ?? 0,
      tempGpuC: (map['temp_gpu_c'] as num?)?.toDouble() ?? 0,
      acOnline: (map['ac_online'] == 1 || map['ac_online'] == true),
      batteryPresent: (map['battery_present'] == 1 || map['battery_present'] == true),
      activeIncidentId: map['active_incident_id'] as String?,
      powerOffRetractCount: (map['power_off_retract_count'] as num?)?.toInt(),
      containers: parsedContainers,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'node_id': nodeId,
      'hostname': hostname,
      'status': status,
      'last_heartbeat_at': lastHeartbeatAt,
      'uptime_sec': uptimeSec,
      'cpu_percent': cpuPercent,
      'load_avg_1m': loadAvg1m,
      'ram_percent': ramPercent,
      'disk_root_percent': diskRootPercent,
      'efivars_percent': efivarsPercent,
      'temp_cpu_c': tempCpuC,
      'temp_ssd_c': tempSsdC,
      'temp_gpu_c': tempGpuC,
      'ac_online': acOnline ? 1 : 0,
      'battery_present': batteryPresent ? 1 : 0,
      'active_incident_id': activeIncidentId,
      'power_off_retract_count': powerOffRetractCount ?? 0,
      'containers_json': jsonEncode(containers.map((c) => c.toMap()).toList()),
    };
  }
}

class IncidentRecord {
  final String id;
  final String nodeId;
  final int startedAt;
  final int? endedAt;
  final int? durationSec;
  final String suspectedCause;
  final String? confirmedCause;
  final double? lastTempC;
  final double? lastRamPercent;
  final bool? lastAcOnline;
  final List<String> evidenceLogs;
  final bool isResolved;

  const IncidentRecord({
    required this.id,
    required this.nodeId,
    required this.startedAt,
    this.endedAt,
    this.durationSec,
    required this.suspectedCause,
    this.confirmedCause,
    this.lastTempC,
    this.lastRamPercent,
    this.lastAcOnline,
    required this.evidenceLogs,
    required this.isResolved,
  });

  String get displayCause => confirmedCause ?? suspectedCause;

  factory IncidentRecord.fromMap(Map<String, dynamic> map) {
    final rawLogs = map['evidence_logs'];
    List<String> parsedLogs = const [];
    if (rawLogs is String && rawLogs.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawLogs);
        if (decoded is List) {
          parsedLogs = decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {
        parsedLogs = [rawLogs];
      }
    } else if (rawLogs is List) {
      parsedLogs = rawLogs.map((e) => e.toString()).toList();
    }

    return IncidentRecord(
      id: map['id'] as String,
      nodeId: map['node_id'] as String? ?? 'dell-inspiron-01',
      startedAt: (map['started_at'] as num).toInt(),
      endedAt: (map['ended_at'] as num?)?.toInt(),
      durationSec: (map['duration_sec'] as num?)?.toInt(),
      suspectedCause: map['suspected_cause'] as String? ?? 'SUSPECTED_POWER_LOSS',
      confirmedCause: map['confirmed_cause'] as String?,
      lastTempC: (map['last_temp_c'] as num?)?.toDouble(),
      lastRamPercent: (map['last_ram_percent'] as num?)?.toDouble(),
      lastAcOnline: map['last_ac_online'] == null
          ? null
          : (map['last_ac_online'] == 1 || map['last_ac_online'] == true),
      evidenceLogs: parsedLogs,
      isResolved: (map['is_resolved'] == 1 || map['is_resolved'] == true),
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'node_id': nodeId,
      'started_at': startedAt,
      'ended_at': endedAt,
      'duration_sec': durationSec,
      'suspected_cause': suspectedCause,
      'confirmed_cause': confirmedCause,
      'last_temp_c': lastTempC,
      'last_ram_percent': lastRamPercent,
      'last_ac_online': lastAcOnline == null ? null : (lastAcOnline! ? 1 : 0),
      'evidence_logs': jsonEncode(evidenceLogs),
      'is_resolved': isResolved ? 1 : 0,
    };
  }
}

class TelemetryPoint {
  final int? id;
  final String nodeId;
  final int recordedAt;
  final double cpuPercent;
  final double tempCpuC;
  final int latencyMs;

  const TelemetryPoint({
    this.id,
    required this.nodeId,
    required this.recordedAt,
    required this.cpuPercent,
    required this.tempCpuC,
    required this.latencyMs,
  });

  factory TelemetryPoint.fromMap(Map<String, dynamic> map) {
    return TelemetryPoint(
      id: (map['id'] as num?)?.toInt(),
      nodeId: map['node_id'] as String? ?? 'dell-inspiron-01',
      recordedAt: (map['recorded_at'] as num).toInt(),
      cpuPercent: (map['cpu_percent'] as num?)?.toDouble() ?? 0,
      tempCpuC: (map['temp_cpu_c'] as num?)?.toDouble() ?? 0,
      latencyMs: (map['latency_ms'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'node_id': nodeId,
      'recorded_at': recordedAt,
      'cpu_percent': cpuPercent,
      'temp_cpu_c': tempCpuC,
      'latency_ms': latencyMs,
    };
  }
}

class DailyStability {
  final String day;
  final String date;
  final double uptimePercent;
  final double uptimeHours;

  const DailyStability({
    required this.day,
    required this.date,
    required this.uptimePercent,
    required this.uptimeHours,
  });

  factory DailyStability.fromJson(Map<String, dynamic> map) {
    return DailyStability(
      day: map['day'] as String? ?? 'Mon',
      date: map['date'] as String? ?? '',
      uptimePercent: (map['uptime_percent'] as num?)?.toDouble() ?? 100.0,
      uptimeHours: (map['uptime_hours'] as num?)?.toDouble() ?? 24.0,
    );
  }
}

class PostMortemCheck {
  final String label;
  final String statusText;
  final bool healthy;

  const PostMortemCheck({
    required this.label,
    required this.statusText,
    required this.healthy,
  });
}

class DashboardSnapshot {
  final NodeStatus nodeStatus;
  final IncidentRecord? activeIncident;
  final List<IncidentRecord> incidents;
  final List<TelemetryPoint> sparklinePoints;
  final List<DailyStability> dailyStability;

  const DashboardSnapshot({
    required this.nodeStatus,
    this.activeIncident,
    required this.incidents,
    required this.sparklinePoints,
    required this.dailyStability,
  });

  factory DashboardSnapshot.fromApiJson(
    Map<String, dynamic> json, {
    String fallbackNodeId = 'dell-inspiron-01',
  }) {
    final fallback = DashboardSnapshot.seededDefault(nodeId: fallbackNodeId);
    final nodeMap = json['node_status'] as Map<String, dynamic>?;
    final node = nodeMap != null ? NodeStatus.fromMap(nodeMap) : fallback.nodeStatus;

    final activeMap = json['active_incident'] as Map<String, dynamic>?;
    final activeInc = activeMap != null ? IncidentRecord.fromMap(activeMap) : null;

    final recentRaw = (json['recent_incidents'] as List?) ?? const [];
    final incidents = recentRaw
        .whereType<Map<String, dynamic>>()
        .map(IncidentRecord.fromMap)
        .toList();

    final sparkRaw = (json['sparkline_points'] as List?) ?? const [];
    final sparkPoints = sparkRaw
        .whereType<Map<String, dynamic>>()
        .map(TelemetryPoint.fromMap)
        .toList();

    final dailyRaw = (json['daily_stability'] as List?) ?? const [];
    final daily = dailyRaw
        .whereType<Map<String, dynamic>>()
        .map(DailyStability.fromJson)
        .toList();

    return DashboardSnapshot(
      nodeStatus: node,
      activeIncident: activeInc,
      incidents: incidents,
      sparklinePoints: sparkPoints,
      dailyStability: daily.isNotEmpty ? daily : fallback.dailyStability,
    );
  }

  /// Offline-first seed reflecting Dell Inspiron 14-3467 diagnostics.
  factory DashboardSnapshot.seededDefault({String nodeId = 'dell-inspiron-01', int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final isDefaultNode = nodeId == 'dell-inspiron-01';

    final node = NodeStatus(
      nodeId: nodeId,
      hostname: isDefaultNode ? 'Dell Inspiron Server' : nodeId,
      status: 'ONLINE',
      lastHeartbeatAt: now - 4000,
      uptimeSec: isDefaultNode ? 18420 : 0,
      cpuPercent: isDefaultNode ? 4.2 : 0,
      loadAvg1m: isDefaultNode ? 0.18 : 0,
      ramPercent: isDefaultNode ? 24.0 : 0,
      diskRootPercent: isDefaultNode ? 14.0 : 0,
      efivarsPercent: isDefaultNode ? 96.0 : 0,
      tempCpuC: isDefaultNode ? 39.0 : 0,
      tempSsdC: isDefaultNode ? 40.0 : 0,
      tempGpuC: isDefaultNode ? 45.0 : 0,
      acOnline: true,
      batteryPresent: false,
      activeIncidentId: null,
      powerOffRetractCount: isDefaultNode ? 255 : 0,
    );

    if (!isDefaultNode) {
      return DashboardSnapshot(
        nodeStatus: node,
        activeIncident: null,
        incidents: const [],
        sparklinePoints: const [],
        dailyStability: const [],
      );
    }

    final incidents = [
      IncidentRecord(
        id: 'inc_25nov_01',
        nodeId: nodeId,
        startedAt: now - const Duration(hours: 6, minutes: 10).inMilliseconds,
        endedAt: now - const Duration(hours: 6, minutes: 9, seconds: 21).inMilliseconds,
        durationSec: 39,
        suspectedCause: 'SUSPECTED_POWER_LOSS',
        confirmedCause: 'HARD_POWER_LOSS',
        lastTempC: 39.0,
        lastRamPercent: 23.8,
        lastAcOnline: true,
        evidenceLogs: const [
          'systemd-journald: system.journal corrupted or uncleanly shut down, renaming and replacing.',
          'upower: battery-missing (0%), line_power_AC online=yes',
          'last -x: no graceful shutdown before boot 14580f6f',
          'SMART V-GEN10SM21AR256 Power-Off_Retract_Count: 255',
        ],
        isResolved: true,
      ),
      IncidentRecord(
        id: 'inc_24nov_01',
        nodeId: nodeId,
        startedAt: now - const Duration(days: 1, hours: 6).inMilliseconds,
        endedAt: now - const Duration(days: 1, hours: 5, minutes: 21).inMilliseconds,
        durationSec: 2350, // 39m 10s
        suspectedCause: 'SUSPECTED_POWER_LOSS',
        confirmedCause: 'HARD_POWER_LOSS',
        lastTempC: 40.0,
        lastRamPercent: 25.6,
        lastAcOnline: true,
        evidenceLogs: const [
          'systemd-journald: system.journal corrupted or uncleanly shut down',
          'sar -u: CPU idle 95.6% prior to abrupt power cut',
          'upower: battery-missing — AC micro-outage caused instant off',
        ],
        isResolved: true,
      ),
      IncidentRecord(
        id: 'inc_18nov_01',
        nodeId: nodeId,
        startedAt: now - const Duration(days: 6, hours: 10).inMilliseconds,
        endedAt: now - const Duration(days: 6, hours: 9, minutes: 58).inMilliseconds,
        durationSec: 124,
        suspectedCause: 'SUSPECTED_POWER_LOSS',
        confirmedCause: 'NETWORK_OR_TUNNEL_DROP',
        lastTempC: 38.5,
        lastRamPercent: 22.1,
        lastAcOnline: true,
        evidenceLogs: const [
          'cloudflared: connection lost; uptime_sec continuous without OS reboot',
          'agent offline_buffer.json reconciled on reconnect',
        ],
        isResolved: true,
      ),
    ];

    final latencies = [24, 28, 22, 31, 45, 29, 25, 34, 42, 30, 26, 23];
    final cpus = [3.8, 4.1, 3.6, 5.2, 6.4, 4.8, 3.9, 4.4, 5.1, 4.0, 4.3, 4.2];
    final sparkline = List<TelemetryPoint>.generate(latencies.length, (i) {
      return TelemetryPoint(
        id: i + 1,
        nodeId: nodeId,
        recordedAt: now - (latencies.length - i) * 15000,
        cpuPercent: cpus[i],
        tempCpuC: 39.0,
        latencyMs: latencies[i],
      );
    });

    const daily = [
      DailyStability(day: 'Mon', date: '2026-11-19', uptimePercent: 75.5, uptimeHours: 18.1),
      DailyStability(day: 'Tue', date: '2026-11-20', uptimePercent: 100.0, uptimeHours: 24.0),
      DailyStability(day: 'Wed', date: '2026-11-21', uptimePercent: 100.0, uptimeHours: 24.0),
      DailyStability(day: 'Thu', date: '2026-11-22', uptimePercent: 100.0, uptimeHours: 24.0),
      DailyStability(day: 'Fri', date: '2026-11-23', uptimePercent: 100.0, uptimeHours: 24.0),
      DailyStability(day: 'Sat', date: '2026-11-24', uptimePercent: 97.3, uptimeHours: 23.4),
      DailyStability(day: 'Sun', date: '2026-11-25', uptimePercent: 98.5, uptimeHours: 23.6),
    ];

    return DashboardSnapshot(
      nodeStatus: node,
      activeIncident: null,
      incidents: incidents,
      sparklinePoints: sparkline,
      dailyStability: daily,
    );
  }
}
