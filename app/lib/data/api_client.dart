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
    final uri = Uri.parse('$normalized/api/dashboard?node_id=${Uri.encodeComponent(nodeId)}');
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
      snapshot: DashboardSnapshot.fromApiJson(decoded),
      latencyMs: sw.elapsedMilliseconds,
    );
  }
}
