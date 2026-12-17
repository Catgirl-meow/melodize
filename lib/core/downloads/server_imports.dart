import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../api/navidrome_client.dart';
import '../api/subsonic_client.dart';

/// Where a companion "add this Deezer track to the server" job stands.
enum ServerImportPhase { running, failed }

class ServerImport {
  final ServerImportPhase phase;

  /// Why it failed, ready to show ([friendlyCompanionJobError]).
  final String? error;
  const ServerImport.running()
      : phase = ServerImportPhase.running,
        error = null;
  const ServerImport.failed(String this.error) : phase = ServerImportPhase.failed;

  bool get isRunning => phase == ServerImportPhase.running;
}

/// Follows one companion import job to its end, independent of any screen:
/// the user may leave the page that started it, and the song must still be
/// indexed and its like applied.
///
/// Polls after 3 s, then every 10 s, for up to [maxPolls] polls (~6 min).
/// On success asks Navidrome to scan, waits the scan out and calls
/// [onIndexed]. Returns null on success, or the reason it failed.
Future<String?> followServerImport({
  required CompanionClient companion,
  required String jobId,
  required SubsonicClient? subsonic,
  required Future<void> Function() onIndexed,
  void Function(String message)? onConnectionLost,
  Duration firstPoll = const Duration(seconds: 3),
  Duration pollEvery = const Duration(seconds: 10),
  Duration scanPoll = const Duration(seconds: 2),
  int maxPolls = 36,
  bool Function()? cancelled,
}) async {
  var errorsInRow = 0;
  var warned = false;
  for (var poll = 0; poll < maxPolls; poll++) {
    await Future<void>.delayed(poll == 0 ? firstPoll : pollEvery);
    if (cancelled?.call() ?? false) return null;
    final Map<String, dynamic> status;
    try {
      status = await companion.getDownloadStatus(jobId);
      errorsInRow = 0;
    } catch (e) {
      // Keep polling through short outages; say so after ~30 s of them.
      debugPrint('[Imports] polling companion job $jobId failed: $e');
      if (++errorsInRow >= 3 && !warned) {
        warned = true;
        onConnectionLost?.call('Lost connection to companion — still trying…');
      }
      continue;
    }
    final s = status['status']?.toString().toLowerCase();
    if (s == 'done' || s == 'complete' || s == 'completed') {
      if (subsonic != null) {
        await subsonic.startScan();
        // getScanStatus can lag startScan by a moment; then wait the scan
        // out (capped at ~1 minute).
        await Future<void>.delayed(scanPoll);
        for (var i = 0; i < 30 && await subsonic.isScanning(); i++) {
          await Future<void>.delayed(scanPoll);
        }
      }
      await onIndexed();
      return null;
    }
    if (s == 'error') {
      final err = (status['error'] as String?) ?? 'unknown error';
      debugPrint('[Imports] companion job $jobId failed: $err');
      return friendlyCompanionJobError(err);
    }
  }
  return 'Download timed out — companion may be slow or stalled. Try again.';
}

/// Map raw companion error strings to user-friendly messages.
String friendlyCompanionJobError(String err) {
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

