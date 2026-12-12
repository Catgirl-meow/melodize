import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/album.dart';
import '../../core/providers.dart';
import '../../shared/widgets/error_notice.dart';
import '../../shared/utils/song_actions.dart';
import '../../shared/widgets/play_button_group.dart';
import '../../shared/widgets/detail_header.dart';
import '../../shared/widgets/song_tile.dart';
import '../playlists/add_to_playlist_sheet.dart';
import '../player/page_mini_player.dart';

class AlbumDetailScreen extends ConsumerWidget {
  final Album album;
  const AlbumDetailScreen({super.key, required this.album});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songsAsync = ref.watch(albumSongsProvider(album.id));
    final songs = songsAsync.valueOrNull;

    return Scaffold(
      bottomNavigationBar: const PageMiniPlayer(),
      body: CustomScrollView(
        slivers: [
          DetailHeader(
            title: album.name,
            subtitle: album.year != null
                ? '${album.artist} · ${album.year}'
                : album.artist,
            coverArtId: album.coverArt,
            actions: [
              IconButton(
                key: const Key('album-add-to-playlist'),
                tooltip: 'Add album to playlist',
                icon: const Icon(Icons.playlist_add_rounded),
                onPressed: songs == null || songs.isEmpty
                    ? null
                    : () => showAddToPlaylistSheet(context, ref, songs),
              ),
            ],
          ),
          // The same button group as playlist and collection pages. Play and
          // Shuffle stay on the page (its mini player shows what started).
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: PlayButtonGroup(
                onPlay: songs == null || songs.isEmpty
                    ? null
                    : () async => ref
                        .read(audioHandlerNotifierProvider)
                        ?.loadQueue(songs),
                actions: [
                  GroupAction(
                    icon: Icons.shuffle_rounded,
                    tooltip: 'Shuffle',
                    onTap: songs == null || songs.isEmpty
                        ? null
                        : () async => ref
                            .read(audioHandlerNotifierProvider)
                            ?.shuffleAndPlay(songs),
                  ),
                  GroupAction(
                    icon: Icons.download_rounded,
                    tooltip: 'Download album',
                    background: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHigh,
                    foreground: Theme.of(context)
                        .colorScheme
                        .onSurfaceVariant,
                    onTap: () => downloadAlbum(context, ref, album),
                  ),
                ],
              ),
            ),
          ),
          // Songs
          songsAsync.when(
            loading: () => const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => SliverToBoxAdapter(
              child: ErrorNotice(
                title: "Couldn't load this album's songs",
                error: e,
                onRetry: () => ref.invalidate(albumSongsProvider(album.id)),
              ),
            ),
            data: (songs) => SliverList(
              delegate: SliverChildBuilderDelegate(
                (_, i) => SongTile(
                  song: songs[i],
                  onTap: () {
                    ref
                        .read(audioHandlerNotifierProvider)
                        ?.loadQueue(songs, startIndex: i);
                  },
                  leading: _TrackNumber(songs[i].track),
                ),
                childCount: songs.length,
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 16),
          ),
        ],
      ),
    );
  }
}

/// Track number in the cover slot: every row on an album page has the same
/// cover, so the number is the useful part.
class _TrackNumber extends StatelessWidget {
  final int? track;
  const _TrackNumber(this.track);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 48,
      height: 48,
      child: Center(
        child: Text(
          track?.toString() ?? '–',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
        ),
      ),
    );
  }
}
