"""
SQLite-backed analysis cache for the melodize-companion.

Tracks which songs have been analyzed and their results so batch
analysis is resumable and incremental.
"""

import json
import logging
import os
import sqlite3
import time
from typing import Optional

log = logging.getLogger("melodize-companion.cache")

# 4: first_beat_offset and vocal_sections are stored (they were computed but
#    dropped, so beat-aligned starts and vocal-aware fades never had data).
SCHEMA_VERSION = 4

_CREATE_SQL = """
CREATE TABLE IF NOT EXISTS analysis_cache (
    song_id     TEXT PRIMARY KEY,
    file_path   TEXT NOT NULL,
    file_mtime  REAL NOT NULL,
    file_size   INTEGER NOT NULL,
    bpm         REAL,
    camelot_key TEXT,
    energy      REAL,
    spectral_centroid REAL,
    duration    REAL,
    tail_silence REAL DEFAULT 0,
    data_version INTEGER DEFAULT 1,
    phrase_positions TEXT,
    first_beat_offset REAL,
    vocal_sections TEXT,
    analyzed_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE INDEX IF NOT EXISTS idx_analysis_file_path ON analysis_cache(file_path);
"""

# Named columns everywhere: databases migrated with ALTER TABLE have a
# different physical column order than freshly created ones.
_RESULT_COLS = (
    "song_id, bpm, camelot_key, energy, spectral_centroid, duration, "
    "tail_silence, data_version, phrase_positions, first_beat_offset, "
    "vocal_sections"
)
_ALL_COLS = ("song_id", "file_path", "file_mtime", "file_size", "bpm",
             "camelot_key", "energy", "spectral_centroid", "duration",
             "tail_silence", "data_version", "phrase_positions",
             "first_beat_offset", "vocal_sections", "analyzed_at")


def _json_list(raw) -> Optional[list]:
    if raw is None:
        return None
    try:
        value = json.loads(raw)
    except (json.JSONDecodeError, TypeError):
        return None
    return value if isinstance(value, list) else None


def _result_from_row(row) -> dict:
    """The API shape of one analysis row selected with _RESULT_COLS."""
    result = {
        "song_id": row[0],
        "bpm": row[1],
        "key": row[2],
        "energy": row[3],
        "spectral_centroid": row[4],
        "duration": row[5],
        "tail_silence": row[6] if row[6] is not None else 0.0,
        "data_version": row[7],
    }
    if (row[7] or 0) < SCHEMA_VERSION:
        # Made by an older analysis: still usable, but the app should ask
        # for it again to get the fields added since.
        result["stale"] = True
    phrases = _json_list(row[8])
    if phrases is not None:
        result["phrase_positions"] = phrases
    if row[9] is not None:
        result["first_beat_offset"] = row[9]
    vocals = _json_list(row[10])
    if vocals is not None:
        result["vocal_sections"] = vocals
    return result


class AnalysisCache:
    """Thread-safe (via check_same_thread=False + per-operation connections)."""

    def __init__(self, db_path: str):
        self.db_path = db_path
        self._ensure_db()

    def _conn(self):
        return sqlite3.connect(self.db_path, check_same_thread=False)

    def _ensure_db(self):
        os.makedirs(os.path.dirname(self.db_path), exist_ok=True)
        conn = self._conn()
        try:
            conn.executescript(_CREATE_SQL)
            # Columns added after the first release.
            for ddl in (
                "ALTER TABLE analysis_cache ADD COLUMN tail_silence REAL DEFAULT 0",
                "ALTER TABLE analysis_cache ADD COLUMN phrase_positions TEXT",
                "ALTER TABLE analysis_cache ADD COLUMN first_beat_offset REAL",
                "ALTER TABLE analysis_cache ADD COLUMN vocal_sections TEXT",
            ):
                try:
                    conn.execute(ddl)
                except sqlite3.OperationalError:
                    pass  # column already exists
            conn.commit()
        finally:
            conn.close()

    def get(self, song_id: str) -> Optional[dict]:
        """Return cached analysis for a song, or None."""
        conn = self._conn()
        try:
            row = conn.execute(
                f"SELECT {_RESULT_COLS}, file_path, file_mtime, file_size, "
                "analyzed_at FROM analysis_cache WHERE song_id = ?",
                (song_id,),
            ).fetchone()
            if row is None:
                return None
            result = _result_from_row(row)
            result.update({
                "file_path": row[11],
                "file_mtime": row[12],
                "file_size": row[13],
                "analyzed_at": row[14],
            })
            return result
        finally:
            conn.close()

    def set(self, song_id: str, file_path: str, mtime: float, size: int,
            analysis: dict) -> None:
        """Store or update analysis results."""
        phrases = analysis.get("phrase_positions")
        vocals = analysis.get("vocal_sections")
        conn = self._conn()
        try:
            conn.execute(
                """INSERT OR REPLACE INTO analysis_cache
                   (song_id, file_path, file_mtime, file_size,
                    bpm, camelot_key, energy, spectral_centroid, duration,
                    tail_silence, data_version, analyzed_at, phrase_positions,
                    first_beat_offset, vocal_sections)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, datetime('now'),
                           ?, ?, ?)""",
                (
                    song_id,
                    file_path,
                    mtime,
                    size,
                    analysis.get("bpm"),
                    analysis.get("key"),
                    analysis.get("energy"),
                    analysis.get("spectral_centroid"),
                    analysis.get("duration"),
                    analysis.get("tail_silence", 0.0),
                    SCHEMA_VERSION,
                    json.dumps(phrases) if phrases else None,
                    analysis.get("first_beat_offset"),
                    json.dumps(vocals) if vocals is not None else None,
                ),
            )
            conn.commit()
        finally:
            conn.close()

    def get_all_stale(self, songs: list[dict]) -> list[dict]:
        """
        Given a list of {song_id, file_path, mtime, size}, return only
        the ones that need (re-)analysis.

        Results are served by song ID, so freshness is decided by song ID
        too. A song whose file is cached, unchanged and current under another
        ID (Navidrome gave the file a new ID after a rescan or a library move)
        is copied to its new ID here instead of being analysed again. Matching
        by path alone, as before, reported those songs as done while the app,
        which asks by ID, never received their analysis.
        """
        # One query for the whole table instead of a connection per song.
        conn = self._conn()
        try:
            by_id = {}
            by_path = {}
            for row in conn.execute(
                    f"SELECT {', '.join(_ALL_COLS)} FROM analysis_cache"):
                by_id[row[0]] = row
                by_path.setdefault(row[1], row)

            def fresh(row, s) -> bool:
                return ((row[10] or 0) >= SCHEMA_VERSION
                        and row[2] == s["mtime"] and row[3] == s["size"])

            stale = []
            adopted = []
            for s in songs:
                row = by_id.get(s["song_id"])
                if row is not None and row[1] == s["file_path"] and fresh(row, s):
                    continue
                donor = by_path.get(s["file_path"])
                if donor is not None and fresh(donor, s):
                    adopted.append((s["song_id"],) + tuple(donor[1:]))
                    continue
                stale.append(s)
            if adopted:
                conn.executemany(
                    f"INSERT OR REPLACE INTO analysis_cache "
                    f"({', '.join(_ALL_COLS)}) VALUES "
                    f"({', '.join('?' for _ in _ALL_COLS)})",
                    adopted,
                )
                conn.commit()
                log.info("Re-keyed analysis of %d songs whose Navidrome ID "
                         "changed", len(adopted))
        finally:
            conn.close()
        return stale

    def get_all_results(self) -> list[dict]:
        """Return all cached results (for initial sync to Flutter)."""
        conn = self._conn()
        try:
            return [
                _result_from_row(row)
                for row in conn.execute(
                    f"SELECT {_RESULT_COLS} FROM analysis_cache")
            ]
        finally:
            conn.close()
