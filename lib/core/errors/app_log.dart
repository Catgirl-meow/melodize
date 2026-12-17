import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// One line of the app log.
class LogEntry {
  final DateTime at;
  final String message;
  const LogEntry(this.at, this.message);

  /// `2026-12-13 01:29:28.001  message`, the format of `melodize.log`.
  String format() {
    String two(int n) => n.toString().padLeft(2, '0');
    final ms = at.millisecond.toString().padLeft(3, '0');
    return '${at.year}-${two(at.month)}-${two(at.day)} '
        '${two(at.hour)}:${two(at.minute)}:${two(at.second)}.$ms  $message';
  }
}

/// The app's own log: everything passed to [debugPrint], Flutter framework
/// errors, uncaught async errors and [AppErrors] reports.
///
/// Kept in memory for Settings → Debug → Logs and appended to
/// `melodize.log` in the app storage directory, so a failure can still be
/// read after the app was closed. The file is rotated to `melodize.log.1`
/// when it passes [maxFileBytes] at startup.
///
/// Secrets never reach it, nor the console it also prints to: Deezer ARLs
/// and `arl=` cookies, Subsonic `t=`/`s=`/`p=` query parameters, bearer
/// tokens and `X-API-Key`/`api_key`/`password`-style fields are redacted.
class AppLog {
  AppLog._();

  static const maxEntries = 2000;
  static const maxFileBytes = 1024 * 1024;
  static const fileName = 'melodize.log';

  static final _entries = <LogEntry>[];
  static final _changes = StreamController<void>.broadcast();
  static IOSink? _sink;
  static String? _path;
  static bool _installed = false;

  /// Every entry still in memory, oldest first.
  static List<LogEntry> get entries => List.unmodifiable(_entries);

  /// Fires after each new entry and after [clear].
  static Stream<void> get changes => _changes.stream;

  /// The end of `melodize.log` as it was when this run started (earlier
  /// runs of the app), at most [maxPreviousBytes]. Empty before
  /// [attachFile] and on a first run.
  static String get previousRuns => _previousRuns;
  static String _previousRuns = '';
  static const maxPreviousBytes = 128 * 1024;

  /// Absolute path of the log file, once [attachFile] has run.
  static String? get filePath => _path;

  /// Route [debugPrint] and uncaught errors into the log. Call once, first
  /// thing in `main`. The original handlers still run.
  static void install() {
    if (_installed) return;
    _installed = true;

    final originalPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      final safe = message == null ? null : redact(message);
      if (safe != null) _add(safe);
      originalPrint(safe, wrapWidth: wrapWidth);
    };

    final originalFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      add('[Flutter] ${details.exceptionAsString()}\n'
          '${details.stack ?? ''}'.trimRight());
      originalFlutterError?.call(details);
    };

    final originalPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      add('[Uncaught] $error\n$stack'.trimRight());
      return originalPlatformError?.call(error, stack) ?? false;
    };
  }

  /// Start writing to `<dir>/melodize.log`. Entries logged before this call
  /// are written first.
  static Future<void> attachFile(Directory dir) async {
    if (_sink != null) return;
    final file = File(p.join(dir.path, fileName));
    if (await file.exists()) {
      _previousRuns = await _readTail(file, maxPreviousBytes);
      if (await file.length() > maxFileBytes) {
        await file.rename('${file.path}.1');
      }
    }
    final sink = file.openWrite(mode: FileMode.append);
    _path = file.path;
    sink.writeln('---- Melodize started ${DateTime.now().toIso8601String()} '
        '(${Platform.operatingSystem}) ----');
    for (final e in _entries) {
      sink.writeln(e.format());
    }
    _sink = sink;
  }

  static Future<String> _readTail(File file, int maxBytes) async {
    try {
      final raf = await file.open();
      try {
        final length = await raf.length();
        final start = length > maxBytes ? length - maxBytes : 0;
        await raf.setPosition(start);
        var text = utf8.decode(await raf.read(length - start),
            allowMalformed: true);
        // Drop the partial first line of a cut-off tail.
        if (start > 0) {
          final nl = text.indexOf('\n');
          text = nl < 0 ? '' : text.substring(nl + 1);
        }
        return text.trimRight();
      } finally {
        await raf.close();
      }
    } catch (e) {
      final msg = '[Log] could not read earlier runs from ${file.path}: $e';
      _add(redact(msg));
      return '';
    }
  }

  /// Add one entry. Secrets in [message] are redacted.
  static void add(String message) => _add(redact(message));

  static void _add(String redacted) {
    final entry = LogEntry(DateTime.now(), redacted);
    _entries.add(entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    _sink?.writeln(entry.format());
    _changes.add(null);
  }

  /// Empty the in-memory log. The file keeps its history.
  static void clear() {
    _entries.clear();
    _changes.add(null);
  }

  /// The whole in-memory log as text, e.g. for the clipboard.
  static String dump() => _entries.map((e) => e.format()).join('\n');

  static final _arlCookie = RegExp(r'arl=[^;\s&"]+', caseSensitive: false);
  // A Deezer ARL is 192 hex characters.
  static final _bareArl = RegExp(r'\b[0-9a-f]{192}\b', caseSensitive: false);
  static final _subsonicAuth = RegExp(r'([?&](?:t|s|p)=)[^&\s"]+');
  static final _bearer = RegExp(r'(Bearer\s+)\S+', caseSensitive: false);
  // `X-API-Key: k`, `{X-API-Key: k}`, `"api_key": "k"`, `password=k`, ...
  static final _secretField = RegExp(
      r'''((?:x-api-key|api[_-]?key|deezer_arl|password|passwd|secret|token)'''
      r'''["']?\s*[:=]\s*["']?)[^\s,;&"'}\]]+''',
      caseSensitive: false);

  @visibleForTesting
  static String redact(String text) => text
      .replaceAll(_arlCookie, 'arl=<redacted>')
      .replaceAll(_bareArl, '<redacted-arl>')
      .replaceAllMapped(_subsonicAuth, (m) => '${m[1]}<redacted>')
      .replaceAllMapped(_bearer, (m) => '${m[1]}<redacted>')
      .replaceAllMapped(_secretField, (m) => '${m[1]}<redacted>');

  @visibleForTesting
  static Future<void> resetForTest() async {
    _entries.clear();
    await _sink?.flush();
    await _sink?.close();
    _sink = null;
    _path = null;
    _previousRuns = '';
  }
}
