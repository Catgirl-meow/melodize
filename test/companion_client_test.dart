import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:melodize/core/api/navidrome_client.dart';

/// A stand-in for melodize-companion's routing: `/health` is public, every
/// `/api/` route checks the key first. With [proxyErrorPages] it behaves
/// like a WAF in front of it (BunkerWeb): error bodies are replaced by an
/// HTML page and only the status code survives.
void main() {
  late HttpServer server;
  late String base;
  final seenKeys = <String?>[];
  const key = 'right-key';
  var proxyErrorPages = false;
  // The version /health reports: 1.4.0 has /api/key-check, 1.3.0 doesn't.
  var version = '1.4.0';
  // A proxy that routes /health to the companion but has no route for
  // /api/: it answers 404 itself, before the companion sees the key.
  var apiUnrouted = false;

  setUp(() async {
    seenKeys.clear();
    proxyErrorPages = false;
    version = '1.4.0';
    apiUnrouted = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((req) async {
      final path = req.uri.path;
      int status = 200;
      Object? body;
      String? location;
      if (path == '/health') {
        body = {'status': 'ok', 'version': version};
      } else if (path == '/redirect/health') {
        status = 302;
        location = '/elsewhere';
      } else if (path == '/elsewhere') {
        seenKeys.add(req.headers.value('x-api-key'));
        body = {'status': 'ok'};
      } else if (apiUnrouted && path.startsWith('/api/')) {
        status = 404;
      } else if (req.headers.value('x-api-key') != key) {
        status = 403;
        body = {'error': 'invalid or missing API key'};
      } else if (path == '/api/key-check' && version != '1.3.0') {
        body = {'status': 'ok', 'version': version};
      } else if (path.startsWith('/api/songs/download/')) {
        status = 404;
        body = {'error': 'job not found'};
      } else {
        status = 404;
      }
      final res = req.response..statusCode = status;
      if (location != null) res.headers.set('location', location);
      if (proxyErrorPages && status >= 400) {
        res
          ..headers.contentType = ContentType.html
          ..write('<html><body>$status error</body></html>');
      } else if (body != null) {
        res
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(body));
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

  test('behind a proxy that replaces error pages, the status decides',
      () async {
    proxyErrorPages = true;
    expect(await CompanionClient(baseUrl: base, apiKey: key).checkHealth(),
        isTrue);
    expect(await CompanionClient(baseUrl: base, apiKey: 'wrong').checkHealth(),
        isFalse);
  });

  test('a proxy answering 404 for unrouted /api/ is not connected', () async {
    apiUnrouted = true;
    expect(await CompanionClient(baseUrl: base, apiKey: key).checkHealth(),
        isFalse);
    proxyErrorPages = true;
    expect(await CompanionClient(baseUrl: base, apiKey: key).checkHealth(),
        isFalse);
  });

  test('a companion older than 1.4.0 is checked with the job probe', () async {
    version = '1.3.0';
    expect(await CompanionClient(baseUrl: base, apiKey: key).checkHealth(),
        isTrue);
    expect(await CompanionClient(baseUrl: base, apiKey: 'wrong').checkHealth(),
        isFalse);
    proxyErrorPages = true;
    expect(await CompanionClient(baseUrl: base, apiKey: key).checkHealth(),
        isTrue);
  });

  test('hasKeyCheckRoute reads the version', () {
    expect(CompanionClient.hasKeyCheckRoute('1.4.0'), isTrue);
    expect(CompanionClient.hasKeyCheckRoute('1.10.2'), isTrue);
    expect(CompanionClient.hasKeyCheckRoute('2.0'), isTrue);
    expect(CompanionClient.hasKeyCheckRoute('1.3.0'), isFalse);
    expect(CompanionClient.hasKeyCheckRoute(null), isFalse);
    expect(CompanionClient.hasKeyCheckRoute('dev'), isFalse);
  });

  test('a redirect is not followed and gets no key', () async {
    final client = CompanionClient(baseUrl: '$base/redirect', apiKey: key);
    expect(await client.checkHealth(), isFalse);
    expect(seenKeys, isEmpty);
  });
}
