// Findings of the v1.18.3 QA pass, end to end against the throwaway Navidrome:
//
// - An Undo snackbar on Now Playing times out, and closing the player ends
//   it (it used to stay, and come back on every reopen).
// - Lyrics follow the playhead: opening them paused mid-song, seeking far
//   ahead with wrapped lines, and the Follow timeout all keep the active
//   line on screen. A repeated chorus ("[01:40.00][01:50.00]...") shows no
//   raw timestamps; untimed lyrics say they are not synced.
// - Menus fit short windows (420x640): the song menu and a recommendation's
//   "Not interested" choice can be reached by scrolling.
// - Linux: the Library sidebar search filters Liked songs in place instead
//   of jumping to Overview.
// - With the test companion (scripts/test-companion.sh): a Deezer import
//   whose file credits a guest artist still gets its like, after the page
//   that started it is gone, the preview's heart stays full, and a failed
//   import says why on its "Waiting to be added" row.
//
// Run with scripts/test-linux.sh or scripts/test-android.sh (docs/testing.md);
// add the companion defines for the import part, then reset the library.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/models/song.dart';
import 'package:melodize/core/providers.dart';
import 'package:melodize/core/utils/platform_info.dart';
import 'package:melodize/features/library/song_collection_screen.dart';
import 'package:melodize/features/player/now_playing_screen.dart';
import 'package:melodize/main.dart' as app;
import 'package:melodize/shared/utils/snack.dart';

import 'helpers.dart';

const _companionUrl = String.fromEnvironment('COMPANION_URL');
const _companionKey = String.fromEnvironment('COMPANION_KEY');

/// 40 wrapped lines, one every 2 s, and a chorus sung twice.
String _lrc() {
  final b = StringBuffer();
  String two(int n) => n.toString().padLeft(2, '0');
  for (var i = 0; i < 40; i++) {
    final t = i * 2;
    b.writeln('[${two(t ~/ 60)}:${two(t % 60)}.00]Line $i, long enough to '
        'wrap onto a second and maybe a third row on a phone screen');
  }
  b.writeln('[01:40.00][01:50.00]Chorus that comes back twice');
  return b.toString();
}

/// The lyric rows on screen and which one is active.
List<({String text, bool active, Rect rect})> _lyricRows(WidgetTester tester) => [
      for (final e in find
          .byWidgetPredicate((w) => w.runtimeType.toString() == '_LyricLine')
          .evaluate())
        (
          text: (e.widget as dynamic).text as String,
          active: (e.widget as dynamic).isActive as bool,
          rect: tester.getRect(find.byWidget(e.widget)),
        ),
    ];

/// The active lyric line, checked to be inside the lyrics list on screen.
String _activeVisibleLine(WidgetTester tester) {
  final rows = _lyricRows(tester);
  final active = rows.where((r) => r.active).toList();
  expect(active, hasLength(1), reason: 'one active line is built');
  final list = tester.getRect(find
      .ancestor(
          of: find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == '_LyricLine'),
          matching: find.byType(ListView))
      .first);
  final r = active.single.rect;
  expect(r.center.dy, inInclusiveRange(list.top, list.bottom),
      reason: '"${active.single.text}" is on screen');
  return active.single.text;
}

/// Library → Liked songs: the sidebar entry on wide windows, the Overview
/// tile on phones.
Future<void> _openLiked(WidgetTester tester) async {
  await openLibraryView(tester, 'all');
  if (libraryIsWide()) {
    await tapVisible(tester, find.byKey(const Key('library-nav-liked')));
  } else {
    await tapVisible(tester, find.byKey(const Key('pinned-liked')));
  }
  await pumpUntil(tester, find.byType(LikedSongsScreen));
}

void main() {
  initIntegration();

  testWidgets('QA v1.18.3: snackbars, lyrics, short menus, search, imports',
      (tester) async {
    requireServer();
    app.main();
    await connectIfNeeded(tester);
    final c = container(tester);
    final h = handlerOf(tester);
    // A new profile first shows its (empty) cache; wait for the server's.
    List<Song> library() => c.read(allSongsProvider).valueOrNull ?? const [];
    await pumpUntilTrue(
        tester, () => library().any((s) => s.title == 'Nine Minutes'),
        reason: 'the library to load');
    final songs = library();
    Song byTitle(String t) => songs.firstWhere((s) => s.title == t);
    final nine = byTitle('Nine Minutes');
    final rock1 = byTitle('Rock 1');
    final db = c.read(databaseProvider);
    await db.cacheLyrics(nine.id, null, _lrc());
    await db.cacheLyrics(rock1.id, 'Just words\nwith no timing', null);

    // ── Lyrics: opened paused at 0:33 (line 16 is 0:32-0:34) ──
    await h.loadQueue([nine]);
    await pumpUntilTrue(tester, () => h.currentSong?.id == nine.id);
    await h.pause();
    await h.seek(const Duration(seconds: 33));
    await pumpFor(tester, const Duration(seconds: 1));
    await openNowPlaying(tester);
    await tester.tap(find.byIcon(Icons.lyrics_outlined).first);
    await pumpUntil(tester,
        find.byWidgetPredicate((w) => w.runtimeType.toString() == '_LyricLine'));
    await pumpFor(tester, const Duration(seconds: 2));
    expect(_activeVisibleLine(tester), startsWith('Line 16,'),
        reason: 'opened paused at 0:33');

    // Seeking from 0:03 far ahead keeps the active line on screen.
    await h.seek(const Duration(seconds: 3));
    await pumpFor(tester, const Duration(seconds: 2));
    expect(_activeVisibleLine(tester), startsWith('Line 1,'));
    await h.seek(const Duration(seconds: 77));
    await pumpFor(tester, const Duration(seconds: 3));
    expect(_activeVisibleLine(tester), startsWith('Line 38,'),
        reason: 'after seeking to 1:17');

    // Scrolling away shows Follow; after the idle timeout the list comes
    // back to the active line by itself.
    await tester.fling(
        find.byWidgetPredicate((w) =>
            w.runtimeType.toString() == '_LyricLine' &&
            (w as dynamic).isActive == true),
        const Offset(0, 1500),
        2000);
    await pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.byIcon(Icons.my_location_rounded), findsOneWidget);
    await pumpFor(tester, const Duration(seconds: 6));
    expect(find.byIcon(Icons.my_location_rounded), findsNothing);
    expect(_activeVisibleLine(tester), startsWith('Line 38,'),
        reason: 'Follow resumed and scrolled back');

    // The chorus sung twice: both times, no raw timestamps.
    await h.seek(const Duration(seconds: 111));
    await pumpFor(tester, const Duration(seconds: 3));
    expect(_activeVisibleLine(tester), 'Chorus that comes back twice');
    expect(_lyricRows(tester).where((r) => r.text.contains('[')), isEmpty);

    // Untimed lyrics say so.
    await h.loadQueue([rock1]);
    await pumpUntilTrue(tester, () => h.currentSong?.id == rock1.id);
    await h.pause();
    await pumpUntil(tester, find.byKey(const Key('lyrics-not-synced')),
        timeout: const Duration(seconds: 40));
    expect(find.text('Just words\nwith no timing'), findsOneWidget);

    // ── Undo snackbar on the player ──
    final player = tester.element(find.byType(NowPlayingScreen));
    showStyledSnack(player, 'Hidden. Test one.',
        actionLabel: 'Undo', onAction: () {});
    await pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Hidden. Test one.'), findsOneWidget);
    await pumpFor(tester, const Duration(seconds: 6));
    expect(find.text('Hidden. Test one.'), findsNothing,
        reason: 'an Undo snackbar times out');
    showStyledSnack(tester.element(find.byType(NowPlayingScreen)),
        'Hidden. Test two.', actionLabel: 'Undo', onAction: () {});
    await pumpFor(tester, const Duration(milliseconds: 500));
    await tester.binding.handlePopRoute();
    await pumpFor(tester, const Duration(seconds: 1));
    await openNowPlaying(tester);
    expect(find.text('Hidden. Test two.'), findsNothing,
        reason: 'closing the player ended its snackbar');
    await tester.binding.handlePopRoute();
    await pumpFor(tester, const Duration(seconds: 1));

    // ── Short window: menus scroll to their last choices ──
    final size = tester.view.physicalSize;
    final ratio = tester.view.devicePixelRatio;
    try {
      tester.view.physicalSize = const Size(420, 640) * ratio;
      await pumpFor(tester, const Duration(seconds: 1));
      await searchSong(tester, 'Rock 1', 'Rock 1');
      await openSongOptions(tester, 'Rock 1');
      final sheet = find.byType(BottomSheet);
      final lastTile = find
          .descendant(of: sheet, matching: find.byType(ListTile))
          .last;
      await tester.ensureVisible(lastTile);
      await pumpFor(tester, const Duration(milliseconds: 500));
      expect(lastTile.hitTestable(), findsOneWidget,
          reason: 'the song menu\'s last choice can be reached');
      await tester.binding.handlePopRoute();
      await pumpFor(tester, const Duration(milliseconds: 600));

      // A recommendation (a Deezer preview) in the player: "Not interested"
      // opens its song/artist choice where it can be tapped.
      final preview = Song.fromRecommendation(
        deezerId: 990009,
        title: 'Preview Song',
        artist: 'Preview Artist',
        album: 'Preview Album',
        durationSeconds: 20,
        previewUrl: c.read(subsonicClientProvider)!.streamUrl(rock1.id),
      );
      await h.loadQueue([preview]);
      await pumpUntilTrue(tester, () => h.currentSong?.id == preview.id);
      await h.pause();
      await openNowPlaying(tester);
      await tester.tap(find
          .descendant(
              of: find.byType(NowPlayingScreen),
              matching: find.byIcon(Icons.more_vert_rounded))
          .first);
      await pumpUntil(tester, find.text('Not interested'));
      await tester.ensureVisible(find.text('Not interested'));
      await pumpFor(tester, const Duration(milliseconds: 300));
      await tester.tap(find.text('Not interested'));
      await pumpFor(tester, const Duration(seconds: 1));
      expect(find.text('This song').hitTestable(), findsOneWidget,
          reason: '"This song" can be tapped in a short window');
      await tester.binding.handlePopRoute();
      await pumpFor(tester, const Duration(milliseconds: 600));
      await tester.binding.handlePopRoute();
      await pumpFor(tester, const Duration(seconds: 1));
    } finally {
      tester.view.physicalSize = size;
      await pumpFor(tester, const Duration(seconds: 1));
    }

    // ── Linux: the sidebar search filters Liked songs in place ──
    if (isDesktopPlatform) {
      if (!c.read(likesProvider).contains(rock1.id)) {
        await c.read(likesProvider.notifier).toggle(rock1);
      }
      await _openLiked(tester);
      final search = find.byKey(const Key('library-search-field'));
      await tester.enterText(
          find.descendant(of: search, matching: find.byType(TextField)),
          'zzz-nothing');
      await pumpFor(tester, const Duration(seconds: 1));
      expect(find.byType(LikedSongsScreen), findsOneWidget,
          reason: 'typing on Liked songs stays there');
      expect(find.text('Nothing matches "zzz-nothing"'), findsOneWidget);
      expect(songRow('Rock 1'), findsNothing);
      tester
          .widget<TextField>(
              find.descendant(of: search, matching: find.byType(TextField)))
          .controller!
          .text = 'Rock';
      await pumpUntil(tester, songRow('Rock 1'));
      tester
          .widget<TextField>(
              find.descendant(of: search, matching: find.byType(TextField)))
          .controller!
          .text = '';
      await pumpFor(tester, const Duration(milliseconds: 500));
      await c.read(likesProvider.notifier).toggle(rock1);
    }

    // ── Imports through the test companion ──
    if (_companionUrl.isEmpty) return;
    final prefs = c.read(preferencesNotifierProvider);
    await c.read(preferencesNotifierProvider.notifier).update(prefs.copyWith(
        companionUrl: _companionUrl, companionApiKey: _companionKey));
    final likes = c.read(likesProvider.notifier);
    final horizon = Song.fromRecommendation(
      deezerId: 990001,
      title: 'Shared Horizon',
      artist: 'Lumen Drift',
      album: 'Deezer Album',
      durationSeconds: 15,
      previewUrl: c.read(subsonicClientProvider)!.streamUrl(rock1.id),
    );
    final broken = Song.fromRecommendation(
      deezerId: 990002,
      title: 'Never Arrives',
      artist: 'Lumen Drift',
      album: 'Deezer Album',
      durationSeconds: 15,
      previewUrl: c.read(subsonicClientProvider)!.streamUrl(rock1.id),
    );
    await likes.likeRecommendation(horizon);
    await likes.likeRecommendation(broken);
    final imports = c.read(serverImportsProvider.notifier);
    await imports.start(990001);
    await imports.start(990002);
    // Nothing on screen follows the jobs: the app does.
    await openTab(tester, 'Home');

    await pumpUntilTrue(
        tester,
        () => (c.read(likedSongsProvider).valueOrNull ?? const [])
            .any((s) => s.title == 'Shared Horizon'),
        timeout: const Duration(seconds: 120),
        reason: '"Shared Horizon" (credited with a guest) to be liked');
    final imported = c
        .read(likedSongsProvider)
        .value!
        .firstWhere((s) => s.title == 'Shared Horizon');
    expect(imported.artist, contains('Kaito Ren'));
    expect(c.read(songLikedProvider(likeKeyOf(horizon))), isTrue,
        reason: 'the preview\'s heart stays full');
    await pumpUntilTrue(
        tester,
        () => (c.read(pendingLikesProvider).valueOrNull ?? const [])
            .every((p) => p.deezerId != 990001),
        reason: 'the pending like to be done');

    await pumpUntilTrue(
        tester, () => !(c.read(serverImportsProvider)[990002]?.isRunning ?? true),
        timeout: const Duration(seconds: 60),
        reason: 'the failing import to end');
    await _openLiked(tester);
    await pumpUntil(tester, find.textContaining("couldn't add"),
        timeout: const Duration(seconds: 20));
    expect(find.textContaining('no file was produced'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Shared Horizon'), findsOneWidget,
        reason: 'listed once, as liked, not also as waiting');
    await c.read(likesProvider.notifier).toggle(imported);
    await likes.unlikeRecommendation(990002);
  });
}
