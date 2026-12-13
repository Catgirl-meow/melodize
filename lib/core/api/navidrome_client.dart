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
  /// and enable delete-from-server. Companion 1.4.0 and later answer
  /// `GET /api/key-check` with 200 `{"status": "ok"}` only for the right key.
  /// A success body is needed: a reverse proxy with no route for `/api/`
  /// answers 404 with its own page, and taking any 404 as success (the old
  /// probe) showed such a setup as connected while every feature failed.
  ///
  /// Older companions have no key-check route. They are checked as before,
  /// by asking for the status of a job that cannot exist: 404 past the key
  /// check, 403 before it. Only the status is used there, since a WAF
  /// (BunkerWeb, for one) replaces error bodies with its own page.
  ///
  /// Redirects are not followed, so a misconfigured URL doesn't look healthy
  /// and the key isn't sent on to another host.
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
      if (hasKeyCheckRoute(data['version'])) {
        final check = await _dio.get('/api/key-check', options: options);
        final body = check.data;
        return check.statusCode == 200 && body is Map && body['status'] == 'ok';
      }
      final probe = await _dio.get('/api/songs/download/melodize-key-check',
          options: options);
      return probe.statusCode == 404;
    } catch (_) {
      return false;
    }
  }

  /// Whether a companion reporting [version] on `/health` has
  /// `/api/key-check` (added in 1.4.0).
  static bool hasKeyCheckRoute(Object? version) {
    if (version is! String) return false;
    final parts = version.split('.').map(int.tryParse).toList();
    if (parts.length < 2 || parts.any((p) => p == null)) return false;
    final major = parts[0]!, minor = parts[1]!;
    return major > 1 || (major == 1 && minor >= 4);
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
