# Installing Melodize

You need a running [Navidrome](https://www.navidrome.org/) (or another Subsonic-compatible
server). On first start, Melodize asks for its URL, your username and your password.

## Android

Android 8.0 or later. Download `app-release.apk` from
[Releases](https://github.com/Catgirl-meow/melodize/releases) and install it (allow installs from
your browser or file manager when asked). Updates install over the old version and keep your
settings and downloads.

## Linux

Two tarballs: `linux-x64` for ordinary PCs and `linux-arm64` for aarch64 devices (Linux phones
such as postmarketOS or Arch Linux ARM ones, Raspberry Pi 4/5 with a 64-bit OS, other ARM
boards). Both need glibc 2.35 or newer (Ubuntu 22.04 era); musl distros are not supported.

Melodize plays audio through **libmpv**, so install it first:

| Distro | Command |
|---|---|
| Debian / Ubuntu 22.04+ | `apt install libmpv2` |
| Fedora | `dnf install mpv-libs` |
| Arch | `pacman -S mpv` |
| Gentoo | `emerge media-video/mpv` |

Then unpack the release and run it:

```sh
mkdir -p ~/melodize
tar -xzf melodize-*-linux-x64.tar.gz -C ~/melodize --strip-components=1   # or ...-linux-arm64.tar.gz
~/melodize/melodize
```

The archive holds a `bundle/` folder; `--strip-components=1` unpacks its contents straight
into `~/melodize`. Keep the `lib/` and `data/` folders next to the `melodize` executable.

If it fails to start, GTK 3 is missing (`apt install libgtk-3-0` or `pacman -S gtk3`).
Settings, the library cache and downloads live in `~/.local/share/com.catgirl.melodize/`.
Playback shows up in MPRIS, so `playerctl` and your desktop's media keys work.

## Building from source

Flutter 3.44 (the repo expects it at `./flutter/`, but a system Flutter works too).

| Target | Needs | Command | Output |
|---|---|---|---|
| Android | Android SDK | `flutter build apk` | `build/app/outputs/flutter-apk/` |
| Linux | GTK 3 headers, CMake, Ninja, clang, libmpv-dev | `flutter build linux --release` | `build/linux/x64/release/bundle/` |

`scripts/package-linux-release.sh [x64|arm64]` packs the Linux bundle into the release tarball;
`scripts/build-linux-release.sh` builds the x64 one in an Ubuntu 22.04 container. Flutter cannot
cross-compile Linux arm64 from x64, so the arm64 tarball is built natively by the
`Linux arm64` GitHub Actions workflow (`.github/workflows/linux-arm64.yml`), which attaches it
to every published release. On an arm64 machine, `flutter build linux --release` writes to
`build/linux/arm64/release/bundle/`.

## Deezer

Recommendations, Deezer search and 30-second previews use Deezer's public API and need no
account. Downloading full FLAC tracks into your library needs the
[companion](companion.md) and a Deezer HiFi account:

1. Log in at [deezer.com](https://www.deezer.com) in a desktop browser.
2. Open DevTools, then **Application → Cookies**, and copy the value of the `arl` cookie.
3. Paste it into **Settings → Deezer → Connect account**.

Melodize checks the ARL and shows a banner on Home when it expires.

## Keyboard shortcuts (Linux)

| Key | Action |
|---|---|
| `Space` | Play / pause |
| `N` / `P` | Next / previous |
| `L` / `H` | Seek forward / back 5 s (`Shift` for 30 s) |
| `0` | Back to the start of the song |
| `K` / `J` | Volume up / down |
| `M` | Mute |
| `S` | Cycle shuffle mode |
| `R` | Cycle repeat mode |

Shortcuts are ignored while a text field has focus or Ctrl, Super or Alt is held.
