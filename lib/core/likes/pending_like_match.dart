import '../models/song.dart';
import '../recs/artist_credit.dart';
import '../utils/title_normalize.dart';

/// A liked Deezer track waiting to show up in the server library.
typedef PendingLikeKey = ({int deezerId, String title, String artist});

/// Pairs each pending like with the library song it became.
///
/// An exact match on normalized title + artist (the key the recommendations
/// use to skip owned tracks) wins. Otherwise the same normalized title with
/// an artist in common counts: the file the companion imports often credits
/// more artists than Deezer's track did ("Artist" → "Artist • Guest", or the
/// reverse), and an exact-only match left such a like waiting forever.
/// Pending likes with no library match are left out; when several library
/// songs match, the first one wins.
List<(PendingLikeKey, Song)> matchPendingLikes(
  Iterable<PendingLikeKey> pending,
  Iterable<Song> library,
) {
  final byKey = <String, Song>{};
  final byTitle = <String, List<Song>>{};
  for (final s in library) {
    if (s.isExternal) continue;
    byKey.putIfAbsent(keyFor(s.title, s.artist), () => s);
    (byTitle[normalize(s.title)] ??= []).add(s);
  }
  final out = <(PendingLikeKey, Song)>[];
  for (final p in pending) {
    final exact = byKey[keyFor(p.title, p.artist)];
    if (exact != null) {
      out.add((p, exact));
      continue;
    }
    final artists = creditedArtists(p.artist);
    for (final s in byTitle[normalize(p.title)] ?? const <Song>[]) {
      if (creditedArtists(s.artist).any(artists.contains)) {
        out.add((p, s));
        break;
      }
    }
  }
  return out;
}

/// The library song [title] by [artist] (a Deezer track) became, by the same
/// rules as [matchPendingLikes]; null when it isn't in [library].
Song? libraryMatchFor(String title, String artist, Iterable<Song> library) {
  final m = matchPendingLikes(
      [(deezerId: 0, title: title, artist: artist)], library);
  return m.isEmpty ? null : m.first.$2;
}

/// Every artist named in a credit, normalized: the whole credit, each
/// artist of a joined credit, and parts split on "," "&" "x" "vs".
Set<String> creditedArtists(String credit) => {
      for (final name in artistLookupNames(credit))
        if (normalize(name).isNotEmpty) normalize(name),
    };

/// The liked song ids after a library sync: the server's stars, with any
/// like/unlike still in flight applied on top so a sync that raced the
/// request can't flip the heart back.
Set<String> mergeLikes(
  Iterable<Song> library,
  Map<String, bool> inFlight,
) {
  final ids = <String>{
    for (final s in library)
      if (s.isStarred) s.id,
  };
  inFlight.forEach((id, liked) => liked ? ids.add(id) : ids.remove(id));
  return ids;
}
