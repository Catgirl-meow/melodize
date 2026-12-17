// Adding Deezer tracks to the server: the job is followed by the app, not by
// the widget that started it, so leaving the page can't strand it, and a
// failed job is kept (with its reason) for the "Waiting to be added" row.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/api/navidrome_client.dart';
import 'package:melodize/core/api/subsonic_client.dart';
import 'package:melodize/core/downloads/server_imports.dart';
import 'package:melodize/core/models/app_preferences.dart';
import 'package:melodize/core/providers.dart';

class _FakeCompanion extends CompanionClient {
  final List<Map<String, dynamic>> answers;
  final started = <String>[];
  var polls = 0;
  _FakeCompanion(this.answers) : super(baseUrl: 'http://c.test', apiKey: 'k');

  @override
  Future<String> startDownload(String url, {String? deezerArl}) async {
    started.add(url);
    return 'job-1';
  }

  @override
  Future<Map<String, dynamic>> getDownloadStatus(String jobId) async =>
      answers[(polls++).clamp(0, answers.length - 1)];
}

class _FakeNavidrome extends SubsonicClient {
  final calls = <String>[];
  var scanning = 2;
  _FakeNavidrome()
      : super(const SubsonicConfig(
            serverUrl: 'http://127.0.0.1:9', username: 'u', password: 'p'));

  @override
  Future<void> startScan() async => calls.add('startScan');

  @override
  Future<bool> isScanning() async => scanning-- > 0;
}

const _fast = (
  firstPoll: Duration.zero,
  pollEvery: Duration.zero,
  scanPoll: Duration.zero,
);

void main() {
  group('followServerImport', () {
    test('a finished job scans, waits the scan out, then reports indexed',
        () async {
      final nd = _FakeNavidrome();
      var indexed = false;
      final error = await followServerImport(
        companion: _FakeCompanion([
          {'status': 'running'},
          {'status': 'done'},
        ]),
        jobId: 'job-1',
        subsonic: nd,
        onIndexed: () async => indexed = nd.scanning < 0,
        firstPoll: _fast.firstPoll,
        pollEvery: _fast.pollEvery,
        scanPoll: _fast.scanPoll,
      );
      expect(error, isNull);
      expect(nd.calls, ['startScan']);
      expect(indexed, isTrue, reason: 'indexed only after the scan ended');
    });

    test('a failed job returns its reason, in words', () async {
      final error = await followServerImport(
        companion: _FakeCompanion([
          {'status': 'error', 'error': 'Track is DRM protected'},
        ]),
        jobId: 'job-1',
        subsonic: null,
        onIndexed: () async => fail('not indexed'),
        firstPoll: _fast.firstPoll,
        pollEvery: _fast.pollEvery,
      );
      expect(error, 'Track is DRM-protected and cannot be downloaded');
    });

    test('a job that never ends times out with a reason', () async {
      final error = await followServerImport(
        companion: _FakeCompanion([
          {'status': 'running'},
        ]),
        jobId: 'job-1',
        subsonic: null,
        onIndexed: () async => fail('not indexed'),
        firstPoll: _fast.firstPoll,
        pollEvery: _fast.pollEvery,
        maxPolls: 3,
      );
      expect(error, contains('timed out'));
    });
  });

  group('serverImportsProvider', () {
    ProviderContainer container(CompanionClient companion) {
      final c = ProviderContainer(overrides: [
        companionClientProvider.overrideWithValue(companion),
        subsonicClientProvider.overrideWithValue(null),
        preferencesNotifierProvider.overrideWith((_) =>
            PreferencesNotifier.inMemory(const AppPreferences(
                companionUrl: 'http://c.test', companionApiKey: 'k'))),
      ]);
      addTearDown(c.dispose);
      return c;
    }

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    test('follows a job to the end with no widget alive and refreshes',
        () async {
      // Real timings: the first poll waits 3 s.
      final companion = _FakeCompanion([
        {'status': 'done'},
      ]);
      final c = container(companion);
      final notices = <String>[];
      c.listen<DownloadNotice?>(downloadNoticeProvider, (_, n) {
        if (n != null) notices.add(n.message);
      });
      await c.read(serverImportsProvider.notifier).start(4242);
      expect(companion.started.single, 'https://www.deezer.com/track/4242');
      expect(c.read(serverImportsProvider)[4242]?.isRunning, isTrue);

      await until(() => c.read(serverImportsProvider).isEmpty);
      expect(c.read(serverImportsProvider), isEmpty);
      expect(notices, contains('Added to Navidrome — refreshing library…'));
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('keeps a failed job with its reason', () async {
      final c = container(_FakeCompanion([
        {'status': 'error', 'error': 'no file was created'},
      ]));
      await c.read(serverImportsProvider.notifier).start(7);
      await until(() => !(c.read(serverImportsProvider)[7]?.isRunning ?? true));
      final job = c.read(serverImportsProvider)[7]!;
      expect(job.isRunning, isFalse);
      expect(job.error, contains('no file was produced'));

      c.read(serverImportsProvider.notifier).forget(7);
      expect(c.read(serverImportsProvider), isEmpty);
    }, timeout: const Timeout(Duration(seconds: 20)));
  });
}
