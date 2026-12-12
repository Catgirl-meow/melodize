import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/downloads/download_files.dart';
import '../../core/api/navidrome_client.dart';
import '../../core/providers.dart';
import 'snack.dart';

/// Polls a companion download job and shows snackbars for completion/failure.
/// Mix into any [ConsumerState] that initiates Deezer→server downloads.
mixin DownloadPollingMixin<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  Timer? _pollTimer;
  // Warn after sustained connection loss instead of failing silently.
  int _consecutiveErrors = 0;
  bool _connectionLostSnackShown = false;

  /// Bottom margin for snackbars; null uses showStyledSnack's default
  /// (above the mini player inside the shell, above the system bar
  /// elsewhere).
  double? get snackBottomOffset => null;

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  /// Asks the companion to download Deezer track [deezerId] into the
  /// Navidrome library (FLAC, needs the Deezer ARL), then polls the job and
  /// refreshes the library when it lands. Every precondition that fails is
  /// shown as a snackbar.
  Future<void> addDeezerTrackToServer(int deezerId) async {
    void snack(String msg, {bool isError = false}) => showStyledSnack(
        context, msg,
        isError: isError, bottomOffset: snackBottomOffset);

    final companion = ref.read(companionClientProvider);
    if (companion == null) {
      snack('Companion not configured — set it up in Settings',
          isError: true);
      return;
    }
    final prefs = ref.read(preferencesNotifierProvider);
    if (!prefs.hasDeezerArl) {
      snack('Add Deezer ARL in Settings — required for server downloads',
          isError: true);
      return;
    }
    final arlStatus = ref.read(deezerArlStatusProvider).valueOrNull;
    if (arlStatus == DeezerArlStatus.invalid) {
      snack('Deezer session expired — update ARL in Settings', isError: true);
      return;
    }
    if (arlStatus == DeezerArlStatus.unreachable) {
      snack("Can't verify Deezer session — download will attempt anyway");
    }
    snack('Sending to server (FLAC)…');
    try {
      final jobId = await companion.startDownload(
          'https://www.deezer.com/track/$deezerId',
          deezerArl: prefs.deezerArl);
      if (!mounted) return;
      startDownloadPolling(companion, jobId);
    } catch (e) {
      if (!mounted) return;
      snack('Download could not start: ${companionStartError(e)}',
          isError: true);
    }
  }

  void startDownloadPolling(CompanionClient companion, String jobId) {
    var attempts = 0;
    _pollTimer?.cancel();
    _consecutiveErrors = 0;
    _connectionLostSnackShown = false;
    // Fast first tick for small files, then every 10 s.
    _pollTimer = Timer(
        const Duration(seconds: 3), () => _poll(companion, jobId, ++attempts));
  }

  void _poll(CompanionClient companion, String jobId, int attempts) async {
    if (!mounted) return;
    if (attempts >= 36) {
      // 5 min budget exhausted.
      if (mounted) {
        showStyledSnack(context,
            'Download timed out — companion may be slow or stalled. Try again.',
            isError: true, bottomOffset: snackBottomOffset);
      }
      return;
    }
    try {
      final status = await companion.getDownloadStatus(jobId);
      _consecutiveErrors = 0;
      final s = status['status']?.toString().toLowerCase();
      if (s == 'done' || s == 'complete' || s == 'completed') {
        await _refreshLibraryAfterDownload();
        if (mounted) {
          showStyledSnack(context, 'Added to Navidrome — refreshing library…',
              bottomOffset: snackBottomOffset);
        }
        return;
      }
      if (s == 'error') {
        final err = (status['error'] as String?) ?? 'unknown error';
        debugPrint('[Downloads] companion job $jobId failed: $err');
        if (mounted) {
          // Friendly error messages for common failure modes.
          final msg = _friendlyDownloadError(err);
          showStyledSnack(context, msg,
              isError: true, bottomOffset: snackBottomOffset);
        }
        return;
      }
    } catch (e) {
      // Keep polling on transient errors. Warn after 3 failures (~30 s).
      debugPrint('[Downloads] polling companion job $jobId failed: $e');
      _consecutiveErrors++;
      if (_consecutiveErrors >= 3 && !_connectionLostSnackShown && mounted) {
        _connectionLostSnackShown = true;
        showStyledSnack(context, 'Lost connection to companion — still trying…',
            isError: true, bottomOffset: snackBottomOffset);
      }
    }
    if (!mounted) return;
    _pollTimer = Timer(
      const Duration(seconds: 10),
      () => _poll(companion, jobId, attempts + 1),
    );
  }

  /// Ask Navidrome to scan, wait until it finishes indexing, then refresh
  /// every library-shaped provider once. The scan endpoint acknowledges the
  /// request before indexing is done, so refreshing straight away races it;
  /// refreshing on fixed timers refetched the whole library several times.
  Future<void> _refreshLibraryAfterDownload() async {
    final client = ref.read(subsonicClientProvider);
    if (client != null) {
      await client.startScan();
      // getScanStatus can lag startScan by a moment, so give it a beat, then
      // wait the scan out (capped at ~1 minute).
      await Future<void>.delayed(const Duration(seconds: 2));
      for (var i = 0; i < 30 && mounted && await client.isScanning(); i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    if (!mounted) return;
    ref.invalidate(allSongsProvider);
    ref.invalidate(allAlbumsProvider);
    ref.invalidate(allArtistsProvider);
    ref.invalidate(newestAlbumsProvider);
    ref.invalidate(albumSongsProvider);
    ref.invalidate(artistAlbumsProvider);
    ref.invalidate(artistAllSongsProvider);
    ref.invalidate(playlistsProvider);
    ref.invalidate(playlistSongsProvider);
  }
}

/// Map raw companion error strings to user-friendly messages.
String _friendlyDownloadError(String err) {
  final lower = err.toLowerCase();
  if (lower.contains('unreachable from server') ||
      lower.contains('server network or proxy')) {
    // Newer companions put the cause in parentheses, e.g.
    // "(Deezer answered HTTP 403 via deezer_proxy — this IP is likely
    // blocked)". Keep it: it is the part that says what to fix.
    final cause = RegExp(r'unreachable from server \((.+)\)').firstMatch(err);
    final why = cause == null ? '' : ': ${cause.group(1)}';
    return 'Deezer unreachable from server$why — check server network or VPN';
  }
  if (lower.contains('session expired') || lower.contains('update your arl')) {
    return 'Deezer session expired — update ARL in Settings';
  }
  if (lower.contains('could not authenticate despite valid')) {
    return 'Deezer download error — deemix failed despite valid ARL';
  }
  if (lower.contains('arl not configured')) {
    return 'Deezer ARL required — add it in Settings';
  }
  if (lower.contains('not installed')) {
    return 'Download tool not installed on companion server';
  }
  if (lower.contains('timed out')) {
    return 'Download timed out — try again or check the server';
  }
  if (lower.contains('drm')) {
    return 'Track is DRM-protected and cannot be downloaded';
  }
  if (lower.contains('cannot download at the desired quality') ||
      lower.contains('subscription may have ended')) {
    return 'Deezer subscription issue — cannot download at this quality. Check your Deezer plan.';
  }
  if (lower.contains('not available in your region') ||
      lower.contains('has been removed')) {
    return 'Track is not available in your region or has been removed from Deezer';
  }
  if (lower.contains('no file was created')) {
    return 'Download failed — no file was produced. The track may be unavailable.';
  }
  return 'Download failed: $err';
}

/// The real reason a companion download job could not be started, for the
/// "Download could not start" snackbar. Uses the companion's own error text
/// when it sent one, so the user sees what actually broke.
String companionStartError(Object error) {
  if (error is DioException && error.type == DioExceptionType.badResponse) {
    final code = error.response?.statusCode;
    final data = error.response?.data;
    String? detail;
    if (data is Map) {
      final d = data['error'] ?? data['detail'] ?? data['message'];
      if (d != null) detail = d.toString();
    } else if (data is String && data.trim().isNotEmpty) {
      detail = data.trim();
    }
    if (code == 401 || code == 403) {
      return 'companion rejected the API key ($code) — check Settings';
    }
    if (detail != null) return _friendlyDownloadError(detail);
    return 'companion returned HTTP $code';
  }
  if (error is DioException &&
      (error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.connectionTimeout)) {
    final host = error.requestOptions.uri.host;
    return 'can’t reach the companion${host.isEmpty ? '' : ' at $host'}';
  }
  return friendlyDownloadError(error);
}
