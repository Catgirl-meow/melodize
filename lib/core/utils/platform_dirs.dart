import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'platform_info.dart';

/// Returns the directory where Melodize stores its database, preferences, and
/// downloads.
///
/// On Android we keep using [getApplicationDocumentsDirectory] so that
/// existing users' data at its original location is preserved.
///
/// On Linux we use [getApplicationSupportDirectory]
/// (`~/.local/share/melodize`) because it is always present and doesn't rely on XDG_DOCUMENTS_DIR, which is frequently unset on
/// minimal desktop setups and causes MissingPlatformDirectoryException.
///
/// On Linux the directory is made private to the user (0700) and the files
/// holding credentials (the database with the server login, the preferences
/// with the companion key and Deezer ARL, the log) are made 0600: the
/// default umask leaves them readable by every local account. Android app
/// storage is private already.
Future<Directory> getAppStorageDirectory() async {
  if (isMobilePlatform) {
    return getApplicationDocumentsDirectory();
  }
  final dir = await getApplicationSupportDirectory();
  _restricted ??= _restrictToOwner(dir);
  await _restricted;
  return dir;
}

Future<void>? _restricted;

/// Files in the storage directory that hold credentials or personal data.
@visibleForTesting
const privateStorageFiles = [
  'melodize.db',
  'melodize.db-wal',
  'melodize.db-shm',
  'melodize_prefs.json',
  'melodize.log',
  'melodize.log.1',
];

Future<void> _restrictToOwner(Directory dir) async {
  try {
    if (!await dir.exists()) await dir.create(recursive: true);
    restrictPermissions(dir.path, 0x1c0); // 0700
    for (final name in privateStorageFiles) {
      final path = p.join(dir.path, name);
      if (File(path).existsSync()) restrictPermissions(path, 0x180); // 0600
    }
  } catch (e) {
    // The app works either way; say so instead of failing startup.
    debugPrint('[Storage] could not restrict permissions on ${dir.path}: $e');
  }
}

typedef _ChmodC = Int32 Function(Pointer<Utf8>, Uint32);
typedef _ChmodDart = int Function(Pointer<Utf8>, int);
_ChmodDart? _chmod;

/// chmod(2) on Linux. Throws [FileSystemException] when it fails.
@visibleForTesting
void restrictPermissions(String path, int mode) {
  final chmod = _chmod ??=
      DynamicLibrary.process().lookupFunction<_ChmodC, _ChmodDart>('chmod');
  final cPath = path.toNativeUtf8();
  try {
    if (chmod(cPath, mode) != 0) {
      throw FileSystemException('chmod ${mode.toRadixString(8)} failed', path);
    }
  } finally {
    malloc.free(cPath);
  }
}
