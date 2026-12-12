import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../shared/theme/motion.dart';
import 'mini_player.dart';
import 'now_playing_screen.dart';

/// The mini player on pages pushed above the shell (album, playlist,
/// artist, Liked / Downloaded / Recently added): a song started there can be
/// paused, skipped and opened without going back to the tab. Use it as the
/// page Scaffold's `bottomNavigationBar`; it takes no space while nothing is
/// loaded, and none when the page is a pane inside the shell (wide Library),
/// which already shows the shell's own mini player.
class PageMiniPlayer extends ConsumerWidget {
  const PageMiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasSong = ref.watch(
      currentSongStreamProvider.select((s) => s.valueOrNull != null),
    );
    final route = ModalRoute.of(context);
    if (!hasSong || route == null || route.isFirst) {
      return const SizedBox.shrink();
    }
    final floating = ref.watch(
      preferencesNotifierProvider.select((p) => p.floatingNavBar),
    );
    final scheme = Theme.of(context).colorScheme;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MiniPlayer(onOpen: () => openNowPlayingPage(context)),
        // Below the system navigation: the classic bar continues in its
        // own colour, as the navigation bar under it does in the shell; the
        // floating card leaves the page showing.
        SizedBox(
          width: double.infinity,
          height: safeBottom,
          child:
              floating ? null : ColoredBox(color: scheme.surfaceContainerHigh),
        ),
      ],
    );
  }
}

/// Opens Now Playing above the current page, sliding up like it does from
/// the shell's mini player, so closing it returns to that page.
Future<void> openNowPlayingPage(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) => const _NowPlayingPage(),
    ));

class _NowPlayingPage extends ConsumerStatefulWidget {
  const _NowPlayingPage();

  @override
  ConsumerState<_NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends ConsumerState<_NowPlayingPage>
    with SingleTickerProviderStateMixin {
  late final _anim = AnimationController(
    vsync: this,
    duration: Motion.enter.duration,
  );
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _anim.animateTo(1, curve: Motion.enter.curve);
    HardwareKeyboard.instance.addHandler(_handleKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    _anim.dispose();
    super.dispose();
  }

  /// Escape closes this player as it closes the shell's (desktop). Only
  /// while it is the top route and no text field has focus.
  bool _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return false;
    }
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return false;
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    _close();
    return true;
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    await _anim.animateTo(0,
        curve: Motion.exit.curve, duration: Motion.exit.duration);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    // The queue ran out or was cleared: nothing left to show.
    ref.listen(currentSongStreamProvider, (_, next) {
      if (next.valueOrNull == null) _close();
    });
    final screenH = MediaQuery.sizeOf(context).height;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Stack(
        children: [
          // Same layers as in the shell: a black underlay fading in, then
          // the player sliding up.
          AnimatedBuilder(
            animation: _anim,
            builder: (_, __) => IgnorePointer(
              child: Opacity(
                opacity: _anim.value.clamp(0.0, 1.0),
                child: const ColoredBox(
                    color: Colors.black, child: SizedBox.expand()),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _anim,
            builder: (_, child) => Transform.translate(
              offset: Offset(0, screenH * (1 - _anim.value)),
              child: child,
            ),
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: MediaQuery.of(context).viewPadding,
              ),
              child: RepaintBoundary(
                child: ScaffoldMessenger(
                  child: Scaffold(
                    backgroundColor: Colors.transparent,
                    resizeToAvoidBottomInset: false,
                    body: NowPlayingScreen(controller: _anim, onClose: _close),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
