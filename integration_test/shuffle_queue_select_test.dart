// Shuffle starts, Play next, the end of a shuffled queue, and Select all in a
// filtered Library list, end to end against the throwaway Navidrome.
//
// - Shuffle all opens with a random song and a new order each time (it used
//   to repeat the same start and order all session).
// - A song queued with Play next is the song that actually plays next, also
//   in smart shuffle. On Linux the player (mpv) kept it at the end of its
//   own playlist, so the app showed one song and played another. The test
//   library's durations tell them apart: Electro 40 s, Deletable 15 s.
// - A shuffled queue that runs out stops on its last song instead of going
//   on to a song already played (Linux).
//   Next there does not wrap to the first song while Repeat is off.
// - Select all in Library → Songs with a search picks only the songs shown,
//   and a search that hides every picked song disables the bulk actions.
//
// Run with scripts/test-linux.sh or scripts/test-android.sh (docs/testing.md).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:melodize/core/audio/shuffle_mode.dart';
import 'package:melodize/core/models/song.dart';
import 'package:melodize/core/providers.dart';
import 'package:melodize/features/library/library_screen.dart';
import 'package:melodize/main.dart' as app;

import 'helpers.dart';

void main() {
  initIntegration();

  testWidgets('shuffle starts, Play next, shuffled queue end, Select all',
      (tester) async {
    requireServer();
    app.main();
    await connectIfNeeded(tester);
    final h = handlerOf(tester);

    Future<void> waitPlaying(String title) => pumpUntilTrue(
        tester,
        () =>
            h.currentSong?.title == title &&
            h.player.playing &&
            h.player.processingState == ProcessingState.ready &&
            h.player.duration != null,
        reason: '$title playing',
        describe: () => 'now ${h.currentSong?.title}, '
            'playing ${h.player.playing}, ${h.player.processingState}, '
            '${h.player.position}/${h.player.duration}, '
            'volume ${h.player.volume}');

    // The file the player really opened, by its length.
    void expectPlayingFile(String title, int seconds) {
      expect(h.currentSong?.title, title);
      final d = h.player.duration!.inMilliseconds / 1000;
      expect((d - seconds).abs(), lessThan(2),
          reason: 'the player plays $title (${seconds}s), not a ${d}s file');
    }

    // ── Shuffle all: a random start and a new order every time ──
    await openLibraryView(tester, 'all');
    final starts = <String>{};
    final orders = <String>{};
    for (var i = 0; i < 4; i++) {
      await tapVisible(tester, find.byKey(const Key('pinned-shuffle')));
      await pumpUntilTrue(
          tester,
          () =>
              h.currentShuffleMode == ShuffleMode.shuffle &&
              h.queueSnapshot.songs.length > 20 &&
              h.currentSong != null,
          reason: 'Shuffle all to load the library');
      await pumpFor(tester, const Duration(milliseconds: 600));
      // Nothing may sit before the start song: songs there count as heard
      // and are left out of the shuffle (they never played).
      final first = h.queueSnapshot.songs.first;
      // A 1-second fixture ("One Second") can finish during the wait above:
      // then the queue has moved on to its second song, which is correct.
      final finishedShort = (first.duration ?? 99) <= 2 &&
          h.queueSnapshot.currentIndex == 1;
      expect(h.queueSnapshot.currentIndex, finishedShort ? 1 : 0,
          reason: 'Shuffle all starts the queue at its start song');
      if (!finishedShort) {
        expect(first.id, h.currentSong!.id,
            reason: 'Shuffle all queue begins with the start song');
      }
      starts.add(first.id);
      orders.add(h.queueSnapshot.songs.take(8).map((s) => s.id).join(','));
    }
    expect(starts.length, greaterThan(1), reason: 'Shuffle all start songs');
    expect(orders.length, greaterThan(1), reason: 'Shuffle all orders');
    await pauseIfPlaying(tester);
    await h.applyShuffleMode(ShuffleMode.off);

    // ── Select all with a search picks only the songs shown ──
    await openLibraryView(tester, 'songs');
    if (!libraryIsWide()) {
      await tapVisible(tester, find.byTooltip('Search your library'));
    }
    final field = find.descendant(
        of: find.byType(LibraryScreen), matching: find.byType(TextField));
    await pumpUntil(tester, field);
    await tester.enterText(field.first, 'Electro');
    await pumpUntil(tester, songRow('Electro 1'));
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(songRow('Rock 1'), findsNothing);
    await tester.longPress(songRow('Electro 1').first);
    await pumpUntil(tester, find.text('1 selected'));
    await tapVisible(tester, find.byTooltip('More'));
    await tapVisible(tester, find.text('Select all'));
    await pumpUntil(tester, find.text('6 selected'));

    // A second search after the selection filters the list again. Set the
    // text directly: enterText into a field that already holds a query does
    // not reach it in the test harness (see searchSong in helpers.dart).
    void setQuery(String q) =>
        tester.widget<TextField>(field.first).controller!.text = q;

    // The search now hides every picked song: nothing to act on, so the
    // bulk actions are off (they used to add 0 songs).
    setQuery('Rock');
    await pumpUntil(tester, find.text('0 selected'));
    for (final action in ['Add to queue', 'Play next']) {
      final button = tester.widget<IconButton>(find.ancestor(
          of: find.byTooltip(action), matching: find.byType(IconButton)));
      expect(button.onPressed, isNull, reason: '$action with 0 selected');
    }
    await tapVisible(tester, find.byTooltip('Cancel selection'));
    setQuery('Rock');
    try {
      await pumpUntil(tester, songRow('Rock 1'));
    } on TestFailure {
      final texts = find
          .byType(Text)
          .hitTestable()
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .whereType<String>()
          .join(' | ');
      final fields = find
          .byType(TextField)
          .evaluate()
          .map((e) => (e.widget as TextField).controller?.text)
          .join(' / ');
      fail('second Library search: fields [$fields]; on screen: $texts');
    }
    expect(songRow('Electro 1'), findsNothing);
    setQuery('');

    final library = await container(tester).read(allSongsProvider.future);
    Song byTitle(String t) => library.firstWhere((s) => s.title == t);
    final electro1 = byTitle('Electro 1');
    final electro2 = byTitle('Electro 2');
    final deletable1 = byTitle('Deletable 1');
    final deletable2 = byTitle('Deletable 2');

    // ── Play next, normal order: the queued song is what plays ──
    await h.loadQueue([electro1, electro2]);
    await waitPlaying('Electro 1');
    await h.playNext(deletable1);
    await h.skipToNext();
    await waitPlaying('Deletable 1');
    expectPlayingFile('Deletable 1', 15);
    // Then on to the song that was next before.
    await h.skipToNext();
    await waitPlaying('Electro 2');
    expectPlayingFile('Electro 2', 40);

    // ── Play next in smart shuffle, natural song change ──
    await h.applyShuffleMode(ShuffleMode.smartShuffle);
    await h.loadQueue([electro1, electro2]);
    await waitPlaying('Electro 1');
    await pumpFor(tester, const Duration(seconds: 1));
    await h.playNext(deletable2);
    expect(h.queueSnapshot.songs[h.queueSnapshot.currentIndex + 1].title,
        'Deletable 2');
    await h.seek(h.player.duration! - const Duration(seconds: 6));
    await pumpUntilTrue(tester, () => h.currentSong?.title != 'Electro 1',
        reason: 'the song to change', timeout: const Duration(seconds: 20));
    await waitPlaying('Deletable 2');
    expectPlayingFile('Deletable 2', 15);

    // ── The end of a shuffled queue: stop on its last song ──
    await h.applyShuffleMode(ShuffleMode.shuffle);
    await h.loadQueue([electro1, electro2, deletable1, deletable2]);
    await pumpUntilTrue(tester, () => h.queueSnapshot.songs.length == 4,
        reason: 'the shuffled queue');
    await pumpFor(tester, const Duration(seconds: 1));
    final last = h.queueSnapshot.songs.length - 1;
    final lastTitle = h.queueSnapshot.songs[last].title;
    await h.skipToIndex(last);
    await waitPlaying(lastTitle);
    await pumpFor(tester, const Duration(seconds: 1));
    await h.seek(h.player.duration! - const Duration(seconds: 2));
    await pumpUntilTrue(tester, () => !h.player.playing,
        reason: 'the player to stop at the end of the shuffled queue',
        timeout: const Duration(seconds: 15));
    await pumpFor(tester, const Duration(seconds: 2));
    expect(h.player.playing, isFalse,
        reason: 'nothing already played starts after the queue ends');
    expect(h.currentSong?.title, lastTitle);

    // Next at the end with Repeat off stays there instead of wrapping to the
    // first song of the shuffled queue.
    expect(h.player.loopMode, LoopMode.off);
    await h.skipToNext();
    await pumpFor(tester, const Duration(seconds: 1));
    expect(h.currentSong?.title, lastTitle,
        reason: 'Next on the last song with Repeat off');
    expect(h.queueSnapshot.currentIndex, last);

    await h.applyShuffleMode(ShuffleMode.off);
  });
}
