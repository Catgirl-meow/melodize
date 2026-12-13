import 'package:dio/dio.dart';
import 'companion_http.dart';

// Client for the melodize-companion sidecar service.
class CompanionClient {
  final String baseUrl;
  final String apiKey;
  late final Dio _dio;

  CompanionClient({required this.baseUrl, required this.apiKey}) {
    final url = baseUrl.replaceAll(RegExp(r'/+$'), '');
    _dio = Dio(BaseOptions(
      baseUrl: url,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
      headers: {'X-API-Key': apiKey},
      // A redirect would carry the X-API-Key header to wherever it points.
      followRedirects: false,
    ));
    // Accept self-signed certs, but only on a private network.
    allowSelfSignedOnPrivateHosts(_dio);
  }

  /// True when the companion is reachable **and** accepts the API key.
  ///
  /// `/health` is public, so it alone would report a wrong key as healthy
  /// and enable delete-from-server. The key is checked by asking for the
  /// status of a job that cannot exist: every companion version answers 404
  /// past its key check and 403 before it. Only the status code is used: a
  /// reverse proxy or WAF (BunkerWeb, for one) may replace error bodies with
  /// its own page but keeps the status. Redirects are not followed, so a
  /// misconfigured URL doesn't look healthy and the key isn't sent on to
  /// another host.
  Future<bool> checkHealth() async {
    final options = Options(
      followRedirects: false,
      validateStatus: (s) => s != null,
    );
    try {
      final health = await _dio.get('/health', options: options);
      final data = health.data;
      if (health.statusCode != 200 ||
          !(data is Map && data['status'] == 'ok')) {
        return false;
      }
      final probe = await _dio.get('/api/songs/download/melodize-key-check',
          options: options);
      return probe.statusCode == 404;
    } catch (_) {
      return false;
    }
  }

  Future<void> deleteSong(String songId) async {
    await _dio.delete('/api/songs/${Uri.encodeComponent(songId)}');
  }

  // Start a server-side download job. Returns the job ID for polling.
  Future<String> startDownload(String url, {String? deezerArl}) async {
    final body = <String, dynamic>{'url': url};
    if (deezerArl != null && deezerArl.isNotEmpty) {
      body['deezer_arl'] = deezerArl;
    }
    final resp = await _dio.post('/api/songs/download', data: body);
    return (resp.data as Map<String, dynamic>)['job_id'] as String;
  }

  Future<Map<String, dynamic>> getDownloadStatus(String jobId) async {
    final resp =
        await _dio.get('/api/songs/download/${Uri.encodeComponent(jobId)}');
    return resp.data as Map<String, dynamic>;
  }
}
