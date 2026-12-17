import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import '../../core/models/song.dart';
import '../../core/models/lyrics_result.dart';
import '../../core/models/recommendations_state.dart';
import '../../core/downloads/local_cover_cache.dart';
import '../../core/errors/app_errors.dart';
import '../../core/providers.dart';
import '../../core/audio/shuffle_mode.dart';
import '../../core/utils/platform_info.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/utils/download_polling_mixin.dart';
import '../../shared/utils/rec_feedback.dart';
import '../../shared/widgets/like_button.dart';
import '../../shared/utils/snack.dart';
import '../../shared/utils/song_actions.dart';
import '../../shared/widgets/cover_art_image.dart';
import '../../shared/widgets/marquee_text.dart';
import '../../shared/widgets/rec_widgets.dart';
import 'queue_screen.dart';
import '../../core/utils/haptics.dart';
import '../../shared/theme/motion.dart';
import '../../shared/widgets/morph_button.dart';
import '../../shared/widgets/wavy_slider.dart';

// ---------------------------------------------------------------------------

class NowPlayingScreen extends ConsumerStatefulWidget {
  /// Drives the slide-up/down animation. 0.0 = off-screen, 1.0 = fully open.
  final AnimationController controller;
  final VoidCallback onClose;

  const NowPlayingScreen({
    super.key,
    required this.controller,
    required this.onClose,
  });

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen>
    with TickerProviderStateMixin {
  final _pageController = PageController();
  int _currentPage = 0;
  Timer? _sleepCountdown;
  // ValueNotifier isolates rebuilds to _BottomActions (sleep timer tick).
  final _sleepNotifier = ValueNotifier<Duration?>(null);
  // ValueNotifier isolates the drag-gesture disable to the wrapper only.
  final _sheetOpen = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onOpenChanged);
  }

  // The screen stays mounted while closed, so it used to reopen on the
  // lyrics page it was left on, by then showing another song's lyrics
  // (often still loading). It always opens on the player.
  // Watches the value, not the status: the shell closes with animateTo(0),
  // which ends as `completed`, never `dismissed`.
  void _onOpenChanged() {
    if (widget.controller.value > 0) return;
    if (_pageController.hasClients && _currentPage != 0) {
      _pageController.jumpToPage(0);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onOpenChanged);
    _pageController.dispose();
    _sleepCountdown?.cancel();
    _sleepNotifier.dispose();
    _sheetOpen.dispose();
    super.dispose();
  }

  void _onVerticalDragStart(DragStartDetails _) {
    if (_currentPage != 0 || _sheetOpen.value) return;
    // Stop any in-progress open/close animation so drag takes over immediately.
    widget.controller.stop();
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_currentPage != 0 || _sheetOpen.value) return;
    final screenH = MediaQuery.of(context).size.height;
    // Drag down (positive dy) decreases controller value toward 0 (off-screen).
    widget.controller.value -= details.delta.dy / screenH;
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_currentPage != 0 || _sheetOpen.value) return;
    final vel = details.velocity.pixelsPerSecond.dy;
    if (widget.controller.value < 0.5 || vel > 600) {
      widget.onClose();
    } else {
      // Snap back to fully open.
      widget.controller.animateTo(
        1.0,
        curve: Motion.glide.curve,
        duration: Motion.glide.duration,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final songAsync = ref.watch(currentSongStreamProvider);
    final song = songAsync.valueOrNull;

    if (song == null) return const SizedBox.shrink();

    final coverUrl = ref.watch(coverArtUrlProvider(song.coverArt ?? '')) ??
        song.externalCoverUrl ??
        '';
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    // The page tone without a cover is the app's surface, so opening Now
    // Playing from the mini player doesn't jump to pure black or white.
    final bgBase = scheme.surface;

    final rawAccent = ref.watch(currentAccentColorProvider);
    final fg =
        foregroundAccentColor(rawAccent, scheme.brightness) ?? scheme.primary;
    final dominantColor = rawAccent ?? bgBase;

    final bgTop = Color.lerp(dominantColor, bgBase, 0.52)!;
    final bgPeak = Color.lerp(dominantColor, bgBase, 0.10)!;
    final bgFade = Color.lerp(dominantColor, bgBase, 0.72)!;
    final bgGlow = dominantColor.withValues(alpha: isDark ? 0.42 : 0.15);

    // Rebuilds only the GestureDetector wrapper on sheet open/close.
    return ValueListenableBuilder<bool>(
      valueListenable: _sheetOpen,
      builder: (_, sheetOpen, child) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: sheetOpen ? null : _onVerticalDragStart,
        onVerticalDragUpdate: sheetOpen ? null : _onVerticalDragUpdate,
        onVerticalDragEnd: sheetOpen ? null : _onVerticalDragEnd,
        child: child!,
      ),
      // Material(transparency) provides the Material ancestor Slider needs.
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: AppTheme.systemOverlayFor(scheme.brightness),
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Base linear gradient
              AnimatedContainer(
                duration: Motion.emphasized.duration,
                curve: Motion.standard.curve,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [bgTop, bgPeak, bgFade, bgBase],
                    stops: const [0.0, 0.32, 0.62, 1.0],
                  ),
                ),
              ),
              // Radial colour bloom — centred on the album-art zone
              AnimatedContainer(
                duration: Motion.emphasized.duration,
                curve: Motion.standard.curve,
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.28),
                    radius: 0.90,
                    colors: [bgGlow, Colors.transparent],
                  ),
                ),
              ),
              // Content
              SafeArea(
                child: Column(
                  children: [
                    _TopBar(
                      song: song,
                      onClose: widget.onClose,
                    ),
                    Expanded(
                      child: ScrollConfiguration(
                        behavior: ScrollConfiguration.of(context).copyWith(
                          dragDevices: {
                            PointerDeviceKind.touch,
                            PointerDeviceKind.mouse,
                            PointerDeviceKind.trackpad,
                            PointerDeviceKind.stylus,
                          },
                        ),
                        child: PageView(
                          controller: _pageController,
                          onPageChanged: (p) =>
                              setState(() => _currentPage = p),
                          children: [
                            _PlayerPage(
                              fgAccent: fg,
                              song: song,
                              coverUrl: coverUrl,
                              sleepNotifier: _sleepNotifier,
                              onSleepTimer: () =>
                                  _showSleepTimerDialog(context),
                              onQueueOpen: () => _openQueue(context),
                              onLyricsOpen: () => _pageController.animateToPage(
                                1,
                                duration: Motion.standard.duration,
                                curve: Motion.standard.curve,
                              ),
                            ),
                            _LyricsPage(song: song),
                          ],
                        ),
                      ),
                    ),
                    // Page indicator
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(
                          2,
                          (i) => AnimatedContainer(
                            duration: Motion.standard.duration,
                            curve: Motion.standard.curve,
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            width: _currentPage == i ? 20 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(3),
                              color: _currentPage == i
                                  ? scheme.onSurface
                                  : scheme.onSurface.withValues(alpha: 0.38),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openQueue(BuildContext context) {
    _sheetOpen.value = true;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      enableDrag: false, // _SlideDismiss owns the drag
      showDragHandle: false, // QueueScreen draws its own
      // Zero reverse duration — the sheet is already off-screen via Transform.
      sheetAnimationStyle: const AnimationStyle(reverseDuration: Duration.zero),
      backgroundColor: Colors.transparent,
      barrierColor: Colors.transparent,
      builder: (_) => const _SlideDismiss(
        child: RepaintBoundary(child: QueueScreen()),
      ),
    ).whenComplete(() {
      if (mounted) _sheetOpen.value = false;
    });
  }

  void _showSleepTimerDialog(BuildContext context) {
    final handler = ref.read(audioHandlerNotifierProvider);
    if (handler == null) return;

    _sheetOpen.value = true;
    showModalBottomSheet(
      isScrollControlled: true,
      context: context,
      barrierColor: Colors.transparent,
      backgroundColor: Colors.transparent,
      enableDrag: false,
      showDragHandle: false,
      sheetAnimationStyle: const AnimationStyle(reverseDuration: Duration.zero),
      builder: (_) {
        final scheme = Theme.of(context).colorScheme;
        return _SlideDismiss(
            child: Material(
          color: scheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          clipBehavior: Clip.hardEdge,
          child: SafeArea(
            child: SingleChildScrollView(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('Sleep Timer',
                      style: Theme.of(context).textTheme.titleMedium),
                ),
                if (handler.hasSleepTimer)
                  ListTile(
                    leading: Icon(Icons.timer_off_rounded, color: scheme.error),
                    title: const Text('Cancel timer'),
                    onTap: () {
                      handler.cancelSleepTimer();
                      _sleepCountdown?.cancel();
                      Navigator.pop(context);
                      _sleepNotifier.value = null;
                    },
                  ),
                for (final minutes in [15, 30, 45, 60])
                  ListTile(
                    leading: const Icon(Icons.bedtime_rounded),
                    title: Text('$minutes minutes'),
                    onTap: () {
                      final dur = Duration(minutes: minutes);
                      handler.setSleepTimer(dur);
                      Navigator.pop(context);
                      _startSleepCountdown(dur);
                    },
                  ),
              ],
            )),
          ),
        ));
      },
    ).whenComplete(() {
      if (mounted) _sheetOpen.value = false;
    });
  }

  void _startSleepCountdown(Duration initial) {
    _sleepCountdown?.cancel();
    _sleepNotifier.value = initial;
    _sleepCountdown = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final remaining = _sleepNotifier.value;
      if (remaining == null || remaining.inSeconds <= 0) {
        t.cancel();
        _sleepNotifier.value = null;
        return;
      }
      _sleepNotifier.value = Duration(seconds: remaining.inSeconds - 1);
    });
  }
}

// Drag-to-dismiss bottom-sheet wrapper. Replaces Flutter's built-in drag
// to avoid the velocity-mismatch stutter between pointer and physics.
class _SlideDismiss extends StatefulWidget {
  final Widget child;
  const _SlideDismiss({required this.child});

  @override
  State<_SlideDismiss> createState() => _SlideDismissState();
}

class _SlideDismissState extends State<_SlideDismiss>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  final _dy = ValueNotifier<double>(0.0);
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this);
  }

  @override
  void dispose() {
    _dy.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _onUpdate(DragUpdateDetails d) {
    if (_dismissing) return;
    _ctrl.stop();
    final next = _dy.value + d.delta.dy;
    if (next < 0) return; // don't let user drag upward
    _dy.value = next;
  }

  void _onEnd(DragEndDetails d) {
    if (_dismissing) return;
    final screenH = MediaQuery.of(context).size.height;
    final vel = d.velocity.pixelsPerSecond.dy;
    if (_dy.value > screenH * 0.22 || vel > 500) {
      _animateOut(vel, screenH);
    } else {
      _snapBack();
    }
  }

  void _animateOut(double vel, double screenH) {
    _dismissing = true;
    final remaining = screenH - _dy.value;
    final ms =
        (remaining / math.max(vel, 600) * 1000).clamp(80.0, 280.0).round();
    final anim = Tween<double>(begin: _dy.value, end: screenH).animate(
      CurvedAnimation(parent: _ctrl, curve: Motion.exit.curve),
    );
    _ctrl
      ..duration = Duration(milliseconds: ms)
      ..reset();
    late final VoidCallback listener;
    listener = () {
      _dy.value = anim.value;
    };
    _ctrl.addListener(listener);
    _ctrl.forward().whenComplete(() {
      _ctrl.removeListener(listener);
      if (mounted) Navigator.of(context).pop();
    });
  }

  void _snapBack() {
    final startDy = _dy.value;
    final anim = Tween<double>(begin: startDy, end: 0).animate(
      CurvedAnimation(parent: _ctrl, curve: Motion.glide.curve),
    );
    _ctrl
      ..duration = Motion.glide.duration
      ..reset();
    late final VoidCallback listener;
    listener = () {
      _dy.value = anim.value;
    };
    _ctrl.addListener(listener);
    _ctrl.forward().whenComplete(() {
      _ctrl.removeListener(listener);
    });
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onVerticalDragUpdate: _onUpdate,
      onVerticalDragEnd: _onEnd,
      child: ValueListenableBuilder<double>(
        valueListenable: _dy,
        builder: (_, dy, child) => Transform.translate(
          offset: Offset(0, dy),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _TopBar extends ConsumerStatefulWidget {
  final Song song;
  final VoidCallback onClose;
  const _TopBar({required this.song, required this.onClose});

  @override
  ConsumerState<_TopBar> createState() => _TopBarState();
}

class _TopBarState extends ConsumerState<_TopBar> with DownloadPollingMixin {
  Song get song => widget.song;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 28),
            color: scheme.onSurface,
            onPressed: widget.onClose,
          ),
          const Spacer(),
          Text('Now Playing',
              style: Theme.of(context)
                  .textTheme
                  .labelLarge
                  ?.copyWith(color: scheme.onSurface.withValues(alpha: 0.7))),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.more_vert_rounded),
            color: scheme.onSurface,
            onPressed: _showMoreOptions,
          ),
        ],
      ),
    );
  }

  // Preview tracks from recommendations are not in the Subsonic library.
  bool get _isPreview =>
      song.externalStreamUrl != null || song.id.startsWith('deezer:');

  void _showMoreOptions() {
    final downloadedIds = ref.read(downloadedSongIdsProvider);
    final isDownloaded = downloadedIds.contains(song.id) || song.isDownloaded;
    final canUseCompanion = ref.read(canDeleteFromServerProvider);
    final isPreview = _isPreview;
    final scheme = Theme.of(context).colorScheme;

    showModalBottomSheet(
      isScrollControlled: true,
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Song header — confirms which track the menu acts on.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  CoverArtImage(
                    coverArtId: song.coverArt,
                    externalUrl: song.externalCoverUrl,
                    localPath: song.localPath,
                    size: 44,
                    borderRadius: 8,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(song.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600)),
                        Text(song.artist,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            const SizedBox(height: 4),
            ListTile(
              leading: const Icon(Icons.queue_music_rounded),
              title: const Text('Play next'),
              onTap: () {
                ref.read(audioHandlerNotifierProvider)?.playNext(song);
                Navigator.pop(sheetCtx);
              },
            ),
            if (isPreview)
              Consumer(builder: (_, ref, __) {
                final liked = ref.watch(songLikedProvider(likeKeyOf(song)));
                return ListTile(
                  leading: Icon(
                      liked
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: liked ? scheme.primary : null),
                  title: Text(liked ? 'Unlike' : 'Like'),
                  subtitle: liked
                      ? null
                      : const Text('Add to your library and like it'),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    toggleRecommendationLike(this, song, liked: liked);
                  },
                );
              }),
            ListTile(
              leading: const Icon(Icons.radio_rounded),
              title: const Text('Song radio'),
              subtitle: const Text('Queue songs like this one after it'),
              onTap: () {
                Navigator.pop(sheetCtx);
                startSongRadio(context, ref, song);
              },
            ),
            if (isPreview && canUseCompanion)
              ListTile(
                leading: const Icon(Icons.library_add_rounded),
                title: const Text('Add to library'),
                subtitle: const Text('Download to Navidrome server'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _addToLibraryViaCompanion();
                },
              ),
            if (!isPreview && !isDownloaded)
              ListTile(
                leading: const Icon(Icons.download_rounded),
                title: const Text('Download'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  await startLocalDownload(ref, song);
                },
              ),
            if (!isPreview && isDownloaded)
              ListTile(
                leading:
                    Icon(Icons.download_done_rounded, color: scheme.primary),
                title: const Text('Downloaded'),
                enabled: false,
              ),
            if (!isPreview && canUseCompanion)
              ListTile(
                leading:
                    Icon(Icons.delete_forever_rounded, color: scheme.error),
                title: Text('Delete from server',
                    style: TextStyle(color: scheme.error)),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  confirmAndDeleteSong(context, ref, song);
                },
              ),
            if (isPreview)
              NotInterestedTile(
                artist: song.artist,
                subtitle: 'Hide it and skip to the next song',
                onChoose: (wholeArtist) {
                  Navigator.pop(sheetCtx);
                  dislikeAndSkip(context, ref, song,
                      wholeArtist: wholeArtist);
                },
              ),
            const SizedBox(height: 8),
          ],
        )),
      ),
    );
  }

  // Shows on the player's own messenger (see MainShell), above the
  // system navigation bar.
  void _snack(String msg, {bool isError = false}) =>
      showStyledSnack(context, msg, isError: isError);

  Future<void> _addToLibraryViaCompanion() async {
    final deezerId = deezerIdOf(song);
    if (deezerId == null) {
      _snack('No Deezer source for this track', isError: true);
      return;
    }
    await addDeezerTrackToServer(deezerId);
  }
}

class _PlayerPage extends StatelessWidget {
  final Color fgAccent;
  final Song song;
  final String coverUrl;
  final ValueNotifier<Duration?> sleepNotifier;
  final VoidCallback onSleepTimer;
  final VoidCallback onQueueOpen;
  final VoidCallback onLyricsOpen;

  const _PlayerPage({
    required this.fgAccent,
    required this.song,
    required this.coverUrl,
    required this.sleepNotifier,
    required this.onSleepTimer,
    required this.onQueueOpen,
    required this.onLyricsOpen,
  });

  // Pages lower than this that are also clearly wider than tall (phone
  // landscape, a short desktop window) put the cover beside the controls;
  // stacked, the cover would shrink to a thumbnail.
  static const _sideBySideMaxHeight = 560.0;

  @override
  Widget build(BuildContext context) {
    // The cover is never taller than this share of the screen (the size it
    // always had on phones); the layout below may make it smaller.
    final artCap = MediaQuery.sizeOf(context).height * 0.42;
    final chips = song.isExternal
        ? _RecommendationChips(song: song, fg: fgAccent)
        : null;
    final controls = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _SongInfoRow(song: song, fgAccent: fgAccent),
        const SizedBox(height: 16),
        const RepaintBoundary(child: _SeekSlider()),
        // Desktop only: on mobile the hardware volume keys control the app,
        // while on Linux they control the output device.
        if (isDesktopPlatform) ...[
          const SizedBox(height: 8),
          const RepaintBoundary(child: _VolumeSlider()),
        ],
        const SizedBox(height: 4),
        const RepaintBoundary(child: _PlayControls()),
        const SizedBox(height: 12),
        RepaintBoundary(
          child: _BottomActions(
            fg: fgAccent,
            sleepNotifier: sleepNotifier,
            onSleepTimer: onSleepTimer,
            onQueueOpen: onQueueOpen,
            onLyricsOpen: onLyricsOpen,
          ),
        ),
      ],
    );
    // The cover takes whatever size the layout gives it.
    final art = LayoutBuilder(
      builder: (context, c) => c.maxWidth < _PlayerPageLayout.minArt
          ? const SizedBox.shrink()
          : Center(
              child: RepaintBoundary(
                child: _AlbumArt(
                    coverUrl: coverUrl,
                    artSize: c.maxWidth,
                    localPath: song.localPath),
              ),
            ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: LayoutBuilder(builder: (context, c) {
        final sideBySide = c.maxHeight < _sideBySideMaxHeight &&
            c.maxWidth >= c.maxHeight * 1.3;
        if (sideBySide) {
          final side = math.min(c.maxHeight - 32, c.maxWidth * 0.42);
          return Row(
            children: [
              SizedBox.square(dimension: side, child: art),
              const SizedBox(width: 32),
              Expanded(
                child: Center(
                  child: _fitHeight(
                    width: math.min(c.maxWidth - side - 32, 520),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (chips != null) ...[
                          chips,
                          const SizedBox(height: 16),
                        ],
                        controls,
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        }
        return CustomMultiChildLayout(
          delegate: _PlayerPageLayout(artCap: artCap),
          children: [
            if (chips != null)
              LayoutId(id: _PlayerPageSlot.chips, child: chips),
            LayoutId(id: _PlayerPageSlot.art, child: art),
            LayoutId(
              id: _PlayerPageSlot.controls,
              child: _fitHeight(width: c.maxWidth, child: controls),
            ),
          ],
        );
      }),
    );
  }

  /// [child] at [width] and its natural height, scaled down as a whole when
  /// the space is lower than that, so every control stays on screen and
  /// tappable instead of being cut off.
  static Widget _fitHeight({required double width, required Widget child}) =>
      FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(width: width, child: child),
      );
}

enum _PlayerPageSlot { chips, art, controls }

/// The stacked player page: the controls keep their height and the cover
/// gets what is left (at most [artCap]). The spare height is split evenly
/// above the cover, between it and the controls, and below them.
class _PlayerPageLayout extends MultiChildLayoutDelegate {
  final double artCap;

  _PlayerPageLayout({required this.artCap});

  /// Below this the cover is left out rather than drawn as a speck.
  static const minArt = 64.0;
  static const _chipsGap = 16.0;
  static const _minGap = 8.0;

  @override
  void performLayout(Size size) {
    var chips = Size.zero;
    var chipsHeight = 0.0;
    if (hasChild(_PlayerPageSlot.chips)) {
      chips = layoutChild(
          _PlayerPageSlot.chips, BoxConstraints(maxWidth: size.width));
      chipsHeight = chips.height + _chipsGap;
    }
    final controls = layoutChild(
      _PlayerPageSlot.controls,
      BoxConstraints(
        minWidth: size.width,
        maxWidth: size.width,
        maxHeight: math.max(0, size.height - chipsHeight),
      ),
    );
    final free = size.height - chipsHeight - controls.height;
    var side = math.min(math.min(size.width, artCap), free - 3 * _minGap);
    if (side < minArt) side = 0;
    layoutChild(_PlayerPageSlot.art, BoxConstraints.tight(Size.square(side)));
    // Without a cover there are two gaps, so the controls sit centred.
    final gap = math.max(0.0, (free - side) / (side > 0 ? 3 : 2));

    var y = gap;
    if (hasChild(_PlayerPageSlot.chips)) {
      positionChild(
          _PlayerPageSlot.chips, Offset((size.width - chips.width) / 2, y));
      y += chipsHeight;
    }
    positionChild(_PlayerPageSlot.art, Offset((size.width - side) / 2, y));
    if (side > 0) y += side + gap;
    positionChild(_PlayerPageSlot.controls, Offset(0, y));
  }

  @override
  bool shouldRelayout(_PlayerPageLayout oldDelegate) =>
      oldDelegate.artCap != artCap;
}

class _AlbumArt extends ConsumerWidget {
  final String coverUrl;
  final double artSize;
  final String? localPath;
  const _AlbumArt(
      {required this.coverUrl, required this.artSize, this.localPath});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final isPlaying = ref.watch(
      playerStateStreamProvider.select((s) => s.valueOrNull?.playing ?? false),
    );
    final w = isPlaying ? artSize : artSize * 0.85;
    return AnimatedContainer(
      duration: Motion.emphasized.duration,
      curve: Motion.emphasized.curve,
      width: w,
      height: w,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.5)
                : Colors.black.withValues(alpha: 0.12),
            blurRadius: 32,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: _image(scheme),
      ),
    );
  }

  /// A downloaded song's saved cover wins over the network image: instant,
  /// and it works offline.
  Widget _image(ColorScheme scheme) {
    final local = localCoverArtPath(localPath);
    if (local != null && localCoverExists(local)) {
      return Image.file(
        File(local),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => _placeholder(scheme),
      );
    }
    if (coverUrl.isEmpty) return _placeholder(scheme);
    // The placeholder shows while the cover loads: on a slow or flaky
    // connection that can take a while, and without it the art area was an
    // empty hole over the background gradient.
    return CachedNetworkImage(
      imageUrl: coverUrl,
      fit: BoxFit.cover,
      placeholder: (_, __) => _placeholder(scheme),
      errorWidget: (_, __, ___) => _placeholder(scheme),
    );
  }

  Widget _placeholder(ColorScheme scheme) {
    return Container(
      color: scheme.surfaceContainerHighest,
      child: Icon(Icons.music_note_rounded,
          size: 80, color: scheme.onSurface.withValues(alpha: 0.38)),
    );
  }
}

// ---------------------------------------------------------------------------

class _SongInfoRow extends StatelessWidget {
  final Song song;
  final Color fgAccent;
  const _SongInfoRow({required this.song, required this.fgAccent});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Long names scroll instead of being cut off; the key restarts
              // the scroll from the beginning when the song changes.
              MarqueeText(
                song.title,
                key: ValueKey('title-${song.id}'),
                style: AppTheme.emphasized(context)
                    .headlineSmall
                    ?.copyWith(color: scheme.onSurface),
              ),
              Row(
                children: [
                  Flexible(
                    child: MarqueeText(
                      song.artist,
                      key: ValueKey('artist-${song.id}'),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.7),
                          ),
                    ),
                  ),
                  // The quality badge sits after the artist so the heart
                  // gets the end of the row.
                  if (song.suffix != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: fgAccent.withValues(alpha: 0.12),
                        border:
                            Border.all(color: fgAccent.withValues(alpha: 0.4)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        song.suffix!.toUpperCase(),
                        style: AppTheme.emphasized(context)
                            .labelSmall
                            ?.copyWith(color: fgAccent),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        // Keeps a scrolling title from running into the heart.
        const SizedBox(width: 12),
        // Recommendations only: one tap hides the song and skips it, so
        // disliking while listening needs no menu.
        if (song.isExternal) ...[
          _DislikeButton(song: song, color: fgAccent),
          const SizedBox(width: 8),
        ],
        LikeButton(song: song, color: fgAccent),
      ],
    );
  }
}

/// Thumbs-down next to the heart on a recommendation: "Not interested" in
/// one tap, then the next song.
class _DislikeButton extends ConsumerWidget {
  final Song song;
  final Color color;
  const _DislikeButton({required this.song, required this.color});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return IconButton(
      tooltip: 'Not interested',
      onPressed: () => dislikeAndSkip(context, ref, song),
      style: IconButton.styleFrom(
        foregroundColor: color,
        side: BorderSide(color: color.withValues(alpha: 0.4)),
      ),
      icon: const Icon(Icons.thumb_down_outlined),
    );
  }
}

/// Above the cover of a recommendation: why it was picked and that it is a
/// 30-second Deezer preview (both used to sit on the Home card).
class _RecommendationChips extends ConsumerWidget {
  final Song song;
  final Color fg;
  const _RecommendationChips({required this.song, required this.fg});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recs = ref.watch(recommendationsProvider).valueOrNull;
    final seed = recs is RecsReady ? recs.reasons[song.id] : null;
    final scheme = Theme.of(context).colorScheme;
    final labelStyle = Theme.of(context).textTheme.labelLarge;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        if (seed != null)
          Builder(builder: (_) {
            final (icon, label) = describeRecReason(seed);
            return Container(
              height: 32,
              padding: const EdgeInsets.fromLTRB(10, 0, 12, 0),
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: scheme.onSecondaryContainer),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: labelStyle?.copyWith(
                            color: scheme.onSecondaryContainer)),
                  ),
                ],
              ),
            );
          }),
        if (song.externalStreamUrl != null)
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: fg.withValues(alpha: 0.5)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text('30 s PREVIEW',
                style: labelStyle?.copyWith(
                    color: fg, fontWeight: FontWeight.w600,
                    letterSpacing: 0.4)),
          ),
      ],
    );
  }
}

class _SeekSlider extends ConsumerStatefulWidget {
  const _SeekSlider();

  @override
  ConsumerState<_SeekSlider> createState() => _SeekSliderState();
}

class _SeekSliderState extends ConsumerState<_SeekSlider> {
  bool _isDragging = false;
  double _sliderValue = 0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = ref.watch(currentAccentColorProvider);
    final fg =
        foregroundAccentColor(accent, scheme.brightness) ?? scheme.primary;
    final position = ref.watch(
      positionStreamProvider.select((s) => s.valueOrNull ?? Duration.zero),
    );
    final duration = ref.watch(
      durationStreamProvider.select((s) => s.valueOrNull),
    );

    final progress = (duration != null && duration.inMilliseconds > 0)
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    final playerState = ref.watch(
      playerStateStreamProvider.select((s) => s.valueOrNull),
    );
    // The wave moves only while sound is actually coming out.
    final moving = (playerState?.playing ?? false) &&
        playerState?.processingState == ProcessingState.ready;
    final shown = _isDragging ? _sliderValue : progress.toDouble();
    final dur = duration ?? Duration.zero;
    // While dragging, the left label shows where the seek will land.
    final shownPos = _isDragging
        ? Duration(milliseconds: (_sliderValue * dur.inMilliseconds).round())
        : position;
    final labelStyle = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(
            color: scheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()]);

    return Column(
      children: [
        WavySlider(
          value: shown,
          playing: moving,
          color: fg,
          trackColor: scheme.surfaceContainerHighest,
          semanticLabel: 'Seek',
          semanticFormatter: (v) => '${_fmt(Duration(
                milliseconds: (v * dur.inMilliseconds).round()))} of ${_fmt(dur)}',
          onChangeStart: (v) {
            Haptics.tick(ref);
            setState(() {
              _isDragging = true;
              _sliderValue = v;
            });
          },
          onChanged: (v) => setState(() => _sliderValue = v),
          onChangeEnd: (v) {
            Haptics.tick(ref);
            setState(() => _isDragging = false);
            final handler = ref.read(audioHandlerNotifierProvider);
            final d = ref.read(durationStreamProvider).valueOrNull;
            if (handler != null && d != null) {
              handler.seek(
                  Duration(milliseconds: (v * d.inMilliseconds).round()));
            }
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_fmt(shownPos), style: labelStyle),
              Text(_fmt(dur), style: labelStyle),
            ],
          ),
        ),
      ],
    );
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _PlayControls extends ConsumerWidget {
  const _PlayControls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final accent = ref.watch(currentAccentColorProvider);
    final fg =
        foregroundAccentColor(accent, scheme.brightness) ?? scheme.primary;
    final isPlaying = ref.watch(
      playerStateStreamProvider.select((s) => s.valueOrNull?.playing ?? false),
    );
    final shuffleMode = ref.watch(
      shuffleModeStreamProvider.select((s) => s.valueOrNull ?? ShuffleMode.off),
    );
    final loopMode = ref.watch(
      loopModeStreamProvider.select((s) => s.valueOrNull ?? LoopMode.off),
    );
    // The accent comes from the cover, so pick the icon colour by contrast
    // rather than assuming onPrimary fits it.
    final onAccent =
        ThemeData.estimateBrightnessForColor(fg) == Brightness.dark
            ? Colors.white
            : Colors.black;
    // Narrow phones (320 dp) get slightly smaller buttons so the row fits.
    final compact = MediaQuery.sizeOf(context).width < 360;
    final skip = compact ? 44.0 : 52.0;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        IconButton(
          icon: Icon(
            shuffleMode == ShuffleMode.smartShuffle
                ? Icons.auto_awesome_rounded
                : Icons.shuffle_rounded,
            color: shuffleMode != ShuffleMode.off
                ? fg
                : scheme.onSurface.withValues(alpha: 0.38),
          ),
          iconSize: 26,
          onPressed: () async {
            final h = ref.read(audioHandlerNotifierProvider);
            if (h == null) return;
            Haptics.tick(ref);
            await h.toggleShuffle();
            // Persist the new mode.
            final prefsNotifier =
                ref.read(preferencesNotifierProvider.notifier);
            final current = ref.read(preferencesNotifierProvider);
            await prefsNotifier.update(current.copyWith(
              shuffleMode: h.currentShuffleMode.name,
            ));
          },
        ),
        // Previous / next: tonal circles that square up while pressed.
        MorphButton(
          width: skip,
          height: skip,
          radius: skip / 2,
          pressedRadius: 14,
          color: fg.withValues(alpha: 0.16),
          tooltip: 'Previous',
          onPressed: () {
            Haptics.tick(ref);
            ref.read(audioHandlerNotifierProvider)?.skipToPrevious();
          },
          child: Icon(Icons.skip_previous_rounded,
              color: scheme.onSurface, size: 32),
        ),
        // Play / pause: a circle when paused, a wider rounded square while
        // playing (M3 Expressive shape morph).
        MorphButton(
          width: isPlaying ? (compact ? 76 : 84) : 72,
          height: 72,
          radius: isPlaying ? 22 : 36,
          pressedRadius: 16,
          color: fg,
          tooltip: isPlaying ? 'Pause' : 'Play',
          onPressed: () {
            Haptics.tap(ref);
            final h = ref.read(audioHandlerNotifierProvider);
            isPlaying ? h?.pause() : h?.play();
          },
          child: Icon(
            isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            color: onAccent,
            size: 38,
          ),
        ),
        MorphButton(
          width: skip,
          height: skip,
          radius: skip / 2,
          pressedRadius: 14,
          color: fg.withValues(alpha: 0.16),
          tooltip: 'Next',
          onPressed: () {
            Haptics.tick(ref);
            ref.read(audioHandlerNotifierProvider)?.skipToNext();
          },
          child:
              Icon(Icons.skip_next_rounded, color: scheme.onSurface, size: 32),
        ),
        IconButton(
          icon: Icon(
            loopMode == LoopMode.one
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            color: loopMode != LoopMode.off
                ? fg
                : scheme.onSurface.withValues(alpha: 0.38),
          ),
          iconSize: 26,
          onPressed: () {
            Haptics.tick(ref);
            ref.read(audioHandlerNotifierProvider)?.cycleLoopMode();
          },
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------

class _BottomActions extends StatelessWidget {
  final Color fg;
  final ValueNotifier<Duration?> sleepNotifier;
  final VoidCallback onSleepTimer;
  final VoidCallback onQueueOpen;
  final VoidCallback onLyricsOpen;

  const _BottomActions({
    required this.fg,
    required this.sleepNotifier,
    required this.onSleepTimer,
    required this.onQueueOpen,
    required this.onLyricsOpen,
  });

  @override
  Widget build(BuildContext context) {
    // Absorb drag events so button taps win over the swipe-to-close recogniser.
    return GestureDetector(
      onVerticalDragStart: (_) {},
      onVerticalDragUpdate: (_) {},
      onVerticalDragEnd: (_) {},
      behavior: HitTestBehavior.opaque,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _ActionButton(
            icon: Icons.queue_music_rounded,
            label: 'Queue',
            fg: fg,
            onTap: onQueueOpen,
          ),
          _ActionButton(
            icon: Icons.lyrics_outlined,
            label: 'Lyrics',
            fg: fg,
            onTap: onLyricsOpen,
          ),
          // Only this button rebuilds every second — the rest of the row is stable
          ValueListenableBuilder<Duration?>(
            valueListenable: sleepNotifier,
            builder: (_, remaining, __) => _ActionButton(
              icon: Icons.bedtime_rounded,
              label: remaining != null ? _fmtSleep(remaining) : 'Sleep',
              active: remaining != null,
              fg: fg,
              onTap: onSleepTimer,
            ),
          ),
        ],
      ),
    );
  }

  String _fmtSleep(Duration d) {
    if (d.inHours > 0) return '${d.inHours}h${d.inMinutes % 60}m';
    return '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final Color fg;

  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.fg,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeColor = fg;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 24,
                color: active
                    ? activeColor
                    : scheme.onSurface.withValues(alpha: 0.6)),
            const SizedBox(height: 4),
            Text(label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: active
                        ? activeColor
                        : scheme.onSurface.withValues(alpha: 0.6))),
          ],
        ),
      ),
    );
  }
}

class _VolumeSlider extends ConsumerStatefulWidget {
  const _VolumeSlider();

  @override
  ConsumerState<_VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends ConsumerState<_VolumeSlider> {
  double _volume = 1.0;
  StreamSubscription<double>? _sub;

  @override
  void initState() {
    super.initState();
    final handler = ref.read(audioHandlerNotifierProvider);
    if (handler != null) {
      _volume = handler.userVolume;
      _sub = handler.userVolumeStream.listen((v) {
        if (mounted && v != _volume) setState(() => _volume = v);
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = ref.watch(currentAccentColorProvider);
    final fg =
        foregroundAccentColor(accent, scheme.brightness) ?? scheme.primary;
    final handler = ref.read(audioHandlerNotifierProvider);
    return Row(
      children: [
        IconButton(
          icon: Icon(
            _volume == 0
                ? Icons.volume_off_rounded
                : _volume < 0.5
                    ? Icons.volume_down_rounded
                    : Icons.volume_up_rounded,
            color: scheme.onSurfaceVariant,
            size: 18,
          ),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          onPressed: () => handler?.toggleMute(),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
              trackHeight: 2,
              activeTrackColor: fg,
              inactiveTrackColor: scheme.surfaceContainerHighest,
              thumbColor: fg,
              overlayShape: SliderComponentShape.noOverlay,
            ),
            child: Slider(
              value: _volume,
              onChanged: (v) {
                setState(() => _volume = v);
                handler?.setVolume(v);
              },
            ),
          ),
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}

class _LyricsPage extends ConsumerStatefulWidget {
  final Song song;
  const _LyricsPage({required this.song});

  @override
  ConsumerState<_LyricsPage> createState() => _LyricsPageState();
}

class _LyricsPageState extends ConsumerState<_LyricsPage> {
  final _scrollCtrl = ScrollController();
  int _currentLine = 0;
  List<LyricLine> _syncedLines = [];
  List<GlobalKey> _lineKeys = [];
  int _lyricsGeneration = 0;
  // When true the user has manually scrolled — suppress auto-scroll so it
  // doesn't fight with their reading position.  Resets after a short idle
  // or when the song changes significantly.
  bool _userScrolled = false;
  Timer? _userScrollResetTimer;
  // Track the previous song so we can reset state on song change.
  String _prevSongId = '';

  /// Index of the line playing at [position] (the last one that started).
  int _lineAt(Duration position) {
    int lo = 0, hi = _syncedLines.length - 1, current = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (_syncedLines[mid].timestamp <= position) {
        current = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return current;
  }

  /// The player's position right now. The position stream only reports
  /// changes, so a page opened while paused would otherwise never learn it.
  Duration _playerPosition() =>
      ref.read(audioHandlerNotifierProvider)?.player.position ??
      ref.read(positionStreamProvider).valueOrNull ??
      Duration.zero;

  void _onPosition(Duration position) {
    if (_syncedLines.isEmpty) return;
    final current = _lineAt(position);
    if (current == _currentLine) return;
    setState(() => _currentLine = current);

    // Auto-follow: skip if the user has manually scrolled recently.
    if (_userScrolled) return;

    final generation = _lyricsGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _lyricsGeneration) return;
      _scrollToLine(current);
    });
  }

  /// Scrolls the lyric row at [index] to the 35% line. When the row isn't
  /// built yet (beyond the list's cache extent) its offset is estimated and
  /// refined once the row materializes, instead of silently doing nothing.
  void _scrollToLine(int index) {
    if (!_scrollCtrl.hasClients || _syncedLines.isEmpty) return;
    final target = index.clamp(0, _syncedLines.length - 1);
    if (target >= _lineKeys.length) return;
    final targetContext = _lineKeys[target].currentContext;
    if (targetContext != null) {
      Scrollable.ensureVisible(
        targetContext,
        alignment: 0.35,
        duration: Motion.glide.duration,
        curve: Motion.glide.curve,
      );
      return;
    }
    _scrollToEstimatedLine(target);
  }

  /// Scrolls toward a row that isn't built yet, then aligns it once it is.
  ///
  /// Wrapped lines make rows tall and uneven, so a fixed row height lands
  /// far off (lines 13-17 on screen with line 30 playing). Each step jumps
  /// by the height of the rows that *are* built, measured, and repeats until
  /// the target row exists.
  void _scrollToEstimatedLine(int target, {int step = 0}) {
    if (!mounted || !_scrollCtrl.hasClients) return;
    if (target >= _lineKeys.length) return;
    final ctx = _lineKeys[target].currentContext;
    if (ctx != null && ctx.mounted) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.35,
        duration: Motion.glide.duration,
        curve: Motion.glide.curve,
      );
      return;
    }
    if (step >= 8) return;
    // Built rows: their indices and the scroll offset of their tops.
    final position = _scrollCtrl.position;
    final viewport = context.findRenderObject();
    int? first, last;
    double? firstTop, lastBottom;
    for (var i = 0; i < _lineKeys.length; i++) {
      final box = _lineKeys[i].currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || viewport == null) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy +
          position.pixels;
      first ??= i;
      firstTop ??= top;
      last = i;
      lastBottom = top + box.size.height;
    }
    double estimated;
    if (first == null || last == null || last == first) {
      estimated = target * 88.0;
    } else {
      final rowExtent = (lastBottom! - firstTop!) / (last - first + 1);
      estimated = target > last
          ? lastBottom + (target - last - 1) * rowExtent
          : firstTop - (first - target) * rowExtent;
    }
    final offset = (estimated - position.viewportDimension * 0.35)
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    _scrollCtrl.jumpTo(offset);
    final generation = _lyricsGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (generation != _lyricsGeneration) return;
      _scrollToEstimatedLine(target, step: step + 1);
    });
  }

  /// Called when the user manually scrolls the lyrics list.
  void _onUserScroll() {
    if (!_userScrolled) setState(() => _userScrolled = true);
    _userScrollResetTimer?.cancel();
    // Re-enable auto-follow after 4 seconds of no manual scrolling, and
    // bring the active line back: following without scrolling there left
    // the reader somewhere else with no button to return.
    _userScrollResetTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      setState(() => _userScrolled = false);
      _scrollToLine(_currentLine);
    });
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _userScrollResetTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = ref.watch(currentAccentColorProvider);
    final fg =
        foregroundAccentColor(accent, scheme.brightness) ?? scheme.primary;
    final query = (
      songId: widget.song.id,
      artist: widget.song.artist,
      title: widget.song.title,
      album: widget.song.album,
      duration: widget.song.duration ?? 0,
    );
    final lyricsAsync = ref.watch(lyricsProvider(query));

    // Reset state when the song changes.
    if (widget.song.id != _prevSongId) {
      _prevSongId = widget.song.id;
      _currentLine = 0;
      _syncedLines = [];
      _lineKeys = [];
      _lyricsGeneration++;
      if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
      _userScrolled = false;
      _userScrollResetTimer?.cancel();
    }

    // Listen, don't watch — position updates 10×/sec; only rebuild on line change.
    ref.listen(positionStreamProvider,
        (_, next) => _onPosition(next.valueOrNull ?? Duration.zero));

    return lyricsAsync.when(
      loading: () => Center(child: CircularProgressIndicator(color: fg)),
      error: (e, _) => Center(
          child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded,
                size: 40, color: fg.withValues(alpha: 0.5)),
            const SizedBox(height: 10),
            Text('Could not load lyrics',
                style: TextStyle(color: fg.withValues(alpha: 0.7))),
            const SizedBox(height: 4),
            Text(describeError(e),
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: fg.withValues(alpha: 0.6))),
            const SizedBox(height: 8),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: fg),
              onPressed: () => ref.invalidate(lyricsProvider(query)),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      )),
      data: (result) {
        if (result == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lyrics_outlined,
                    size: 48, color: fg.withValues(alpha: 0.45)),
                const SizedBox(height: 12),
                Text('No lyrics found',
                    style: Theme.of(context)
                        .textTheme
                        .bodyLarge
                        ?.copyWith(color: fg.withValues(alpha: 0.6))),
              ],
            ),
          );
        }

        if (result.hasSynced) {
          final lines = result.syncedLines;
          if (!identical(_syncedLines, lines) ||
              _lineKeys.length != lines.length) {
            _syncedLines = lines;
            _lineKeys = List<GlobalKey>.generate(
              lines.length,
              (_) => GlobalKey(),
            );
            _lyricsGeneration++;
            // Start on the line playing now, not the first one (opening the
            // page paused mid-song highlighted line 1).
            _currentLine = _lineAt(_playerPosition());
            final generation = _lyricsGeneration;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || generation != _lyricsGeneration) return;
              if (!_userScrolled) _scrollToLine(_currentLine);
            });
          }

          return NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              // Only react to user-initiated scrolls (drag or fling).
              if (notification is ScrollUpdateNotification &&
                  notification.dragDetails != null) {
                _onUserScroll();
              } else if (notification is UserScrollNotification) {
                _onUserScroll();
              }
              return false;
            },
            child: RepaintBoundary(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: fg.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: fg.withValues(alpha: 0.15),
                  ),
                ),
                clipBehavior: Clip.hardEdge,
                child: Stack(
                  children: [
                    ListView.builder(
                      controller: _scrollCtrl,
                      padding: const EdgeInsets.fromLTRB(20, 48, 20, 48),
                      itemCount: lines.length,
                      itemBuilder: (_, i) => _LyricLine(
                        key: _lineKeys[i],
                        text: lines[i].text,
                        isActive: i == _currentLine,
                        fg: fg,
                      ),
                    ),
                    // "Follow lyrics" button — reappears when user scrolls away.
                    if (_userScrolled)
                      Positioned(
                        bottom: 16,
                        right: 16,
                        child: FloatingActionButton.small(
                          elevation: 2,
                          backgroundColor: fg,
                          foregroundColor: scheme.onPrimary,
                          onPressed: () {
                            _userScrollResetTimer?.cancel();
                            setState(() => _userScrolled = false);
                            // Scroll to the active line (estimating its offset
                            // when the row isn't built yet).
                            _scrollToLine(_currentLine);
                          },
                          child: const Icon(Icons.my_location_rounded),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        }

        return RepaintBoundary(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
            decoration: BoxDecoration(
              color: fg.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: fg.withValues(alpha: 0.15),
              ),
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Untimed lyrics look like broken sync unless the page
                  // says there is no timing to follow.
                  Row(
                    key: const Key('lyrics-not-synced'),
                    children: [
                      Icon(Icons.timer_off_outlined,
                          size: 16, color: fg.withValues(alpha: 0.7)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Not synced: no timing for these lyrics',
                          style: Theme.of(context)
                              .textTheme
                              .labelMedium
                              ?.copyWith(color: fg.withValues(alpha: 0.7)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    result.plain ?? '',
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: fg,
                          height: 1.65,
                        ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _LyricLine extends StatelessWidget {
  final String text;
  final bool isActive;
  final Color fg;

  const _LyricLine({
    required this.text,
    required this.isActive,
    required this.fg,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: Motion.standard.duration,
      curve: Motion.standard.curve,
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: isActive ? fg.withValues(alpha: 0.14) : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        border: isActive ? Border.all(color: fg.withValues(alpha: 0.22)) : null,
      ),
      child: AnimatedDefaultTextStyle(
        duration: Motion.standard.duration,
        curve: Motion.standard.curve,
        style: Theme.of(context).textTheme.headlineSmall!.copyWith(
              fontWeight: isActive ? FontWeight.w700 : FontWeight.w400,
              color: isActive ? fg : fg.withValues(alpha: 0.35),
              height: 1.35,
            ),
        child: Text(text),
      ),
    );
  }
}
