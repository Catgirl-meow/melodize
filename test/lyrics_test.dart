// Lyrics: LRC parsing (repeated choruses, timestamp forms) and cached
// untimed lyrics not hiding synced ones published later.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/api/lrclib_client.dart';
import 'package:melodize/core/db/database.dart';
import 'package:melodize/core/models/lyrics_result.dart';
import 'package:melodize/core/providers.dart';

class _Lrclib implements HttpClientAdapter {
  Map<String, dynamic>? body;
  var calls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? _,
      Future<void>? __) async {
    calls++;
    final b = body;
    if (b == null) return ResponseBody.fromString('{}', 404);
    return ResponseBody.fromString(jsonEncode(b), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType]
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('LRC parsing', () {
    test('a line with several timestamps is a line at each time', () {
      final r = LyricsResult(synced: '''
[00:05.00]Verse
[00:12.00][01:30.50]Chorus
[ar:Some Artist]
[00:20]No fraction
[00:25.5]One digit
''');
      expect(
        [for (final l in r.syncedLines) (l.timestamp.inMilliseconds, l.text)],
        [
          (5000, 'Verse'),
          (12000, 'Chorus'),
          (20000, 'No fraction'),
          (25500, 'One digit'),
          (90500, 'Chorus'),
        ],
      );
      expect(r.syncedLines.any((l) => l.text.contains('[')), isFalse,
          reason: 'no raw timestamps in the text');
    });
  });

  group('cached plain lyrics', () {
    late AppDatabase db;
    late _Lrclib lrclib;
    late HttpClientAdapter realAdapter;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      lrclib = _Lrclib();
      realAdapter = LrcLibClient().dio.httpClientAdapter;
      LrcLibClient().dio.httpClientAdapter = lrclib;
    });
    tearDown(() async {
      LrcLibClient().dio.httpClientAdapter = realAdapter;
      await db.close();
    });

    Future<LyricsResult?> open(String songId) async {
      final c = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(db),
        isOnlineProvider.overrideWith((_) => Stream.value(true)),
      ]);
      addTearDown(c.dispose);
      c.listen(isOnlineProvider, (_, __) {});
      await c.read(isOnlineProvider.future);
      final q = (
        songId: songId,
        artist: 'A',
        title: 'T',
        album: 'Al',
        duration: 200,
      );
      c.listen(lyricsProvider(q), (_, __) {});
      return c.read(lyricsProvider(q).future);
    }

    test('give way to synced lyrics LRCLIB has since', () async {
      await db.cacheLyrics('s1', 'Plain words', null);
      lrclib.body = {
        'plainLyrics': 'Plain words',
        'syncedLyrics': '[00:01.00]Plain words',
      };
      final r = await open('s1');
      expect(r!.hasSynced, isTrue);
      expect((await db.getCachedLyrics('s1'))!.syncedLyrics, isNotNull,
          reason: 'the synced lyrics are cached now');
    });

    test('are kept when LRCLIB still has nothing, and asked once a run',
        () async {
      await db.cacheLyrics('s2', 'Only plain', null);
      final first = await open('s2');
      expect(first!.plain, 'Only plain');
      expect(first.hasSynced, isFalse);
      expect(lrclib.calls, 1);
      await open('s2');
      expect(lrclib.calls, 1, reason: 'one re-check per song per run');
    });
  });
}
