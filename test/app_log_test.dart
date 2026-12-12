import 'dart:io';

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
}
