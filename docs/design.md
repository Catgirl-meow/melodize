# Design conventions

Melodize follows Material 3 Expressive. These rules keep screens consistent; check new UI against
them.

## Color

- `AppTheme` builds light and dark schemes with `DynamicSchemeVariant.expressive`; on Android 12+
  the seed comes from the wallpaper (`DynamicColorBuilder`).
- Now Playing, the queue and the mini player take an accent from the current cover
  (`palette_generator`, `currentAccentColorProvider`); `foregroundAccentColor()` keeps it readable
  on the active brightness.
- Transparency: `.withValues(alpha:)`, never the deprecated `.withOpacity()`.
- `AppTheme.schemeFor()` fills the surface-container tones that Android's wallpaper scheme leaves
  unset (they default to `surface`, which made cards, grouped settings and cover placeholders
  invisible). Always build themes through it.
- Now Playing's gradient fades into `scheme.surface`, not pure black or white.

## Shape

| Element | Radius |
|---|---|
| Cover thumbnails (`CoverArtImage`, always use it; `externalUrl:` for Deezer art) | 8 |
| Grid album covers (`AlbumGridTile`, Library and artist pages) | 12 |
| Quality badges (FLAC, MP3) | 8 |
| Cards, banners | 16 |
| Grouped settings sections (`GroupedSection`) | 24 outer, 4 inner, 2 px gaps; a held tile rounds to 20 |
| Bottom sheets (theme default; no hand-made `Material(borderRadius:)`) | 28 top |
| Floating dock | 16, selection pill 19 (a stadium on its 38 px height) |
| Floating mini player | paused: 28 pill with a round thumbnail; playing: 16 card with a 10 thumbnail |
| Classic mini player | top corners 24 paused / 16 playing; thumbnail 21 / 10; tonal play button 22 → 14 |
| Now Playing play button | paused: 72 circle; playing: 84 × 72, radius 22; pressed 16. Previous/next: tonal circles, 14 pressed (`MorphButton`) |

## Type

Use the theme's text styles, never a raw `fontSize:`. Emphasized styles
(`AppTheme.emphasized(context)`) are the regular scale with a heavier weight and tighter tracking;
keep them for the few things that should stand out. Body text stays regular.

| Text | Style |
|---|---|
| Top-level tab titles (Home greeting, Library, Settings) | `AppTheme.pageTitleStyle` (emphasized `headlineMedium`) |
| Now Playing song title | emphasized `headlineSmall` |
| Home feed sections | emphasized `titleLarge` |
| List sections on search, detail pages and the queue | `SectionHeader`: emphasized `titleMedium` + muted count |
| Quality badges | emphasized `labelSmall` |
| Home carousel cards | `AppTheme.cardTitleStyle` / `cardSubtitleStyle` (the carousel height is computed from them) |
| Settings group labels | `labelLarge` in `primary` |
| Detail-page header titles | `headlineSmall` bold |

## App bars

- Top-level tabs: a 64 px bar with the bold page title, no collapsing. Large or collapsing bars
  on top-level tabs were tried and dropped (they don't fit the app).
- Sub-pages (Settings pages, Downloads, Downloaded songs): `SliverAppBar.medium`.
- Album and playlist detail screens: a full-bleed cover-art `SliverAppBar` with
  `flexibleSpace`. Intentional; keep it.
- The artist page has its own portrait hero (see Artist page below).
- Home has no collapsing bar. M3's medium and large bars bottom-align the title, which left a
  ~100 px gap under the Android status bar (tried and reverted in v1.9.9). A second attempt must
  move the title inside the flexible space.

## Library

`lib/features/library/library_screen.dart`, views in `library_views.dart`.

- **Phone:** the 64 px title bar (Search, tonal + for New playlist), then single-select chips:
  All, Playlists, Albums, Artists, Songs. The chip used last is remembered (`libraryView`).
  Views are built on first visit and kept, so switching chips keeps scroll positions.
- **All (overview):** four pinned collections in a 2-column grid (4 at ≥ 700 px), each with an M3
  Expressive icon shape: Liked songs (cookie), Downloaded (pill), Recently added (rounded square),
  Shuffle all (circle). Then shelves under `titleLarge` bold headers with See all: Playlists
  (a dashed New playlist tile first, then most recently updated), Recently added albums, and
  Artists (most played locally). Everything comes from the cached library, so it works offline.
- **Lists:** a sort row (sort button left, count right, grid/list toggle for Albums and
  Playlists). Playlists you can't edit (Navidrome smart playlists, other users') carry a lock.
- **Search** filters the current chip; on All it searches playlists, artists, albums and songs.
- **Multi-select:** long-press a song; `SongSelectionAppBar` (secondary container) replaces the
  title bar with Add to playlist, Play next, Add to queue and an overflow (Download, Select all).
- **Wide (≥ 900 px):** a 288 px sidebar (Overview, Liked songs, Downloaded, Recently added,
  Albums, Artists, Songs, then every playlist) beside the content. Songs dragged from the content
  can be dropped on a playlist in the sidebar (`SongDragScope`). The sidebar alone says Library;
  every pane opens with the same 64 px title bar naming what it shows (Overview, Songs, Liked
  songs, ...; `collectionSliverAppBar` gives collection pages that bar as panes and the medium
  bar as pushed pages). Typing in the sidebar search on a collection pane moves to Overview;
  focusing it doesn't. Narrowing below the breakpoint with a collection or playlist open
  opens it as a page.

## Playlists

- The playlist page and collection pages (Liked songs, Recently added) use `PlayButtonGroup`:
  a wide Play pill and square tonal buttons, like the artist page. Playlist: Shuffle, Add songs,
  Download; Edit and ⋮ (Rename, Duplicate, Delete) sit in the header's toolbar.
- Editing happens on its own screen (rename, description, remove with Undo, drag handles) and is
  sent on Done in as few requests as possible (`planSongChange`).
- "Add to playlist" is one sheet everywhere (song ⋮, album header, queue, selections): playlists
  already holding the song start ticked; New playlist sits at the top.

## Detail pages

Album, playlist and collection pages (Liked songs, Recently added) share `PlayButtonGroup`:
a wide Play pill, square tonal Shuffle, then the page's own actions and Download. Play and
Shuffle stay on the page. Album tracks show the track number in the cover slot.

Pages pushed above the shell (album, playlist, artist, artist songs, collections, Downloaded
songs) carry `PageMiniPlayer` as their `bottomNavigationBar` while a song is loaded: the
shell's mini player in the user's style (floating card, or the classic bar continuing into the
system navigation inset), opening Now Playing as a route above the page so Back returns there.
As a pane of the wide Library (first route) a page shows none; the shell's is on screen.

## Artist page

`lib/features/library/artist_detail_screen.dart`, sections in `lib/features/library/artist/`.

- **Tint:** the page re-seeds the theme (`AppTheme.seeded`, vibrant variant so the buttons keep the photo's hue) from the artist
  photo's palette, so every artist page has its own colours.
- **Hero:** the photo (server `getArtistInfo2` image, then Deezer, then the artist cover art) in
  the 9-lobe `CookieShape` over a blurred copy of itself; `displaySmall` w800 name, top two
  genres as chips, "N releases · N songs · runtime". The hero is sized to its content (the name
  may wrap); collapsed it becomes a bar with a small portrait, Shuffle and Play.
- **Actions:** a button group: a 64 px Play pill, then square tonal Shuffle, Artist radio and
  Download all (corner radius ≈ 31 % of the height).
- **Sections** sit in 28 px containers or under `titleLarge` bold titles, in this order: Your
  listening, Popular, Latest release, Discography, Not in your library, Fans also like, About,
  All songs. A section with no data is hidden; a failed request shows a compact `ErrorNotice`;
  online-only sections (Deezer, bio, similar) hide while the device is offline.
- **Discography:** filter chips by release type, a sort menu, and a `CarouselView.weighted`
  (5 : 3 : 1) that switches to a grid on request or for two releases or fewer.
- **All songs** is its own page (search, sort chips, multi-select), not an inline list.
- **Wide (≥ 900 px):** a 380 px identity pane (portrait, name, actions, listening) beside the
  content; Popular sits next to Latest release and the discography is always a grid.

## Motion

Every UI animation uses a token from `lib/shared/theme/motion.dart`, never its own duration and
curve:

| Token | Timing | Use for |
|---|---|---|
| `Motion.spring` | 500 ms, slight overshoot | shapes that answer a touch (play button, mini player corners, pressed tiles, the like heart) |
| `Motion.emphasized` | 500 ms | large shape or layout changes that stay on screen |
| `Motion.enter` | 400 ms, emphasized decelerate | things arriving (Now Playing opening, Home sections, banners) |
| `Motion.exit` | 200 ms, emphasized accelerate | things leaving (Now Playing closing, dismissals) |
| `Motion.glide` | 300 ms, standard decelerate | settling after a gesture, the dock pill, lyric auto-scroll |
| `Motion.standard` | 300 ms | small state changes |
| `Motion.short` | 150 ms | fades, icon swaps, rotations |

Home sections enter with a staggered fade and slide on `Motion.enter`. The progress line on Now
Playing and the classic mini player is a wave (`WavySlider`) that moves only while audio plays and
stays flat under the system's reduce-motion setting (`Motion.reduced`). Scroll physics follow the
platform: bouncing on desktop, clamping on Android.

## Haptics

Android only, behind Settings → Appearance → Haptic feedback (on by default). Call
`Haptics.tap/tick/lift(ref)` from `lib/core/utils/haptics.dart`, never `HapticFeedback`
directly, and only for the user's own touches: play/pause (tap), skip, seek grab and release,
shuffle, repeat and switches (tick), swiping a song out of the queue (tap). Nothing vibrates on
its own.
