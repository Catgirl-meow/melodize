import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/utils/platform_dirs.dart';

void main() {
  test('restrictPermissions makes a file and a folder owner-only', () {
    final dir = Directory.systemTemp.createTempSync('melodize-perm');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/melodize.db')..writeAsStringSync('x');
    restrictPermissions(dir.path, 0x1c0);
    restrictPermissions(file.path, 0x180);
    expect(dir.statSync().mode & 0x1ff, 0x1c0); // 0700
    expect(file.statSync().mode & 0x1ff, 0x180); // 0600
    expect(() => restrictPermissions('${dir.path}/missing', 0x180),
        throwsA(isA<FileSystemException>()));
  }, testOn: 'linux');

  test('the private file list covers the login, prefs and log', () {
    expect(privateStorageFiles,
        containsAll(['melodize.db', 'melodize_prefs.json', 'melodize.log']));
  });
}
