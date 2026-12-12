// The end of the queue, system Back on Now Playing, and the mute key, end to
// end against the throwaway Navidrome.
//
// - The last song finishing (repeat off) leaves the player paused, showing
//   Play, and Play starts that song again. It used to keep showing Pause and
//   take two presses (Linux) or stay at the end (Android).
// - System Back closes Now Playing instead of leaving the app.
// - Linux: M mutes and M again restores the volume from before, not 100 %.
// - Linux: Escape closes Now Playing opened from an album page's mini
//   player too, not only the shell's.
// - Linux: Library → Downloaded survives narrowing the window (as a page)
//   and widening it again (back in the pane, beside the sidebar).
//
// Run with scripts/test-linux.sh or scripts/test-android.sh (docs/testing.md).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:melodize/core/utils/platform_info.dart';
import 'package:melodize/features/library/album_detail_screen.dart';
import 'package:melodize/features/library/library_screen.dart';
import 'package:melodize/features/player/mini_player.dart';
import 'package:melodize/features/player/page_mini_player.dart';
import 'package:melodize/features/settings/downloaded_songs_screen.dart';
import 'package:melodize/features/shell/main_shell.dart';
import 'package:melodize/main.dart' as app;

import 'helpers.dart';

void main() {
  initIntegration();

  testWidgets('queue end, Back from Now Playing, mute key', (tester) async {
    requireServer();
    app.main();
    await connectIfNeeded(tester);
    final h = handlerOf(tester);

    // A one-song queue, played to its end.
    await searchSong(tester, 'Electro 1', 'Electro 1');
    final song = songTile(tester, 'Electro 1');
    await h.loadQueue([song]);
    await pumpUntilTrue(
        tester,
        () =>
            h.player.playing &&
            h.player.processingState == ProcessingState.ready &&
            h.player.duration != null,
        reason: 'Electro 1 playing');
    final duration = h.player.duration!;
    await h.seek(duration - const Duration(milliseconds: 1500));
    await pumpUntilTrue(
        tester, () => h.player.processingState == ProcessingState.completed,
        reason: 'the queue to finish', timeout: const Duration(seconds: 20));

    // Finished: paused, and the mini player offers Play.
    await pumpUntilTrue(tester, () => !h.player.playing,
        reason: 'the player to pause at the end of the queue');
    await pumpUntil(
        tester,
        find.descendant(
            of: find.byType(MiniPlayer),
            matching: find.byIcon(Icons.play_arrow_rounded)));

    // One Play starts the song again from the top. Not awaited: just_audio's
    // play() completes only when playback stops again.
    unawaited(h.play());
    await pumpUntilTrue(
        tester,
        () =>
            h.player.playing &&
            h.player.processingState != ProcessingState.completed &&
            h.player.position < duration - const Duration(seconds: 3),
        reason: 'Play to replay the finished song');
    expect(h.currentSong?.id, song.id);
    await pauseIfPlaying(tester);

    // System Back closes Now Playing and keeps the app open.
    await openNowPlaying(tester);
    expect(find.text('Now Playing').hitTestable(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.text('Now Playing').hitTestable(), findsNothing,
        reason: 'Back closes Now Playing');
    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(MiniPlayer).hitTestable(), findsOneWidget);

    if (isDesktopPlatform) {
      // Escape closes Now Playing opened from an album page.
      await openLibraryView(tester, 'albums');
      await tapVisible(tester, find.text('Electro Album'));
      await pumpUntil(tester, find.byType(AlbumDetailScreen));
      await tester.tap(find
          .descendant(
              of: find.byType(PageMiniPlayer), matching: find.byType(Text))
          .first);
      await pumpUntil(tester, find.text('Now Playing').hitTestable());
      await pumpFor(tester, const Duration(milliseconds: 500));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await pumpFor(tester, const Duration(milliseconds: 800));
      expect(find.text('Now Playing').hitTestable(), findsNothing,
          reason: 'Escape closes Now Playing opened from the album page');
      expect(find.byType(AlbumDetailScreen), findsOneWidget,
          reason: 'Escape closes only Now Playing');
      await goBack(tester);

      // Downloaded across the breakpoint, narrow and wide again.
      await openLibraryView(tester, 'downloaded');
      final inPane = find.descendant(
          of: find.byType(LibraryScreen),
          matching: find.byType(DownloadedSongsScreen));
      await pumpUntil(tester, inPane);
      final wide = tester.view.physicalSize;
      final ratio = tester.view.devicePixelRatio;
      try {
        tester.view.physicalSize = Size(700 * ratio, wide.height);
        await pumpFor(tester, const Duration(seconds: 1));
        expect(libraryIsWide(), isFalse);
        expect(find.byType(DownloadedSongsScreen), findsOneWidget,
            reason: 'narrow: Downloaded stays open, as a page');
        expect(inPane, findsNothing);
        tester.view.physicalSize = wide;
        await pumpFor(tester, const Duration(seconds: 1));
        expect(libraryIsWide(), isTrue,
            reason: 'wide again: the sidebar shows, no page covers it');
        expect(inPane, findsOneWidget,
            reason: 'wide again: Downloaded is back in the pane');
      } finally {
        tester.view.resetPhysicalSize();
      }
      await openLibraryView(tester, 'all');

      // M mutes, M again restores the earlier volume.
      FocusManager.instance.primaryFocus?.unfocus();
      await h.player.setVolume(0.25);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await pumpUntilTrue(tester, () => h.player.volume == 0,
          reason: 'M to mute');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await pumpUntilTrue(tester, () => (h.player.volume - 0.25).abs() < 0.01,
          reason: 'M again to restore 25 %, got ${h.player.volume}');
      await h.player.setVolume(1);
    }
  });
}
