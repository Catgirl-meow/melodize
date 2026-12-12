# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

Melodize — a Flutter music player for Navidrome/Subsonic servers, targeting Android and Linux (macOS support was removed in Nov 2026). Lossless streaming, offline downloads, Deezer-powered discovery, DJ-style smart shuffle, crossfade. See `README.md` for the feature overview and `docs/roadmap.md` for what is still open.

A companion Python service (`companion/`, see `docs/companion.md`) runs on the Navidrome host and unlocks audio analysis (BPM/key/energy), rendered transitions, server-side deletes, and Deezer downloads. The app must remain fully functional without it.

## Commands

The repo has a gitignored local Flutter SDK checkout at `./flutter/` (3.44.4 stable). Use it explicitly so builds don't depend on a system Flutter:

```bash
./flutter/bin/flutter pub get
./flutter/bin/flutter analyze          # lint (flutter_lints, see analysis_options.yaml)
./flutter/bin/flutter test             # all tests
./flutter/bin/flutter test test/playback_core_test.dart   # single test file
./flutter/bin/flutter run              # debug run (Linux desktop is the fast dev loop)
./flutter/bin/flutter build linux --release
./flutter/bin/flutter build apk        # Android release → build/app/outputs/flutter-apk/
./scripts/build-linux-release.sh       # release tarball for GitHub Releases (Ubuntu 22.04 container, podman)
```

**Codegen:** drift uses build_runner; providers are hand-written (riverpod_generator is a dev dependency but unused in lib/):

```bash
./flutter/bin/dart run build_runner build --delete-conflicting-outputs
```

The generated `lib/core/db/database.g.dart` is committed — never hand-edit it; regenerate after schema changes.

### Testing

**Read [`docs/testing.md`](docs/testing.md) before testing anything.** Short version:

```bash
./flutter/bin/flutter analyze lib test integration_test
./flutter/bin/flutter test                 # unit tests (~25 s, no device needed)
scripts/test-navidrome.sh up               # throwaway Navidrome on :4534 (podman)
scripts/test-linux.sh                      # Linux integration tests: Xvfb + null audio in a container
scripts/test-android.sh                    # Android integration tests: headless emulator (-no-window)
```

- **The user's laptop has the Android SDK, NDK, JDK 17, adb and the emulator** (`~/Android/Sdk`,
  AVD `melodize_test`; no Android Studio, none needed). Never claim Android can't be built or tested
  there: run `scripts/test-android.sh`. Cloud sessions have no Android SDK, emulator or podman;
  there, run only analyze + unit tests and say the integration tests need the user's machine.
- Both runners are headless: nothing opens on the user's desktop and nothing plays on the speakers.
  Don't run integration tests with plain `flutter test -d linux` on the host (a window pops up, audio
  plays, and it uses the user's real app data).
- Tests only ever use the throwaway server. Never point any test at a production server.

## Architecture

### Audio core (`lib/core/audio/`) — the heart

Playback logic is deliberately split into pure, unit-testable classes plus one integration monolith:

- **`PlaybackQueue`** (`playback_core.dart`) — queue model: songs, current index, `PlaybackMode` (normal/shuffle/smartShuffle), reorder/insert/remove. `reorder()` expects Flutter's ReorderableListView semantics (newIndex pre-decremented for downward moves).
- **`PlaybackPlanner`** (`playback_core.dart`) — takes a queue and returns a reordered one. Heard songs + current always stay at the front; only the *upcoming* segment is reordered. Shuffle is seeded (stable seed derived from content when none given).
- **`TransitionPolicy`** (`playback_core.dart`) — plans 1–3 upcoming transitions using companion analysis: auto crossfade duration from BPM/energy/tail silence, phrase-boundary and vocal-aware fade starts, beat-grid-aligned starts, DJ-blend eligibility (BPM ±15 % + Camelot key distance ≤ 2).
- **`SmartShuffleEngine`** — `BpmCache` (bpm/key/energy/phrases/tail silence per song, with an `isEstimated` flag), `buildBpmCache()` (estimates from genre when no real data), `orderSongs()` (entry point), `buildDjArc()` (energy-curve warm-up → peak → cool-down). Three auto-detected tiers: Full DJ (companion data), Partial DJ (Deezer BPM), Simple DJ (genre estimates only).
- **`MelodizeAudioHandler`** (`audio_handler.dart`, ~2.8k lines) — the integration point: `extends BaseAudioHandler` (audio_service). Owns the just_audio player, keeps a **virtual order** mapping over the physical just_audio playlist (shuffle reorders virtually; queue edits translate virtual ↔ physical indices — see `_insertIntoVirtualOrder`/`_removePhysicalIndicesFromVirtualOrder`). The virtual order is also handed to just_audio as a `FixedShuffleOrder` (`fixed_shuffle_order.dart`) so the player's natural auto-advance lands on the planned song instead of physical index + 1. Implements two transition mechanisms: volume crossfade on the main player, and companion-**rendered** transition mixdowns played on a second deck (`_prepareRenderedTransition`/`_startRenderedTransition`). Also: scrobbling (50 % or 4 min), sleep timer, MPRIS setup, desktop keyboard shortcuts, handler disposal rules (Linux disposes on detach; Android keeps the handler for background audio).

UI code never touches the handler directly: it reads provider streams and calls handler methods.

### Wiring (`lib/core/providers.dart`)

Every Riverpod provider lives here (~2.4k lines); don't define providers in feature files. Key patterns:

- `AudioHandlerNotifier` (`StateNotifier<MelodizeAudioHandler?>`) exposes the handler; `main.dart` overrides it with a `createAudioHandler()` instance created before `runApp`.
- Handler inputs are pushed via `ref.listen` in `_StartupRouter` (main.dart): `serverConfigProvider` → `setConfig`, prefs → `setStreamQuality`, `companionAnalysisProvider` → `setCompanionAnalysis`, `companionAudioApiProvider` → `setCompanionAudioApi`, `downloadedPathsProvider` → `setDownloadedFiles`.
- Playback UI state comes from stream providers (`currentSongStreamProvider`, `playerStateStreamProvider`, `positionStreamProvider`, `queueSnapshotStreamProvider`, `shuffleModeStreamProvider`, …) that mirror handler streams — all updates flow handler → stream → UI, never through Riverpod state.
- `serverConfigProvider` (FutureProvider) doubles as the startup router: loading → spinner, error/null → `SetupScreen`, data → `MainShell`.

### Data

- **drift/SQLite** (`lib/core/db/database.dart`): `CachedSongs` (library cache incl. download state), `PlayHistory` (deliberately stores artist/title strings, not IDs, so Deezer recommendations survive server switches), `ServerConfig` (single active), `DownloadQueue` (persisted local-download queue: resumed on restart, failures kept with their reason), `LyricsCache`, plus recommendation feedback: `PendingLikes`, `DismissedRecs` ("Not interested"), `RecImpressions`, `MoreLikeThisTaps`; `PlayHistory` also records listen length and skips. Schema v7; migrations in `MigrationStrategy.onUpgrade`. Singleton via `AppDatabase()`.
- **Playlists**: Navidrome playlists, edited through `PlaylistActions` (providers.dart), which picks the fewest Subsonic calls (`planSongChange` in `lib/core/playlists/playlist_edits.dart`; reorders use `createPlaylist?playlistId=…`) and reloads from the server. `PlaylistCache` keeps the last list and song order in `melodize_playlists.json` for offline use. Smart playlists and other users' playlists are read-only (`Playlist.isEditableBy`).
- **APIs** (`lib/core/api/`): `SubsonicClient` (MD5-salted auth), `NavidromeNativeClient` (Navidrome's own REST API, used to purge songs a rescan flagged as missing after a delete), `CompanionAudioApi` (analysis cache fetch, rendered-transition jobs, downloads with auth headers), `DeezerClient` (public API + ARL session validation), `LrcLibClient` + `lyrics_ovh_client.dart` (multi-provider lyrics fallback).

### Recommendations

`recommendationsProvider` (providers.dart) runs the pure-Dart taste model in `lib/core/recs/taste_model.dart`: likes, plays, skips, "Not interested" and "More like this" become per-artist affinity; seed artists' Deezer radios are ranked and sampled. `recommend()` throws `RecsFailure` subclasses that the provider maps to `RecsError` text, never an empty list. Quality is measured by `test/recs/recommendation_quality_test.dart` (simulated listeners) and `test/live/recommendations_real_test.dart` (a copy of real history); run both after changing weights. `test/live/` needs the throwaway server's env: `eval "$(scripts/test-navidrome.sh env)"` first.

### Platforms

- **Android**: `audio_service` provides MediaSession/lock-screen; edge-to-edge UI (Linux skips it); clamping scroll physics.
- **Linux**: media_kit/mpv backend (just_audio_media_kit, `prefetchPlaylist = true` for gapless); MPRIS2 via `lib/core/linux/linux_mpris.dart` (playerctl/keyboard shortcuts); bouncing scroll physics; handler disposed on app detach.
- **Platform branching**: use `isDesktopPlatform` / `isMobilePlatform` from `lib/core/utils/platform_info.dart` instead of raw `Platform.isLinux` / `Platform.isAndroid` checks.
- Downloads live in `melodize_downloads/` under the app storage dir (`core/utils/platform_dirs.dart`); layout rules in `core/downloads/download_files.dart`. A local download is complete only when audio **and** cover (`<id>.cover.jpg`) are saved; lyrics are cached best-effort. Files are written as `.part` and renamed when complete. `DownloadNotifier` (providers.dart) owns the queue, reports results through `downloadNoticeProvider` (one summary per batch), and on startup un-marks downloads whose file vanished, resumes the persisted queue and backfills missing covers. `downloadedPathsProvider` feeds the audio handler so songs from any view play from disk.

### UI

`lib/features/` (home, library, player, search, settings, setup, shell) + `lib/shared/` (widgets, theme, utils). Theming: `AppTheme` with `DynamicColorBuilder` + `DynamicSchemeVariant.expressive`; Now Playing derives accent colors from album art via `palette_generator` (`dominantColorProvider`/`currentAccentColorProvider`). `docs/design.md` holds the visual conventions; open polish items are in `docs/roadmap.md`.

## Gotchas

- `PlaybackQueue.reorder` uses Flutter's adjusted indices — a plain list-move is a bug; the current song must keep its logical position unless it is the moved item (see the comment block in `removeAt`/`reorder`).
- The audio handler deliberately keeps shuffle state internal (virtual order, seeds, generations). Queue edits during shuffle are generation-guarded (`_recalculateShuffleOrderImpl(int generation)`).
- Crossfade and rendered transitions have their own state machines with generation counters; the safest change is usually inside `_startCrossfadeFadeOut`/`_prepareRenderedTransition`, never the outer call sites.
- Smart-shuffle behavior is pinned by regression tests (`smart_shuffle_queue_regression_test.dart`, `shuffle_edge_cases_test.dart`, `shuffle_stress_test.dart`) — run them after any change to `PlaybackQueue`, `PlaybackPlanner`, or the shuffle engine.
- `/melodize/` at the repo root is a gitignored accidental project copy; `./flutter/` is the gitignored SDK. Neither is part of the repo.
- `./flutter/bin/flutter analyze` at the repo root also walks those two ignored copies and reports thousands of bogus errors — analyze `lib test` to get a meaningful result.
- Never publish a Linux tarball from a plain host build: this laptop's Gentoo glibc is built with `-march=native`, so every executable linked here is tagged x86-64-v4 and won't start on CPUs without AVX-512 ("CPU ISA level is lower than required"). `scripts/build-linux-release.sh` builds in a container; `package-linux-release.sh` refuses bundles needing > x86-64-v2 or glibc > 2.35. Set `FLUTTER_SDK=` when running from a worktree (the SDK only lives in the main checkout).
- No silent fallbacks: don't turn a failure into `[]`, `null` or a default. Let providers throw and render `ErrorNotice` (`lib/shared/widgets/error_notice.dart`) in the `error:` branch, or call `AppErrors.report(...)` (`lib/core/errors/app_errors.dart`) for failures with no screen to show them; MainShell turns those into error snackbars. Keep only fallbacks that are features (cached library/lyrics offline, live crossfade when a rendered transition fails).
- Version bumps: `pubspec.yaml` `version:` (e.g. `1.12.2+88`); releases are cut with `chore: release vX.Y.Z` commits.
