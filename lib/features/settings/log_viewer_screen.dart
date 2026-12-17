import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/errors/app_log.dart';
import '../../core/utils/platform_info.dart';
import '../../shared/utils/snack.dart';

/// Settings → Debug → Logs: the app log ([AppLog]), newest at the bottom,
/// with a filter, copy-to-clipboard and clear. "Earlier runs" adds what
/// previous launches wrote to `melodize.log`, so a failure from before a
/// restart can still be read.
class LogViewerScreen extends StatefulWidget {
  const LogViewerScreen({super.key});

  @override
  State<LogViewerScreen> createState() => _LogViewerScreenState();
}

class _LogViewerScreenState extends State<LogViewerScreen> {
  final _scroll = ScrollController();
  final _filter = TextEditingController();
  StreamSubscription<void>? _sub;
  List<LogEntry> _entries = AppLog.entries;
  bool _showEarlier = false;

  @override
  void initState() {
    super.initState();
    _sub = AppLog.changes.listen((_) {
      if (!mounted) return;
      final atBottom = !_scroll.hasClients ||
          _scroll.position.pixels >= _scroll.position.maxScrollExtent - 24;
      setState(() => _entries = AppLog.entries);
      if (atBottom) _jumpToEnd();
    });
    _jumpToEnd();
  }

  void _jumpToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.dispose();
    _filter.dispose();
    super.dispose();
  }

  List<LogEntry> get _visible {
    final q = _filter.text.trim().toLowerCase();
    if (q.isEmpty) return _entries;
    return [
      for (final e in _entries)
        if (e.message.toLowerCase().contains(q)) e,
    ];
  }

  /// Lines of earlier runs, already formatted, filtered like the entries.
  List<String> get _visibleEarlier {
    if (!_showEarlier || AppLog.previousRuns.isEmpty) return const [];
    final q = _filter.text.trim().toLowerCase();
    return [
      for (final line in AppLog.previousRuns.split('\n'))
        if (q.isEmpty || line.toLowerCase().contains(q)) line,
    ];
  }

  Future<void> _copy() async {
    final text = [
      ..._visibleEarlier,
      ..._visible.map((e) => e.format()),
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showStyledSnack(context, 'Log copied');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final visible = _visible;
    final earlier = _visibleEarlier;
    final total = earlier.length + visible.length;
    final mono = text.bodySmall?.copyWith(
      fontFamily: 'monospace',
      fontFamilyFallback: const ['DejaVu Sans Mono', 'Noto Sans Mono'],
      height: 1.35,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Logs'),
        actions: [
          if (AppLog.previousRuns.isNotEmpty)
            IconButton(
              tooltip: _showEarlier ? 'Hide earlier runs' : 'Earlier runs',
              isSelected: _showEarlier,
              icon: const Icon(Icons.history_rounded),
              onPressed: () {
                setState(() => _showEarlier = !_showEarlier);
                _jumpToEnd();
              },
            ),
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Icons.copy_rounded),
            onPressed: total == 0 ? null : _copy,
          ),
          IconButton(
            tooltip: 'Clear',
            icon: const Icon(Icons.delete_sweep_rounded),
            onPressed: _entries.isEmpty ? null : AppLog.clear,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _filter,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Filter, e.g. deezer',
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(28),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          if (AppLog.filePath != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: SelectableText(
                // Android app storage can't be opened from a file manager,
                // so its path would only be a dead end there.
                isMobilePlatform
                    ? 'Kept across restarts (Earlier runs). Use Copy to '
                        'share it.'
                    : 'Also saved to ${AppLog.filePath}',
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          Expanded(
            child: total == 0
                ? Center(
                    child: Text(
                      _entries.isEmpty && !_showEarlier
                          ? 'Nothing logged yet'
                          : 'No matches',
                      style: text.bodyMedium
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  )
                : SelectionArea(
                    child: ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      itemCount: total,
                      itemBuilder: (context, i) {
                        final old = i < earlier.length;
                        final line = old
                            ? earlier[i]
                            : visible[i - earlier.length].format();
                        final bad = _looksLikeError(line);
                        final style = old
                            ? mono?.copyWith(color: scheme.onSurfaceVariant)
                            : mono;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            line,
                            style: bad
                                ? style?.copyWith(color: scheme.error)
                                : style,
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  static final _errorWords =
      RegExp(r'fail|error|exception|unreachable|denied', caseSensitive: false);
  static bool _looksLikeError(String m) => _errorWords.hasMatch(m);
}
