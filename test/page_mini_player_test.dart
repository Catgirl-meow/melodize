// Pages pushed above the shell (album, playlist, collections) show a mini
// player while a song is loaded, and it opens Now Playing above the page;
// Back closes Now Playing and leaves the page where it was. As a pane inside
// the shell (first route) the page shows none: the shell has its own.
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/api/subsonic_client.dart';
import 'package:melodize/core/db/database.dart';
import 'package:melodize/core/models/album.dart';
import 'package:melodize/core/models/app_preferences.dart';
import 'package:melodize/core/models/song.dart';
import 'package:melodize/core/providers.dart';
import 'package:melodize/features/library/album_detail_screen.dart';
import 'package:melodize/features/player/mini_player.dart';
import 'package:melodize/features/player/now_playing_screen.dart';
import 'package:melodize/features/player/page_mini_player.dart';

const album = Album(
    id: 'al1', name: 'Glasshouse', artist: 'Nova Lyra', songCount: 2,
    duration: 400, year: 2022);
const songs = [
  Song(id: 's1', title: 'Glasshouse Heart', artist: 'Nova Lyra',
      album: 'Glasshouse', albumId: 'al1', track: 1, duration: 200),
  Song(id: 's2', title: 'Undertow', artist: 'Nova Lyra',
      album: 'Glasshouse', albumId: 'al1', track: 2, duration: 200),
];

/// Pumps a home page with a button that pushes the album page.
Future<void> pumpAlbum(WidgetTester tester,
    {Song? playing = const Song(
        id: 'x', title: 'Now Here', artist: 'Someone', album: 'Else',
        duration: 180),
    bool floating = true,
    Size size = const Size(412, 915)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
  addTearDown(tester.view.reset);
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);

  await tester.pumpWidget(ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(db),
      isOnlineProvider.overrideWith((_) => Stream.value(true)),
      subsonicClientProvider.overrideWithValue(SubsonicClient(
          const SubsonicConfig(
              serverUrl: 'http://127.0.0.1:9', username: 'u', password: 'p'))),
      downloadedPathsProvider.overrideWithValue(const {}),
      preferencesNotifierProvider.overrideWith((_) => PreferencesNotifier
          .inMemory(AppPreferences(floatingNavBar: floating))),
      currentSongStreamProvider.overrideWith((_) => Stream.value(playing)),
      albumSongsProvider(album.id).overrideWith((_) async => songs),
    ],
    child: MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          bottomNavigationBar: const PageMiniPlayer(),
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const AlbumDetailScreen(album: album))),
              child: const Text('open album'),
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('the first route (a shell pane) shows no page mini player',
      (tester) async {
    await pumpAlbum(tester);
    expect(find.byType(MiniPlayer), findsNothing);
  });

  testWidgets('a pushed page shows the mini player above its list',
      (tester) async {
    await pumpAlbum(tester);
    await tester.tap(find.text('open album'));
    await settle(tester);

    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(find.text('Now Here'), findsWidgets);
    // The last track row sits above the mini player, not under it.
    final lastRow = tester.getRect(find.text('Undertow'));
    final player = tester.getRect(find.byType(MiniPlayer));
    expect(lastRow.bottom, lessThanOrEqualTo(player.top));
    // Nothing reaches into the system navigation inset.
    expect(player.bottom, lessThanOrEqualTo(915 - 24 + 0.5));
  });

  testWidgets('no song loaded: no mini player and no empty band',
      (tester) async {
    await pumpAlbum(tester, playing: null);
    await tester.tap(find.text('open album'));
    await settle(tester);
    expect(find.byType(MiniPlayer), findsNothing);
    expect(
        tester.getSize(find.byType(PageMiniPlayer)).height, 0);
  });

  testWidgets('it opens Now Playing above the page; Back returns to the page',
      (tester) async {
    for (final floating in [true, false]) {
      await tester.pumpWidget(const SizedBox());
      await pumpAlbum(tester, floating: floating);
      await tester.tap(find.text('open album'));
      await settle(tester);

      await tester.tap(find.descendant(
          of: find.byType(MiniPlayer), matching: find.text('Now Here')));
      await settle(tester);
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(find.text('Now Playing').hitTestable(), findsOneWidget);

      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byType(NowPlayingScreen), findsNothing);
      expect(find.text('Glasshouse').hitTestable(), findsWidgets,
          reason: 'back on the album page (floating: $floating)');
    }
  });
}
