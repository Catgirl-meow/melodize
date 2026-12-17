import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/errors/app_log.dart';

void main() {
  tearDown(AppLog.resetForTest);

  test('redacts Deezer ARLs, Subsonic auth and bearer tokens', () {
    final arl = 'ab12' * 48; // 192 hex chars
    expect(AppLog.redact('Cookie: arl=$arl; other=1'),
        'Cookie: arl=<redacted>; other=1');
    expect(AppLog.redact('pasted $arl here'), 'pasted <redacted-arl> here');
    expect(
        AppLog.redact('GET /rest/ping?u=me&t=deadbeef&s=salt1&v=1.16.1'),
        'GET /rest/ping?u=me&t=<redacted>&s=<redacted>&v=1.16.1');
    expect(AppLog.redact('Authorization: Bearer abc.def'),
        'Authorization: Bearer <redacted>');
  });

  test('redacts companion keys and credential fields', () {
    const key = 'c0ffee1234567890';
    expect(AppLog.redact('headers: {X-API-Key: $key, Accept: */*}'),
        'headers: {X-API-Key: <redacted>, Accept: */*}');
    expect(AppLog.redact('x-api-key=$key'), 'x-api-key=<redacted>');
    expect(AppLog.redact('{"api_key": "$key", "port": 8765}'),
        '{"api_key": "<redacted>", "port": 8765}');
    expect(AppLog.redact("{'deezer_arl': '$key'}"),
        "{'deezer_arl': '<redacted>'}");
    expect(AppLog.redact('password=$key&user=me'),
        'password=<redacted>&user=me');
    expect(AppLog.redact('a token was refused'), 'a token was refused');
  });

  test('the console gets the redacted text too', () {
    final printed = <String?>[];
    final before = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) => printed.add(m);
    addTearDown(() => debugPrint = before);
    AppLog.install();
    debugPrint('GET /rest/ping?u=me&t=deadbeef X-API-Key: c0ffee12');
    expect(printed.single,
        'GET /rest/ping?u=me&t=<redacted> X-API-Key: <redacted>');
    expect(AppLog.entries.last.message, printed.single);
  });

  test('keeps at most maxEntries, oldest dropped first', () {
    for (var i = 0; i < AppLog.maxEntries + 5; i++) {
      AppLog.add('line $i');
    }
    expect(AppLog.entries, hasLength(AppLog.maxEntries));
    expect(AppLog.entries.first.message, 'line 5');
    expect(AppLog.entries.last.message, 'line ${AppLog.maxEntries + 4}');
  });

  test('writes earlier and later entries to melodize.log', () async {
    final dir = await Directory.systemTemp.createTemp('applog');
    addTearDown(() => dir.delete(recursive: true));
    AppLog.add('before file');
    await AppLog.attachFile(dir);
    AppLog.add('after file');
    final path = AppLog.filePath!;
    await AppLog.resetForTest(); // flushes and closes
    final text = await File(path).readAsString();
    expect(text, contains('Melodize started'));
    expect(text, contains('before file'));
    expect(text, contains('after file'));
  });

  test('rotates an oversized log file at attach', () async {
    final dir = await Directory.systemTemp.createTemp('applog');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/${AppLog.fileName}');
    await file.writeAsString('x' * (AppLog.maxFileBytes + 1));
    await AppLog.attachFile(dir);
    await AppLog.resetForTest();
    expect(await File('${file.path}.1').length(), AppLog.maxFileBytes + 1);
    expect(await file.length(), lessThan(1000));
  });

  test('keeps earlier runs readable after a restart', () async {
    final dir = await Directory.systemTemp.createTemp('applog');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/${AppLog.fileName}')
        .writeAsString('2026-12-16 10:00:00.000  [Delete] failed: HTTP 403\n');
    await AppLog.attachFile(dir);
    expect(AppLog.previousRuns, contains('[Delete] failed: HTTP 403'));
    expect(AppLog.entries, isEmpty);
  });
}
