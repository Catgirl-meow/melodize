import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/album.dart';
import '../../core/models/song.dart';
import '../../core/errors/app_errors.dart';
import '../../core/providers.dart';
import 'snack.dart';

/// Queues a local-storage download for [song].
Future<void> startLocalDownload(WidgetRef ref, Song song) =>
    ref.read(downloadNotifierProvider.notifier).download(song);

/// Queues [songs] for download and tells the user how many were queued.
Future<void> downloadSongs(
    BuildContext context, WidgetRef ref, List<Song> songs) async {
  if (songs.isEmpty) return;
  final queued =
      await ref.read(downloadNotifierProvider.notifier).downloadBatch(songs);
  if (!context.mounted) return;
  if (queued == 0) {
    showStyledSnack(context, 'Already downloaded');
  } else if (queued < songs.length) {
    showStyledSnack(context,
        'Downloading $queued songs (${songs.length - queued} already saved)');
  } else {
    showStyledSnack(
        context, 'Downloading $queued song${queued == 1 ? '' : 's'}');
  }
}

/// Batch-downloads all songs in [album] to local storage.
Future<void> downloadAlbum(
    BuildContext context, WidgetRef ref, Album album) async {
  try {
    final songs = await ref.read(albumSongsProvider(album.id).future);
    if (!context.mounted) return;
    await downloadSongs(context, ref, songs);
  } catch (e) {
    if (context.mounted) {
      showStyledSnack(context, 'Failed to start download: $e', isError: true);
    }
  }
}

/// Shows the "Delete from server?" confirmation dialog.
///
/// The delete runs on the app's provider container and reports through the
/// shell's messenger, both taken before the dialog closes: the row that
/// opened it is removed from the list as soon as the delete starts, so its
/// own `ref` and `context` are gone before the server answers.
void confirmAndDeleteSong(BuildContext context, WidgetRef ref, Song song) {
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.of(context);
  final snackBottom = SnackInset.of(context) + kSnackGap;
  // Closing the dialog gives focus back to whatever had it; on Android a
  // search field would then pop the keyboard up again over the result.
  FocusManager.instance.primaryFocus?.unfocus();

  void snack(String message, {bool isError = false}) {
    if (!messenger.mounted) return;
    showStyledSnack(messenger.context, message,
        isError: isError, messenger: messenger, bottomOffset: snackBottom);
  }

  showDialog(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Delete from server?'),
      content: Text(
        '"${song.title}" will be permanently deleted from the server. '
        'This cannot be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () async {
            Navigator.pop(dialogContext);
            try {
              await deleteSongFromServer(container, song);
              snack('"${song.title}" deleted');
            } catch (e) {
              final message =
                  'Couldn\'t delete "${song.title}": ${describeError(e)}';
              debugPrint('[Delete] $message');
              snack(message, isError: true);
            }
          },
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(dialogContext).colorScheme.error,
          ),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
}
