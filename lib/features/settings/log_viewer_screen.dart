import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/errors/app_log.dart';
import '../../shared/utils/snack.dart';

/// Settings → Debug → Logs: the app log ([AppLog]), newest at the bottom,
/// with a filter, copy-to-clipboard and clear.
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

  Future<void> _copy() async {
    final text = _visible.map((e) => e.format()).join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showStyledSnack(context, 'Log copied');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final visible = _visible;
    final mono = text.bodySmall?.copyWith(
      fontFamily: 'monospace',
      fontFamilyFallback: const ['DejaVu Sans Mono', 'Noto Sans Mono'],
      height: 1.35,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Logs'),
        actions: [
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Icons.copy_rounded),
            onPressed: visible.isEmpty ? null : _copy,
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
                'Also saved to ${AppLog.filePath}',
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      _entries.isEmpty ? 'Nothing logged yet' : 'No matches',
                      style: text.bodyMedium
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  )
                : SelectionArea(
                    child: ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      itemCount: visible.length,
                      itemBuilder: (context, i) {
                        final e = visible[i];
                        final bad = _looksLikeError(e.message);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            e.format(),
                            style: bad
                                ? mono?.copyWith(color: scheme.error)
                                : mono,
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
