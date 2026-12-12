import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/api/navidrome_client.dart';

/// A stand-in for melodize-companion's routing: `/health` is public, every
/// `/api/` route checks the key first.
void main() {
  late HttpServer server;
  late String base;
  final seenKeys = <String?>[];
  const key = 'right-key';

  setUp(() async {
    seenKeys.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((req) async {
      final res = req.response..headers.contentType = ContentType.json;
      final path = req.uri.path;
      if (path == '/health') {
        res.write(jsonEncode({'status': 'ok', 'version': '1.3.0'}));
      } else if (path == '/redirect/health') {
        res
          ..statusCode = 302
          ..headers.set('location', '/elsewhere');
      } else if (path == '/elsewhere') {
        seenKeys.add(req.headers.value('x-api-key'));
        res.write(jsonEncode({'status': 'ok'}));
      } else if (req.headers.value('x-api-key') != key) {
        res
          ..statusCode = 403
          ..write(jsonEncode({'error': 'invalid or missing API key'}));
      } else if (path.startsWith('/api/songs/download/')) {
        res
          ..statusCode = 404
          ..write(jsonEncode({'error': 'job not found'}));
      } else {
        res.statusCode = 404;
      }
      await res.close();
    });
  });

  tearDown(() => server.close(force: true));

  test('the right key is healthy', () async {
    expect(await CompanionClient(baseUrl: base, apiKey: key).checkHealth(),
        isTrue);
  });

  test('a wrong key is not healthy, though /health answers', () async {
    expect(await CompanionClient(baseUrl: base, apiKey: 'wrong').checkHealth(),
        isFalse);
  });

  test('a redirect is not followed and gets no key', () async {
    final client = CompanionClient(baseUrl: '$base/redirect', apiKey: key);
    expect(await client.checkHealth(), isFalse);
    expect(seenKeys, isEmpty);
  });
}
