// Delete from server: the row that starts a delete disappears at once, so
// the delete must not depend on that row's WidgetRef or BuildContext; a
// refused delete must bring the song back and say why; failures after the
// file is gone must still be reported.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/api/navidrome_client.dart';
import 'package:melodize/core/api/subsonic_client.dart';
import 'package:melodize/core/db/database.dart';
import 'package:melodize/core/errors/app_errors.dart';
import 'package:melodize/core/models/song.dart';
import 'package:melodize/core/providers.dart';
import 'package:melodize/shared/utils/song_actions.dart';

class _FakeCompanion extends CompanionClient {
  final Future<void> Function(String id) onDelete;
  final deleted = <String>[];
  _FakeCompanion(this.onDelete) : super(baseUrl: 'http://c.test', apiKey: 'k');

  @override
  Future<void> deleteSong(String songId) async {
    await onDelete(songId);
    deleted.add(songId);
  }
}


/// Subsonic transport that answers search3 (the library refresh) only when
/// [release] completes, with songs s1 and s2.
class _SlowLibrary implements HttpClientAdapter {
  final Completer<void> release;
  _SlowLibrary(this.release);

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? _,
      Future<void>? __) async {
    if (o.path.endsWith('search3')) await release.future;
    return ResponseBody.fromString(
        jsonEncode({
          'subsonic-response': {
            'status': 'ok',
            'searchResult3': {
              'song': [
                for (final (id, t) in [('s1', 'Doomed'), ('s2', 'Keeper')])
                  {'id': id, 'title': t, 'artist': 'Artist',
                   'album': 'Delete Me', 'albumId': 'al-del'},
              ],
            },
          }
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType]
        });
  }

  @override
  void close({bool force = false}) {}
}

DioException _refused(int status, Object body) {
  final ro = RequestOptions(path: '/api/songs/x', method: 'DELETE');
  return DioException.badResponse(
    statusCode: status,
    requestOptions: ro,
    response: Response(requestOptions: ro, statusCode: status, data: body),
  );
}

CachedSongsCompanion _row(String id, String title) => CachedSongsCompanion(
      id: Value(id),
      title: Value(title),
      artist: const Value('Artist'),
      album: const Value('Delete Me'),
      albumId: const Value('al-del'),
      artistId: const Value('ar-1'),
      track: const Value(1),
    );

const _song = Song(
  id: 's1',
  title: 'Doomed',
  artist: 'Artist',
  album: 'Delete Me',
  albumId: 'al-del',
);

void main() {
  late AppDatabase db;
  late List<AppError> reported;
  late StreamSubscription<AppError> sub;

  setUp(() async {
    AppErrors.resetForTest();
    reported = [];
    sub = AppErrors.stream.listen(reported.add);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.upsertSongs([_row('s1', 'Doomed'), _row('s2', 'Keeper')]);
  });
  tearDown(() async {
    await sub.cancel();
    await db.close();
  });

  ProviderContainer container(CompanionClient companion,
      {bool online = true}) {
    final c = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      isOnlineProvider.overrideWith((_) => Stream.value(online)),
      companionClientProvider.overrideWithValue(companion),
      // Nothing listens on port 9: every Navidrome request is refused at
      // once, which is what makes the cleanup fail in these tests.
      serverConfigProvider.overrideWith((_) async => const SubsonicConfig(
          serverUrl: 'http://127.0.0.1:9', username: 'u', password: 'p')),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  testWidgets(
      'a slow delete finishes after its row is gone and reports the result',
      (tester) async {
    final gate = Completer<void>();
    final companion = _FakeCompanion((_) => gate.future);
    final c = container(companion, online: false);
    await tester.runAsync(() async {
      c.listen(isOnlineProvider, (_, __) {});
      await c.read(isOnlineProvider.future);
      await c.read(serverConfigProvider.future);
    });

    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: const MaterialApp(home: Scaffold(body: _SongList())),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    await settle();
    expect(find.text('Doomed'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('delete-s1')));
    await tester.pump();
    await tester.tap(find.text('Delete'));
    await settle();

    // The row is gone (pending delete) before the server has answered.
    expect(find.text('Doomed'), findsNothing);
    expect(find.text('Keeper'), findsOneWidget);

    gate.complete();
    // Local cleanup (real database I/O), then the background Navidrome
    // cleanup, whose first poll waits 2 s on the test's fake clock and then
    // fails against the unreachable server.
    for (var i = 0; i < 40 && reported.isEmpty; i++) {
      await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 500));
    }

    expect(companion.deleted, ['s1']);
    expect(find.text('"Doomed" deleted'), findsOneWidget);
    expect(await tester.runAsync(() => db.getSongById('s1')), isNull);
    expect(reported.map((e) => e.message).single,
        contains('"Doomed" was deleted, but Navidrome still lists it'));
  });

  test('a refused delete brings the song back and says why', () async {
    final c = container(_FakeCompanion((_) async =>
            throw _refused(403, {'error': 'path outside music directory'})),
        // Offline: no library refresh outliving the test.
        online: false);
    c.listen(isOnlineProvider, (_, __) {});
    await c.read(isOnlineProvider.future);
    await c.read(serverConfigProvider.future);
    c.listen(allSongsProvider, (_, __) {});

    final error = await deleteSongFromServer(c, _song)
        .then<Object?>((_) => null, onError: (Object e) => e);

    expect(error, isA<DioException>());
    expect(describeError(error!),
        'Access denied (HTTP 403): path outside music directory');
    final songs = await c.read(allSongsProvider.future);
    expect(songs.map((s) => s.id), containsAll(['s1', 's2']));
    expect(await db.getSongById('s1'), isNotNull);
    expect(reported, isEmpty);
  });

  test('a delete refused during a library refresh leaves the refresh intact',
      () async {
    // The refresh is in flight while the delete marks the song pending and
    // then, refused, puts it back. allSongsProvider used to watch the pending
    // set: both changes rebuilt it mid-refresh and the old refresh then used
    // its stale ref (a Riverpod assertion, seen on Android).
    final release = Completer<void>();
    final c = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      isOnlineProvider.overrideWith((_) => Stream.value(true)),
      companionClientProvider.overrideWithValue(_FakeCompanion((_) async =>
          throw _refused(403, {'error': 'path outside music directory'}))),
      subsonicClientProvider.overrideWithValue(SubsonicClient(
          const SubsonicConfig(
              serverUrl: 'http://nd.test', username: 'u', password: 'p'),
          dio: Dio()..httpClientAdapter = _SlowLibrary(release))),
      serverConfigProvider.overrideWith((_) async => null),
    ]);
    addTearDown(c.dispose);
    c.listen(isOnlineProvider, (_, __) {});
    await c.read(isOnlineProvider.future);
    final seen = <List<String>>[];
    final errors = <Object>[];
    c.listen<AsyncValue<List<Song>>>(allSongsProvider, (_, next) {
      if (next.hasError) errors.add(next.error!);
      final v = next.valueOrNull;
      if (v != null) seen.add([for (final s in v) s.id]);
    }, fireImmediately: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    await expectLater(deleteSongFromServer(c, _song), throwsA(isA<DioException>()));
    release.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(errors, isEmpty);
    expect(c.read(librarySyncErrorProvider), isNull);
    expect(seen.last, containsAll(['s1', 's2']));
    expect(seen.any((ids) => !ids.contains('s1')), isTrue,
        reason: 'the song was hidden while the delete ran');
  });

  test('an album page hides a song while its delete is pending', () async {
    final gate = Completer<void>();
    final c = container(_FakeCompanion((_) => gate.future), online: false);
    c.listen(isOnlineProvider, (_, __) {});
    await c.read(isOnlineProvider.future);
    await c.read(serverConfigProvider.future);
    c.listen(albumSongsProvider('al-del'), (_, __) {});
    expect((await c.read(albumSongsProvider('al-del').future)).map((s) => s.id),
        containsAll(['s1', 's2']));

    final deleting = deleteSongFromServer(c, _song);
    expect((await c.read(albumSongsProvider('al-del').future)).map((s) => s.id),
        ['s2']);
    gate.complete();
    await deleting;
    expect((await c.read(albumSongsProvider('al-del').future)).map((s) => s.id),
        ['s2']);
  });
}

class _SongList extends ConsumerWidget {
  const _SongList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    return ListView(children: [for (final s in songs) _Row(s, key: ValueKey(s.id))]);
  }
}

class _Row extends ConsumerWidget {
  final Song song;
  const _Row(this.song, {super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListTile(
        title: Text(song.title),
        trailing: IconButton(
          key: ValueKey('delete-${song.id}'),
          icon: const Icon(Icons.delete),
          onPressed: () => confirmAndDeleteSong(context, ref, song),
        ),
      );
}
