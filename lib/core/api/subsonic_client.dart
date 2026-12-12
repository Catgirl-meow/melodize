import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import '../downloads/download_files.dart';
import '../models/song.dart';
import '../models/album.dart';
import '../models/artist.dart';
import '../models/artist_info.dart';
import '../models/playlist.dart';
import '../models/search_results.dart';

enum ServerReachability {
  reachable,
  offline,       // device has no network
  unreachable,   // DNS / connection refused / timeout
  tlsError,      // certificate / handshake failure
  unauthorized,  // HTTP 401
  forbidden,     // HTTP 403
  serverError,   // HTTP 5xx
}

class SubsonicConfig {
  final String serverUrl;
  final String username;
  final String password;

  const SubsonicConfig({
    required this.serverUrl,
    required this.username,
    required this.password,
  });
}

class SubsonicClient {
  final SubsonicConfig config;
  late final Dio _dio;
  late final String _baseUrl;

  static const _clientName = 'melodize';
  static const _apiVersion = '1.16.1';

  SubsonicClient(this.config, {Dio? dio}) {
    _baseUrl = config.serverUrl.replaceAll(RegExp(r'/+$'), '');
    _dio = dio ??
        Dio(BaseOptions(
          baseUrl: _baseUrl,
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 30),
        ));
  }

  // --- Auth ---
  Map<String, String> _authParams() {
    final salt = DateTime.now().millisecondsSinceEpoch.toString();
    final token = md5.convert(utf8.encode(config.password + salt)).toString();
    return {
      'u': config.username,
      't': token,
      's': salt,
      'v': _apiVersion,
      'c': _clientName,
      'f': 'json',
    };
  }

  // Fixed-salt auth params for cover art URLs so cache keys are deterministic.
  Map<String, String> _stableAuthParams() {
    const salt = 'melodize';
    final token = md5.convert(utf8.encode(config.password + salt)).toString();
    return {
      'u': config.username,
      't': token,
      's': salt,
      'v': _apiVersion,
      'c': _clientName,
      'f': 'json',
    };
  }

  Future<Map<String, dynamic>> _get(
    String endpoint, [
    Map<String, dynamic>? params,
  ]) async {
    final queryParams = <String, dynamic>{
      ..._authParams(),
      ...?params,
    };
    final response = await _dio.get(
      '/rest/$endpoint',
      queryParameters: queryParams,
    );
    Object? data = response.data;
    if (data is String) {
      try {
        data = jsonDecode(data);
      } on FormatException {
        data = null;
      }
    }
    final subsonic = data is Map ? data['subsonic-response'] : null;
    if (subsonic is! Map<String, dynamic>) {
      // A reverse proxy login page, a wrong URL, etc. Say so instead of
      // failing with a cast error.
      throw const FormatException(
          'The server did not return a Subsonic response — check the address');
    }
    if (subsonic['status'] != 'ok') {
      throw Exception(
          'Subsonic error: ${subsonic['error']?['message'] ?? 'Unknown'}');
    }
    return subsonic;
  }

  // --- Songs ---
  Future<List<Song>> getAllSongs() async {
    final List<Song> allSongs = [];
    int offset = 0;
    const size = 500;
    while (true) {
      final resp = await _get('search3', {
        'query': '',
        'songCount': size,
        'songOffset': offset,
        'albumCount': 0,
        'artistCount': 0,
      });
      final songs = (resp['searchResult3']?['song'] as List? ?? [])
          .map((s) => Song.fromSubsonicJson(s as Map<String, dynamic>))
          .toList();
      allSongs.addAll(songs);
      if (songs.length < size) break;
      offset += size;
    }
    return allSongs;
  }

  Future<List<Song>> getRandomSongs({int count = 20}) async {
    final resp = await _get('getRandomSongs', {'size': count});
    final songs = resp['randomSongs']?['song'] as List? ?? [];
    return songs
        .map((s) => Song.fromSubsonicJson(s as Map<String, dynamic>))
        .toList();
  }

  Future<List<Song>> getAlbumSongs(String albumId) async {
    final resp = await _get('getAlbum', {'id': albumId});
    final songs = resp['album']?['song'] as List? ?? [];
    return songs
        .map((s) => Song.fromSubsonicJson(s as Map<String, dynamic>))
        .toList();
  }

  Future<List<Song>> getPlaylistSongs(String playlistId) async {
    final resp = await _get('getPlaylist', {'id': playlistId});
    final songs = resp['playlist']?['entry'] as List? ?? [];
    return songs
        .map((s) => Song.fromSubsonicJson(s as Map<String, dynamic>))
        .toList();
  }

  Future<List<Song>> getSimilarSongs(String songId, {int count = 20}) async {
    final resp = await _get('getSimilarSongs', {'id': songId, 'count': count});
    final songs = resp['similarSongs']?['song'] as List? ?? [];
    return songs
        .map((s) => Song.fromSubsonicJson(s as Map<String, dynamic>))
        .toList();
  }

  // --- Albums ---
  Future<List<Album>> getAlbums({
    String type = 'alphabeticalByName',
    int size = 100,
    int offset = 0,
  }) async {
    final resp = await _get('getAlbumList2', {
      'type': type,
      'size': size,
      'offset': offset,
    });
    final albums = resp['albumList2']?['album'] as List? ?? [];
    return albums
        .map((a) => Album.fromSubsonicJson(a as Map<String, dynamic>))
        .toList();
  }

  Future<List<Album>> getNewestAlbums({int size = 20}) =>
      getAlbums(type: 'newest', size: size);

  Future<List<Album>> getRecentAlbums({int size = 20}) =>
      getAlbums(type: 'recent', size: size);

  Future<List<Album>> getArtistAlbums(String artistId) async {
    final resp = await _get('getArtist', {'id': artistId});
    final albums = resp['artist']?['album'] as List? ?? [];
    return albums
        .map((a) => Album.fromSubsonicJson(a as Map<String, dynamic>))
        .toList();
  }

  Future<List<Song>> getTopSongs(String artistName, {int count = 10}) async {
    final resp = await _get('getTopSongs', {'artist': artistName, 'count': count});
    final songs = resp['topSongs']?['song'] as List? ?? [];
    return songs
        .map((s) => Song.fromSubsonicJson(s as Map<String, dynamic>))
        .toList();
  }

  // --- Artists ---
  /// Biography, image and similar artists. [count] caps the similar list;
  /// [includeNotPresent] also returns similar artists missing from the
  /// library (without an id).
  Future<ArtistInfo> getArtistInfo2(
    String artistId, {
    int count = 20,
    bool includeNotPresent = true,
  }) async {
    final resp = await _get('getArtistInfo2', {
      'id': artistId,
      'count': count,
      'includeNotPresent': includeNotPresent,
    });
    final info = resp['artistInfo2'];
    if (info is! Map<String, dynamic>) return ArtistInfo.empty;
    return ArtistInfo.fromSubsonicJson(info);
  }

  Future<List<Artist>> getArtists() async {
    final resp = await _get('getArtists');
    final indices = resp['artists']?['index'] as List? ?? [];
    final artists = <Artist>[];
    for (final index in indices) {
      final artistList = index['artist'] as List? ?? [];
      artists.addAll(artistList.map(
          (a) => Artist.fromSubsonicJson(a as Map<String, dynamic>)));
    }
    return artists;
  }

  // --- Playlists ---
  Future<List<Playlist>> getPlaylists() async {
    final resp = await _get('getPlaylists');
    final playlists = resp['playlists']?['playlist'] as List? ?? [];
    return playlists
        .map((p) => Playlist.fromSubsonicJson(p as Map<String, dynamic>))
        .toList();
  }

  /// One playlist's details (name, owner, counts) without its songs.
  Future<Playlist> getPlaylist(String playlistId) async {
    final resp = await _get('getPlaylist', {'id': playlistId});
    final json = resp['playlist'];
    if (json is! Map<String, dynamic>) {
      throw const FormatException('The server sent no playlist');
    }
    return Playlist.fromSubsonicJson(json);
  }

  /// Creates a playlist holding [songIds] in order and returns it.
  Future<Playlist> createPlaylist(String name,
      {List<String> songIds = const []}) async {
    final resp = await _get('createPlaylist', {
      'name': name,
      if (songIds.isNotEmpty) 'songId': songIds,
    });
    final json = resp['playlist'];
    // Subsonic 1.14+ returns the new playlist; older servers return nothing,
    // so look it up by name (newest first) rather than guessing.
    if (json is Map<String, dynamic>) return Playlist.fromSubsonicJson(json);
    final all = await getPlaylists();
    final matches = all.where((p) => p.name == name).toList()
      ..sort((a, b) => b.changed.compareTo(a.changed));
    if (matches.isEmpty) {
      throw StateError('The server did not return the new playlist');
    }
    return matches.first;
  }

  /// Replaces the whole song list of an existing playlist (used to reorder).
  /// `createPlaylist` with a `playlistId` overwrites the songs in one
  /// request; `updatePlaylist` can only append and remove.
  Future<void> replacePlaylistSongs(
      String playlistId, List<String> songIds) async {
    await _get('createPlaylist', {
      'playlistId': playlistId,
      if (songIds.isNotEmpty) 'songId': songIds,
    });
  }

  /// Renames, describes, appends to or removes from a playlist. Indices in
  /// [removeIndices] refer to the playlist as it is on the server before
  /// this call.
  Future<void> updatePlaylist(
    String playlistId, {
    String? name,
    String? comment,
    List<String> addSongIds = const [],
    List<int> removeIndices = const [],
  }) async {
    await _get('updatePlaylist', {
      'playlistId': playlistId,
      if (name != null) 'name': name,
      if (comment != null) 'comment': comment,
      if (addSongIds.isNotEmpty) 'songIdToAdd': addSongIds,
      if (removeIndices.isNotEmpty) 'songIndexToRemove': removeIndices,
    });
  }

  Future<void> deletePlaylist(String playlistId) =>
      _get('deletePlaylist', {'id': playlistId});

  // --- Search ---
  Future<SearchResults> search(String query, {int songCount = 30}) async {
    final resp = await _get('search3', {
      'query': query,
      'songCount': songCount,
      'albumCount': 10,
      'artistCount': 5,
    });
    final result = resp['searchResult3'] as Map<String, dynamic>? ?? {};
    return SearchResults(
      songs: (result['song'] as List? ?? [])
          .map((s) => Song.fromSubsonicJson(s as Map<String, dynamic>))
          .toList(),
      albums: (result['album'] as List? ?? [])
          .map((a) => Album.fromSubsonicJson(a as Map<String, dynamic>))
          .toList(),
      artists: (result['artist'] as List? ?? [])
          .map((a) => Artist.fromSubsonicJson(a as Map<String, dynamic>))
          .toList(),
    );
  }

  // --- URLs ---
  // quality: 'lossless' → format=raw, '320'/'192'/'128' → maxBitRate=X
  String streamUrl(String songId, {String quality = 'lossless'}) {
    final params = <String, String>{..._authParams(), 'id': songId};
    if (quality == 'lossless') {
      params['format'] = 'raw';
    } else {
      params['maxBitRate'] = quality;
    }
    return '$_baseUrl/rest/stream?${_encodeParams(params)}';
  }

  String downloadUrl(String songId) {
    final params = {..._authParams(), 'id': songId};
    return '$_baseUrl/rest/download?${_encodeParams(params)}';
  }

  // size=0 returns the original image at full resolution.
  String coverArtUrl(String coverArtId, {int size = 0}) {
    final params = <String, String>{
      ..._stableAuthParams(),
      'id': coverArtId,
    };
    if (size > 0) params['size'] = size.toString();
    return '$_baseUrl/rest/getCoverArt?${_encodeParams(params)}';
  }

  String _encodeParams(Map<String, String> params) => params.entries
      .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
      .join('&');

  // --- Downloads ---
  // quality: 'lossless' → /rest/download, other values → /rest/stream transcoded.
  /// Downloads [song] to `<basePath>.<ext>` and returns that final path.
  ///
  /// The extension comes from the response Content-Type (a transcoded stream
  /// is saved as `.mp3`/`.opus`, not under the original `.flac` suffix). Bytes
  /// go to a `.part` file that is renamed into place only after the transfer
  /// completes and is validated, so a failed or cancelled download never
  /// leaves a truncated file behind. Throws [DownloadContentException] when
  /// the server answers with an API error body instead of audio.
  Future<String> downloadSong(
    Song song,
    String basePath, {
    String quality = 'lossless',
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final endpoint =
        quality == 'lossless' ? '/rest/download' : '/rest/stream';
    final params = <String, dynamic>{..._authParams(), 'id': song.id};
    if (quality != 'lossless') {
      params['maxBitRate'] = quality;
    }

    String? contentType;
    String? partPath;
    try {
      await _dio.download(
        endpoint,
        (Headers headers) {
          contentType = headers.value(Headers.contentTypeHeader);
          // /rest/download serves the original file, so its own suffix is
          // the truth (Navidrome labels .opus as the generic audio/ogg). A
          // transcode is named by what the server actually sent.
          final original = safeAudioExtension(song.suffix);
          final ext = quality == 'lossless' && original != null
              ? original
              : audioExtensionFor(contentType: contentType);
          final target = '$basePath.$ext';
          if (p.dirname(target) != p.dirname(basePath)) {
            throw DownloadContentException(
                'Refused to save outside the downloads folder: $target');
          }
          return partPath = partPathFor(target);
        },
        queryParameters: params,
        onReceiveProgress: onProgress,
        cancelToken: cancelToken,
        deleteOnError: true,
      );
      final part = File(partPath!);
      if (isSubsonicErrorContentType(contentType)) {
        final body = await part.readAsString().catchError((_) => '');
        throw DownloadContentException(
            'Server refused the download: ${subsonicErrorMessage(body)}');
      }
      if (await part.length() == 0) {
        throw const DownloadContentException('Server sent an empty file');
      }
      final finalPath = partPath!.substring(0, partPath!.length - 5);
      await part.rename(finalPath);
      return finalPath;
    } catch (_) {
      if (partPath != null) {
        final part = File(partPath!);
        if (await part.exists()) await part.delete().catchError((_) => part);
      }
      rethrow;
    }
  }

  /// Saves the cover art [coverArtId] to [destPath] (atomically, via a
  /// `.part` file). Throws when the server does not return an image.
  Future<void> downloadCoverArt(
    String coverArtId,
    String destPath, {
    int size = downloadCoverSize,
    CancelToken? cancelToken,
  }) async {
    final params = <String, dynamic>{..._authParams(), 'id': coverArtId};
    if (size > 0) params['size'] = size;
    final resp = await _dio.get<List<int>>(
      '/rest/getCoverArt',
      queryParameters: params,
      cancelToken: cancelToken,
      options: Options(responseType: ResponseType.bytes),
    );
    final type = resp.headers.value(Headers.contentTypeHeader);
    final bytes = resp.data ?? const <int>[];
    if (isSubsonicErrorContentType(type)) {
      throw DownloadContentException('Cover art unavailable: '
          '${subsonicErrorMessage(utf8.decode(bytes, allowMalformed: true))}');
    }
    if (bytes.isEmpty) {
      throw const DownloadContentException('Server sent an empty cover image');
    }
    final part = File(partPathFor(destPath));
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(destPath);
  }

  // --- Likes (Subsonic star) ---
  /// Stars [songId] on the server, which Melodize shows as "liked". Throws on
  /// failure so the caller can undo its optimistic heart.
  Future<void> star(String songId) => _get('star', {'id': songId});

  Future<void> unstar(String songId) => _get('unstar', {'id': songId});

  /// Every song the user starred, from any client.
  Future<List<Song>> getStarredSongs() async {
    final resp = await _get('getStarred2');
    return (resp['starred2']?['song'] as List? ?? [])
        .map((s) => Song.fromSubsonicJson(s as Map<String, dynamic>))
        .toList();
  }

  // --- Scrobble ---
  Future<void> scrobble(String songId, {bool submission = true}) async {
    try {
      await _dio.get(
        '/rest/scrobble',
        queryParameters: {
          ..._authParams(),
          'id': songId,
          'submission': submission.toString(),
        },
        options: Options(receiveTimeout: const Duration(seconds: 5)),
      );
    } catch (_) {
      // Scrobble failures are non-fatal
    }
  }

  // --- Library scan ---
  Future<void> startScan() async {
    try {
      await _get('startScan');
    } catch (_) {
      // Non-fatal — Navidrome will do a scheduled scan anyway
    }
  }

  // Whether a library scan is running. False when the status can't be read.
  Future<bool> isScanning() async {
    try {
      final resp = await _get('getScanStatus');
      return resp['scanStatus']?['scanning'] == true;
    } catch (_) {
      return false;
    }
  }

  // --- Ping ---
  Future<bool> ping() async {
    try {
      await _get('ping');
      return true;
    } catch (_) {
      return false;
    }
  }

  // Pings the server and returns null on success, or a message saying what
  // went wrong (bad credentials, not a Subsonic server, unreachable, TLS...).
  Future<String?> checkConnection() async {
    try {
      await _get('ping');
      return null;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 401 || status == 403) return 'Wrong username or password';
      if (status == 404) {
        return 'No Subsonic API at this URL — check the address';
      }
      if (status != null) return 'Server returned HTTP $status';
      if (e.error is HandshakeException || e.error is TlsException) {
        return 'Secure connection failed — check the certificate or use http://';
      }
      return 'Could not reach the server';
    } on FormatException {
      return 'No Subsonic API at this URL — check the address';
    } catch (e) {
      // _get throws "Subsonic error: <server message>" for API-level errors
      // such as a wrong password (HTTP 200 with status "failed").
      final msg = e.toString().replaceFirst('Exception: ', '');
      return msg.replaceFirst('Subsonic error: ', '');
    }
  }

  Future<ServerReachability> pingDetailed() async {
    try {
      await _get('ping');
      return ServerReachability.reachable;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 401) return ServerReachability.unauthorized;
      if (status == 403) return ServerReachability.forbidden;
      if (status != null && status >= 500) return ServerReachability.serverError;
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout) {
        return ServerReachability.unreachable;
      }
      if (e.error is HandshakeException || e.error is TlsException) {
        return ServerReachability.tlsError;
      }
      return ServerReachability.unreachable;
    } catch (_) {
      return ServerReachability.unreachable;
    }
  }
}
