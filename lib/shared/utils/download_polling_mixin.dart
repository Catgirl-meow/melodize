import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/downloads/download_files.dart';
import '../../core/downloads/server_imports.dart';
import '../../core/providers.dart';
import 'snack.dart';

/// Starts adding Deezer tracks to the server library from a widget: checks
/// the preconditions and shows them, then hands the job to
/// [serverImportsProvider], which follows it to the end even after this
/// widget is gone. Mix into any [ConsumerState] that starts such imports.
mixin DownloadPollingMixin<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  /// Bottom margin for snackbars; null uses showStyledSnack's default
  /// (above the mini player inside the shell, above the system bar
  /// elsewhere).
  double? get snackBottomOffset => null;

  /// Asks the companion to download Deezer track [deezerId] into the
  /// Navidrome library (FLAC, needs the Deezer ARL). Every precondition that
  /// fails is shown as a snackbar; the job's progress and result come from
  /// [serverImportsProvider].
  Future<void> addDeezerTrackToServer(int deezerId) async {
    void snack(String msg, {bool isError = false}) {
      if (!mounted) return;
      showStyledSnack(context, msg,
          isError: isError, bottomOffset: snackBottomOffset);
    }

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
      await ref.read(serverImportsProvider.notifier).start(deezerId);
    } catch (e) {
      snack('Download could not start: ${companionStartError(e)}',
          isError: true);
    }
  }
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
    if (detail != null) return friendlyCompanionJobError(detail);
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
