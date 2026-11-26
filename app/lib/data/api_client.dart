import 'dart:convert';
import 'package:http/http.dart' as http;

import 'models.dart';

class SentinelApiClient {
  final http.Client _client;

  SentinelApiClient({http.Client? client}) : _client = client ?? http.Client();

  Future<({DashboardSnapshot snapshot, int latencyMs})> fetchDashboard({
    required String baseUrl,
    required String token,
    required String nodeId,
  }) async {
    final normalized = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final tzOffsetMin = DateTime.now().timeZoneOffset.inMinutes;
    final uri = Uri.parse(
      '$normalized/api/dashboard?node_id=${Uri.encodeComponent(nodeId)}&tz_offset_min=$tzOffsetMin',
    );
    final sw = Stopwatch()..start();

    final resp = await _client.get(
      uri,
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
      },
    ).timeout(const Duration(seconds: 5));

    sw.stop();
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode}: failed to fetch dashboard');
    }

    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    return (
      snapshot: DashboardSnapshot.fromApiJson(decoded, fallbackNodeId: nodeId),
      latencyMs: sw.elapsedMilliseconds,
    );
  }

  Future<List<IncidentRecord>> fetchIncidents({
    required String baseUrl,
    required String token,
    required String nodeId,
    int page = 1,
  }) async {
    final normalized = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse(
      '$normalized/api/incidents?node_id=${Uri.encodeComponent(nodeId)}&page=$page',
    );
    final resp = await _client.get(
      uri,
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
      },
    ).timeout(const Duration(seconds: 5));

    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode}: failed to fetch incidents');
    }

    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final raw = (decoded['incidents'] as List?) ?? const [];
    return raw.whereType<Map<String, dynamic>>().map(IncidentRecord.fromMap).toList();
  }

  Future<void> registerDeviceToken({
    required String baseUrl,
    required String token,
    required String fcmToken,
  }) async {
    final normalized = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$normalized/api/devices/register');
    final resp = await _client
        .post(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'token': fcmToken}),
        )
        .timeout(const Duration(seconds: 5));

    if (resp.statusCode >= 300) {
      throw Exception('HTTP ${resp.statusCode}: failed to register device token');
    }
  }

  Future<String> enqueueTerminalCommand({
    required String baseUrl,
    required String token,
    required String nodeId,
    required String command,
  }) async {
    final normalized = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$normalized/api/terminal/exec');
    final resp = await _client
        .post(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'node_id': nodeId, 'command': command}),
        )
        .timeout(const Duration(seconds: 5));

    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode}: failed to queue command');
    }
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    return decoded['id'] as String;
  }

  Future<Map<String, dynamic>> fetchTerminalCommand({
    required String baseUrl,
    required String token,
    required String commandId,
  }) async {
    final normalized = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$normalized/api/terminal/command?id=${Uri.encodeComponent(commandId)}');
    final resp = await _client.get(
      uri,
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
      },
    ).timeout(const Duration(seconds: 5));

    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode}: failed to read command result');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }
}
