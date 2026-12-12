// Deezer search is a separate service from the library server: a Navidrome
// outage must not hide Deezer's results. It used to: the Deezer filter showed
// the library server's HTTP 503 while Deezer was answering.
import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/api/subsonic_client.dart';
import 'package:melodize/core/db/database.dart';
import 'package:melodize/core/models/recommended_track.dart';
import 'package:melodize/core/models/search_results.dart';
import 'package:melodize/core/providers.dart';
import 'package:melodize/features/search/search_screen.dart';

const _deezerHit = RecommendedTrack(
  deezerId: 3135556,
  title: 'Harder, Better, Faster, Stronger',
  artist: 'Daft Punk',
  album: 'Discovery',
  durationSeconds: 224,
);

Future<void> _pump(
  WidgetTester tester, {
  required Future<SearchResults> Function() library,
  required Future<List<RecommendedTrack>> Function() deezer,
  bool online = true,
}) async {
  // Wide enough for every filter chip to be built.
  tester.view.physicalSize = const Size(1000, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);

  await tester.pumpWidget(ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(db),
      isOnlineProvider.overrideWith((_) => Stream.value(online)),
      subsonicClientProvider.overrideWithValue(SubsonicClient(
          const SubsonicConfig(
              serverUrl: 'http://127.0.0.1:9', username: 'u', password: 'p'))),
      downloadedPathsProvider.overrideWithValue(const {}),
      searchQueryProvider.overrideWith((_) => 'Daft Punk'),
      searchResultsProvider.overrideWith((_) => library()),
      deezerSearchProvider.overrideWith((_) => deezer()),
    ],
    child: const MaterialApp(home: SearchScreen()),
  ));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _selectFilter(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(ChoiceChip, label));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<SearchResults> _navidromeDown() async =>
    throw Exception('Navidrome answered HTTP 503');

void main() {
  testWidgets('the Deezer filter shows Deezer results while Navidrome is down',
      (tester) async {
    await _pump(tester,
        library: _navidromeDown, deezer: () async => const [_deezerHit]);
    await _selectFilter(tester, 'Deezer');

    expect(find.text(_deezerHit.title), findsOneWidget);
    expect(find.textContaining('503'), findsNothing);
    expect(find.textContaining('Could not search'), findsNothing);
  });

  testWidgets('All shows Deezer results and says the library failed',
      (tester) async {
    await _pump(tester,
        library: _navidromeDown, deezer: () async => const [_deezerHit]);

    expect(find.text(_deezerHit.title), findsOneWidget);
    expect(find.textContaining('Library results are unavailable'),
        findsOneWidget);
    expect(find.textContaining('503'), findsOneWidget);
  });

  testWidgets('the Library filter still reports the library failure',
      (tester) async {
    await _pump(tester,
        library: _navidromeDown, deezer: () async => const [_deezerHit]);
    await _selectFilter(tester, 'Library');

    expect(find.textContaining('Could not search'), findsOneWidget);
    expect(find.textContaining('503'), findsOneWidget);
    expect(find.text(_deezerHit.title), findsNothing);
  });

  testWidgets('both down: the library error is shown, not "no results"',
      (tester) async {
    await _pump(tester,
        library: _navidromeDown,
        deezer: () async => throw Exception('Deezer unreachable'));

    expect(find.textContaining('Could not search'), findsOneWidget);
    expect(find.textContaining('No results'), findsNothing);
  });

  testWidgets('Library filter with no hits says so while Deezer still loads',
      (tester) async {
    await _pump(tester,
        library: () async => SearchResults.empty(),
        // Never completes: Deezer is still loading.
        deezer: () => Completer<List<RecommendedTrack>>().future);
    await _selectFilter(tester, 'Library');

    expect(find.textContaining('No results for "Daft Punk"'), findsOneWidget);
  });
}
