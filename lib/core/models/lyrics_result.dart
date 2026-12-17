class LyricsResult {
  final String? plain;
  final String? synced;

  LyricsResult({this.plain, this.synced});

  bool get hasSynced => syncedLines.isNotEmpty;
  bool get hasPlain => plain != null && plain!.trim().isNotEmpty;
  bool get isUsable => hasSynced || hasPlain;

  List<LyricLine>? _parsedSynced;

  /// Parsed [synced] lines. The parse result is cached on first access so
  /// callers can rely on instance identity (e.g. `identical()` comparisons
  /// guarding key regeneration) instead of re-parsing the LRC text on every
  /// read.
  List<LyricLine> get syncedLines => _parsedSynced ??= _parseSyncedLines();

  /// One timestamp tag: `[mm:ss]`, `[mm:ss.xx]`, `[mm:ss.xxx]` or
  /// `[mm:ss:xx]`.
  static final _stamp = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');

  List<LyricLine> _parseSyncedLines() {
    if (synced == null) return const [];
    final result = <LyricLine>[];
    for (final line in synced!.split('\n')) {
      // A repeated line (a chorus) carries all its times up front:
      // "[00:12.00][01:30.00]Chorus". Each one is a line of its own.
      final stamps = <Duration>[];
      var rest = line.trimLeft();
      for (var m = _stamp.matchAsPrefix(rest);
          m != null;
          m = _stamp.matchAsPrefix(rest)) {
        final fraction = m.group(3) ?? '0';
        stamps.add(Duration(
          minutes: int.parse(m.group(1)!),
          seconds: int.parse(m.group(2)!),
          // ".5" is 500 ms, ".05" 50 ms, ".005" 5 ms.
          milliseconds: int.parse(fraction.padRight(3, '0')),
        ));
        rest = rest.substring(m.end).trimLeft();
      }
      final text = rest.trim();
      if (stamps.isEmpty || text.isEmpty) continue;
      for (final at in stamps) {
        result.add(LyricLine(timestamp: at, text: text));
      }
    }
    result.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return result;
  }
}

class LyricLine {
  final Duration timestamp;
  final String text;
  const LyricLine({required this.timestamp, required this.text});
}
