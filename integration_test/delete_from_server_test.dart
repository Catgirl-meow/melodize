// Delete from server, end to end: the app, the throwaway Navidrome and a real
// companion that shares its music folder and database
// (scripts/test-companion.sh). The test companion answers by song:
//
// - "Deletable 1" after a 2 s delay (a slow server): the Library row is gone
//   long before the answer, and the delete must still finish, say so, and
//   rescan + purge Navidrome.
// - "Deletable 2" with HTTP 403 and the companion's JSON error: the app must
//   say why, keep the song, and log it.
// - "Deletable 3" normally, from the album page, which must stop listing it.
//
// Needs --dart-define=COMPANION_URL=... and COMPANION_KEY=...; skipped
// without them. Run `scripts/test-navidrome.sh reset` afterwards to get the
// deleted files back.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/errors/app_log.dart';
import 'package:melodize/core/providers.dart';
import 'package:melodize/features/library/library_screen.dart';
import 'package:melodize/main.dart' as app;

import 'helpers.dart';

const _companionUrl = String.fromEnvironment('COMPANION_URL');
const _companionKey = String.fromEnvironment('COMPANION_KEY');

bool _logged(String text) => AppLog.entries.any((e) => e.message.contains(text));

Future<void> _confirmDelete(WidgetTester tester, String title) async {
  await openSongOptions(tester, title);
  await tapVisible(tester, find.text('Delete from server'));
  await pumpUntil(tester, find.text('Delete from server?'));
  await tester.tap(find.descendant(
      of: find.byType(AlertDialog), matching: find.text('Delete')));
  await tester.pump();
}

void main() {
  initIntegration();

  testWidgets('delete from server: slow, refused, and from an album',
      (tester) async {
    requireServer();
    if (_companionUrl.isEmpty) {
      markTestSkipped('no COMPANION_URL (scripts/test-companion.sh)');
      return;
    }
    app.main();
    await connectIfNeeded(tester);
    final c = container(tester);
    final prefs = c.read(preferencesNotifierProvider);
    await c.read(preferencesNotifierProvider.notifier).update(prefs.copyWith(
        companionUrl: _companionUrl, companionApiKey: _companionKey));
    await pumpUntilTrue(tester, () => c.read(canDeleteFromServerProvider),
        reason: 'the companion to be reachable with the key');

    // ── 1. Slow delete of the only song shown in Library → Songs ──
    await openLibraryView(tester, 'songs');
    if (!libraryIsWide()) {
      await tapVisible(tester, find.byTooltip('Search your library'));
    }
    final field = find.descendant(
        of: find.byType(LibraryScreen), matching: find.byType(TextField));
    await pumpUntil(tester, field);
    await tester.enterText(field.first, 'Deletable 1');
    await pumpUntil(tester, songRow('Deletable 1'));
    await _confirmDelete(tester, 'Deletable 1');
    await pumpFor(tester, const Duration(milliseconds: 500));
    // Closing the dialog must not hand focus back to the filter field (on
    // Android that reopened the keyboard over the result).
    expect(FocusManager.instance.primaryFocus?.context?.widget,
        isNot(isA<EditableText>()),
        reason: 'a text field got focus back after the delete dialog');
    expect(songRow('Deletable 1'), findsNothing,
        reason: 'the row hides while the delete runs');
    await pumpUntil(tester, find.text('"Deletable 1" deleted'),
        timeout: const Duration(seconds: 20));
    // The rescan + purge after it (Navidrome scans take a few seconds).
    await pumpUntilTrue(
        tester, () => _logged('[Delete] Navidrome purged "Deletable 1"'),
        timeout: const Duration(seconds: 120),
        reason: 'Navidrome to drop "Deletable 1" from its missing files');

    // ── 2. A refused delete from the album page ──
    // The filter applies to Albums too. Set the text directly: enterText
    // into a field that holds a query doesn't reach it in the harness.
    tester.widget<TextField>(field.first).controller!.text = '';
    await tester.pump();
    await openLibraryView(tester, 'albums');
    await tapVisible(tester, find.text('Disposable Album'));
    await pumpUntil(tester, songRow('Deletable 2'));
    expect(songRow('Deletable 1'), findsNothing,
        reason: 'the album no longer lists the deleted song');
    await _confirmDelete(tester, 'Deletable 2');
    await pumpUntil(tester, find.textContaining('path outside music directory'),
        timeout: const Duration(seconds: 20));
    expect(
        find.textContaining('Couldn\'t delete "Deletable 2": Access denied '
            '(HTTP 403)'),
        findsOneWidget);
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(songRow('Deletable 2'), findsOneWidget,
        reason: 'a refused delete keeps the song');
    expect(_logged('[Delete] Deleting "Deletable 2"'), isTrue,
        reason: 'the failure is in Logs');

    // ── 3. A normal delete from the album page ──
    await _confirmDelete(tester, 'Deletable 3');
    await pumpUntil(tester, find.text('"Deletable 3" deleted'),
        timeout: const Duration(seconds: 20));
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(songRow('Deletable 3'), findsNothing,
        reason: 'the album page drops the deleted song');
    expect(songRow('Deletable 2'), findsOneWidget);
    await pumpUntilTrue(
        tester, () => _logged('[Delete] Navidrome purged "Deletable 3"'),
        timeout: const Duration(seconds: 120),
        reason: 'Navidrome to drop "Deletable 3" from its missing files');
    expect(_logged('still lists it'), isFalse,
        reason: 'no cleanup failure was reported');
  });
}
