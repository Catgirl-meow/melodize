// Findings of the v1.18.2 QA pass, end to end against the throwaway Navidrome:
//
// - Digits typed into a text field (Search, Companion URL, API key) reach the
//   field. The shell's 1-4 tab shortcuts used to take them: Search switched
//   tabs mid-query and the companion fields lost every digit (Linux, and
//   Android keyboards that send key events). With no field focused, 1-4
//   still switch tabs on desktop.
// - Now Playing closed on its lyrics page reopens on the player, also after
//   the song changed (it used to reopen on the old lyrics page, spinning).
// - Home leaves "Play a few songs" once a song has played, without a
//   restart. Checked only when the profile starts with no taste at all
//   (the test server's own play counts count as taste).
//
// Run with scripts/test-linux.sh or scripts/test-android.sh (docs/testing.md).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:melodize/core/models/recommendations_state.dart';
import 'package:melodize/core/providers.dart';
import 'package:melodize/core/utils/platform_info.dart';
import 'package:melodize/features/search/search_screen.dart';
import 'package:melodize/main.dart' as app;

import 'helpers.dart';

const _digits = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
];

/// Sends 1-4 to the focused [field] and checks that no app shortcut took
/// them, so the platform's text input gets them.
Future<void> _expectDigitsReachField(
    WidgetTester tester, Finder field, String where) async {
  await tester.tap(field);
  await tester.pump(const Duration(milliseconds: 300));
  for (final key in _digits) {
    final handled = await tester.sendKeyEvent(key);
    await tester.pump();
    expect(handled, isFalse,
        reason: '${key.keyLabel} typed into $where was taken by a shortcut');
  }
  expect(field.hitTestable(), findsOneWidget,
      reason: 'typing digits into $where left the screen');
}

void main() {
  initIntegration();

  testWidgets('QA v1.18.2: keys in fields, Now Playing page, recs refresh',
      (tester) async {
    requireServer();
    app.main();
    await connectIfNeeded(tester);
    final h = handlerOf(tester);
    final c = container(tester);

    // Recommendations as the fresh profile starts.
    await openTab(tester, 'Home');
    await pumpUntilTrue(
        tester, () => !c.read(recommendationsProvider).isLoading,
        reason: 'recommendations to load',
        timeout: const Duration(seconds: 60));
    final startedEmpty =
        c.read(recommendationsProvider).valueOrNull is RecsEmptyNoHistory;

    // ── Digits in text fields ──
    await openTab(tester, 'Search');
    final search = find
        .descendant(
            of: find.byType(SearchScreen), matching: find.byType(TextField))
        .first;
    await pumpUntil(tester, search);
    await tester.enterText(search, 'Rock');
    await _expectDigitsReachField(tester, search, 'Search');
    expect(find.text('Rock'), findsWidgets, reason: 'the query is kept');

    await openTab(tester, 'Settings');
    await tapVisible(tester, find.text('Melodize Companion'));
    for (final title in ['Companion URL', 'API key']) {
      await tapVisible(tester, find.text(title));
      final field = find.byType(TextField).last;
      await pumpUntil(tester, field);
      await _expectDigitsReachField(tester, field, title);
      await goBack(tester);
    }
    await goBack(tester);

    if (isDesktopPlatform) {
      // With no field focused the shortcuts still work.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.digit3), isTrue,
          reason: '3 switches to Search when no field has focus');
      await pumpFor(tester, const Duration(milliseconds: 600));
      expect(search.hitTestable(), findsOneWidget, reason: 'on Search');
    }

    // ── Now Playing reopens on the player ──
    await searchSong(tester, 'Electro 1', 'Electro 1');
    final first = songTile(tester, 'Electro 1');
    await searchSong(tester, 'Electro 2', 'Electro 2');
    final second = songTile(tester, 'Electro 2');
    await h.loadQueue([first, second]);
    // Over a second of playback: that puts the song in play history.
    await pumpUntilTrue(
        tester,
        () =>
            h.player.playing &&
            h.player.processingState == ProcessingState.ready &&
            h.player.position > const Duration(milliseconds: 1500),
        reason: 'Electro 1 playing',
        timeout: const Duration(seconds: 30));

    await openNowPlaying(tester);
    final queueButton = find.text('Queue');
    expect(queueButton.hitTestable(), findsOneWidget);
    await tester.tap(find.text('Lyrics').hitTestable());
    await pumpFor(tester, const Duration(milliseconds: 800));
    expect(queueButton.hitTestable(), findsNothing,
        reason: 'the lyrics page is showing');
    await tester.binding.handlePopRoute();
    await pumpFor(tester, const Duration(milliseconds: 800));
    expect(find.text('Now Playing').hitTestable(), findsNothing,
        reason: 'Back closes Now Playing');

    await h.skipToNext();
    await pumpUntilTrue(tester, () => h.currentSong?.id == second.id,
        reason: 'the next song');
    await openNowPlaying(tester);
    expect(queueButton.hitTestable(), findsOneWidget,
        reason: 'Now Playing reopens on the player, not the old lyrics page');
    await tester.binding.handlePopRoute();
    await pumpFor(tester, const Duration(milliseconds: 800));
    await pauseIfPlaying(tester);

    // ── Recommendations after the first play ──
    if (startedEmpty) {
      await openTab(tester, 'Home');
      await pumpUntilTrue(
          tester,
          () {
            final s = c.read(recommendationsProvider);
            return !s.isLoading && s.valueOrNull is! RecsEmptyNoHistory;
          },
          reason: 'recommendations to leave "Play a few songs" after a play',
          timeout: const Duration(seconds: 60));
      await pumpFor(tester, const Duration(seconds: 1));
      expect(find.textContaining('Play a few songs'), findsNothing);
      // ignore: avoid_print
      print('recommendations after one play: '
          '${c.read(recommendationsProvider).valueOrNull.runtimeType}');
    } else {
      // ignore: avoid_print
      print('SKIPPED recs check: the test server already has plays, so the '
          'profile never started empty '
          '(${c.read(recommendationsProvider).valueOrNull.runtimeType})');
    }
  });
}
