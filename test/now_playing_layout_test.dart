// Now Playing keeps every control on screen and tappable in any window:
// phone portrait and landscape, short desktop windows, tiny ones. A short
// page used to clip the play button and push Queue / Lyrics / Sleep off
// screen. Any layout overflow also fails these tests by itself.
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/api/subsonic_client.dart';
import 'package:melodize/core/db/database.dart';
import 'package:melodize/core/models/song.dart';
import 'package:melodize/core/providers.dart';
import 'package:melodize/features/player/now_playing_screen.dart';

const _song = Song(
  id: 's1',
  title: 'Glasshouse Heart',
  artist: 'Nova Lyra',
  album: 'Glasshouse',
  duration: 215,
);

Future<void> _pump(WidgetTester tester, Size size,
    {EdgeInsets viewPadding = EdgeInsets.zero}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = FakeViewPadding(
    left: viewPadding.left,
    top: viewPadding.top,
    right: viewPadding.right,
    bottom: viewPadding.bottom,
  );
  addTearDown(tester.view.reset);
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);
  final controller = AnimationController(vsync: tester, value: 1);
  addTearDown(controller.dispose);

  await tester.pumpWidget(ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(db),
      isOnlineProvider.overrideWith((_) => Stream.value(true)),
      subsonicClientProvider.overrideWithValue(SubsonicClient(
          const SubsonicConfig(
              serverUrl: 'http://127.0.0.1:9', username: 'u', password: 'p'))),
      downloadedPathsProvider.overrideWithValue(const {}),
      currentSongStreamProvider.overrideWith((_) => Stream.value(_song)),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: NowPlayingScreen(controller: controller, onClose: () {}),
      ),
    ),
  ));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Every control is fully inside the window and the topmost widget at its
/// centre, so a tap reaches it.
void _expectControlsReachable(WidgetTester tester, Size size) {
  final window = Offset.zero & size;
  final controls = <String, Finder>{
    'Play': find.byTooltip('Play'),
    'Previous': find.byTooltip('Previous'),
    'Next': find.byTooltip('Next'),
    'Shuffle': find.byIcon(Icons.shuffle_rounded),
    'Repeat': find.byIcon(Icons.repeat_rounded),
    'Queue': find.text('Queue'),
    'Lyrics': find.text('Lyrics'),
    'Sleep': find.text('Sleep'),
  };
  for (final MapEntry(key: name, value: finder) in controls.entries) {
    expect(finder, findsOneWidget, reason: '$name exists');
    final rect = tester.getRect(finder);
    expect(
      window.contains(rect.topLeft) &&
          window.contains(rect.bottomRight - const Offset(0.5, 0.5)),
      isTrue,
      reason: '$name ($rect) is inside the ${size.width}x${size.height} '
          'window',
    );
    expect(finder.hitTestable(), findsOneWidget,
        reason: '$name can be tapped');
  }
}

double _artSide(WidgetTester tester) {
  final art = find.descendant(
      of: find.byType(NowPlayingScreen), matching: find.byType(ClipRRect));
  if (art.evaluate().isEmpty) return 0;
  return tester.getSize(art.first).width;
}

void main() {
  testWidgets('phone portrait keeps the large cover', (tester) async {
    const size = Size(412, 915);
    await _pump(tester, size,
        viewPadding: const EdgeInsets.only(top: 24, bottom: 48));
    _expectControlsReachable(tester, size);
    // 0.85 of the full size while paused (the cover shrinks when paused).
    expect(_artSide(tester), greaterThan(300));
  });

  testWidgets('phone landscape puts the cover beside the controls',
      (tester) async {
    const size = Size(915, 412);
    await _pump(tester, size,
        viewPadding: const EdgeInsets.only(top: 24, left: 48));
    _expectControlsReachable(tester, size);
    final art = tester.getRect(find
        .descendant(
            of: find.byType(NowPlayingScreen),
            matching: find.byType(ClipRRect))
        .first);
    expect(art.width, greaterThan(150));
    expect(art.right, lessThan(tester.getRect(find.byTooltip('Play')).left));
  });

  for (final size in const [
    Size(700, 500), // the reported short Linux window
    Size(1280, 600),
    Size(1920, 1080),
    Size(500, 700),
    Size(400, 600),
    Size(360, 420), // stacked and too low even for the controls
  ]) {
    testWidgets('${size.width.toInt()}x${size.height.toInt()} window',
        (tester) async {
      await _pump(tester, size);
      _expectControlsReachable(tester, size);
    });
  }
}
