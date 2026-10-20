# Lyricsflow

Full-screen, Apple Music–style **live synced lyrics** for Spotify and Apple
Music. Choose Spotify, play Apple Music inside Lyricsflow, or follow the local
Music app on Apple platforms. A Flutter app for Windows, macOS and Android (iOS and Linux
scaffolding present) plus a small PowerShell terminal version.

- Plain, distraction-free screen: just the lyrics over a slowly moving,
  blurred album-art background.
- The current line is centred; each word fills left→right with a soft glow as
  it's sung.
- Hidden edge panels: **left** = now playing + controls, **right** = lyrics
  versions / up next / recently played.

Lyrics are fetched at runtime from [lrclib.net](https://lrclib.net) (free,
no key). Nothing lyric-related is stored in this repo.

The repo also contains **[audio-sync](audio-sync/README.md)**: synchronized
multi-room audio across the Mac, the Windows PC and the Android phone using
[Snapcast](https://github.com/snapcast/snapcast). It is a separate set of
scripts and tray apps for now; moving forward it will be merged into the
Lyricsflow app (see [audio-sync](#audio-sync)).

---

## Repository layout

```
.
├── app/                   Flutter app (the main thing)
│   ├── lib/               all app code — see "Architecture"
│   ├── test/              unit + widget tests
│   ├── tool/              make_icons.dart (icon masters from the artwork)
│   ├── windows/ macos/ …  platform runners (mostly `flutter create` output)
│   │   └── windows/installer/lyricsflow.iss   Windows installer (Inno Setup)
│   ├── run.ps1            run helper (Windows) that reads the client ID from ../.env.local
│   └── run.sh             same for macOS / Linux
├── audio-sync/            multi-room audio (Snapcast) — to be merged into the app
├── lyricsflow-terminal.ps1 terminal version (Windows media controls + lrclib)
├── CHANGELOG.md           release notes (one section per version)
├── .env.local             YOUR secrets — git-ignored, never commit
└── README.md
```

---

## Setup (Windows)

### 1. Tooling

| Need | How |
|---|---|
| Git | `winget install Git.Git` |
| Flutter (stable) | `git clone -b stable https://github.com/flutter/flutter.git C:\src\flutter` and add `C:\src\flutter\bin` to PATH |
| Visual Studio Build Tools + C++ workload + ATL | `winget install Microsoft.VisualStudio.2022.BuildTools --override "--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.ATL --includeRecommended"` (ATL is needed by the secure-storage plugin) |
| Inno Setup (only to build the installer) | `winget install JRSoftware.InnoSetup` |
| Windows **Developer Mode** | `start ms-settings:developers` → on (plugins need symlinks) |

Check with `flutter doctor` — the *Windows* and *Visual Studio* rows must be ✓.

### 2. Spotify app (free)

1. <https://developer.spotify.com/dashboard> → **Create app**, select **Web API**.
2. Redirect URIs, exactly: `http://127.0.0.1:8888/callback` (desktop: loopback
   server) and `lyricsflow://callback` (Android / iOS: the browser hands the
   login straight back to the app via `flutter_web_auth_2`)
3. Copy the **Client ID**. (The secret is **not** needed — the app uses PKCE.)
4. Development-mode apps only work for users added under *User Management*
   in the dashboard. Playback control (play/pause/seek/volume/skip) needs
   **Spotify Premium**.

### 3. `.env.local` (repo root, git-ignored)

```
SPOTIFY_CLIENT_ID=your_client_id_here
```

### 4. Run

```powershell
cd app
flutter pub get
.\run.ps1            # debug
.\run.ps1 -Release   # smooth, what you'd normally use
```

Or build an exe:

```powershell
flutter build windows --release --no-tree-shake-icons --dart-define=SPOTIFY_CLIENT_ID=<id>
# -> build\windows\x64\runner\Release\lyricsflow.exe
```

> `--no-tree-shake-icons` is **required** in release builds — see *Gotchas*.

First launch shows **Connect Spotify** → browser login → back to the app.
The refresh token is kept in the OS secure store; you'll be asked to log in
again only when the requested scopes change, or after you log out
(Settings → Account). Logging out or switching account opens Spotify's
account chooser (`show_dialog=true`) instead of reusing the browser session.

## Setup (macOS)

1. Xcode (App Store) + command-line tools: `xcode-select --install`, then
   `sudo xcodebuild -runFirstLaunch`. CocoaPods if Flutter asks for it
   (`brew install cocoapods`).
2. Flutter (stable) on PATH; `flutter doctor` must show the *Xcode* row ✓.
   **Xcode 27 requires Flutter 3.44.8 or newer** for universal macOS builds.
   Older Flutter versions incorrectly report missing architectures even when
   the framework contains both `arm64` and `x86_64`. Update the stable SDK with
   `flutter upgrade` before building ([upstream fix](https://github.com/flutter/flutter/pull/188625)).
3. For Spotify, use the same Spotify app and `.env.local` as on Windows
   (redirect URI `http://127.0.0.1:8888/callback`). For Apple Music only, no
   Spotify client ID is needed; follow the [Apple Music setup](docs/apple-music.md).
4. Run:

   ```bash
   cd app
   flutter pub get
   ./run.sh             # debug
   ./run.sh --release   # release
   ```

   Or build an app bundle:

   ```bash
   flutter build macos --release --no-tree-shake-icons --dart-define=SPOTIFY_CLIENT_ID=<id>
   # -> build/macos/Build/Products/Release/Lyricsflow.app
   ```

On macOS: settings are also in the app menu (**Settings… ⌘,**), full screen
is the green button / **⌃⌘F** / Esc to leave, and two-finger trackpad swipes
open the side panels.

### Apple Music

Choose a source on the connection screen or under **Settings → Account**.
The **Lyricsflow player** uses native MusicKit (macOS 14+, iOS 15+) and includes
catalog search. **Music app** follows playback in the separate local app (macOS
12+, iOS 15+). Spotify remains available alongside both modes.

See [Apple Music setup and verification](docs/apple-music.md) for developer
registration, signing, permissions, supported controls, and device checks.

### Terminal version

```powershell
powershell -ExecutionPolicy Bypass -File .\lyricsflow-terminal.ps1   # Ctrl+C to quit
```

Reads track + position from Windows media controls (SMTC), no Spotify login.

---

## Using the app

| Action | How |
|---|---|
| Left panel (cover, seek, prev/play/next, volume, like, full screen) | Move pointer to the left edge · two-finger swipe right |
| Right panel (Lyrics versions · Up next · Recent) | Pointer to right edge · two-finger swipe left |
| Close a panel | Move away · swipe it back out (auto-closes 3.5 s after a swipe-open) |
| Full screen ↔ window | F11 · Esc (leaves only) · double-click background · panel button · window maximize |
| Play/pause · next · previous | Space · → · ← |
| Jump to a line | Scroll the lyrics, click a line (seeks; view re-follows after 3.5 s) |
| Mute / volume | Click speaker icon · hover it for the slider |
| Time left ↔ total | Click the times under the progress bar |
| Play from lists | Click a song in Up next (skips forward to it) or Recent |
| Pick another lyrics version | Right panel → Lyrics (choice is remembered per track) |
| Settings | Gear button in the left panel · Ctrl+, · right-click the lyrics · Esc closes |
| Music source, account, disconnect | Settings → Account |
| Search and play Apple Music inside Lyricsflow | Lyricsflow player → Search Apple Music |

---

## Architecture (for picking up the codebase)

All logic lives in `app/lib/`:

| File | Responsibility |
|---|---|
| `main.dart` | App entry, window setup (window_manager), `LyricsScreen` state: polling the active provider every 1.5 s, picking the active line every 50 ms, global keyboard handler, double-click/swipe detection, full-screen switching + content zoom, wiring panels. Also provider/account selection, the settings overlay, settings that need more than a rebuild (wakelock, re-timing lyrics, remembered window size), one-finger touch swipes, and pausing polling while the app is hidden (`AppLifecycleListener`). Also `log()` → `%TEMP%\lyricsflow.log`. |
| `spotify.dart` | `SpotifyClient`: PKCE login (desktop: loopback HTTP server on 127.0.0.1:8888; Android/iOS: `flutter_web_auth_2` with `lyricsflow://callback`), token refresh (refresh token kept by `TokenStore`), profile (`/me` → `SpotifyProfile`, Premium check), cancellable login, `nowPlaying()` (`/me/player`), playback commands, volume, queue, recently played, Liked Songs. Shared playback models live in `playback/models.dart`. |
| `playback/` | Shared playback models/capabilities, provider picker, session controller, and artwork decoding. Source transitions invalidate stale responses and pause only the owned player. |
| `apple_music/` | Native channel adapter and catalog search UI. The Swift implementation lives in `app/packages/lyricsflow_musickit/`. |
| `lyrics.dart` | lrclib fetch (`/api/get` + 2 searches in parallel), ranking (`rankLyrics`: duration ±3 s → native script → closest duration, de-duplicated), LRC parsing (incl. enhanced `<mm:ss>` word stamps), **word-timing estimation**, script detection, HTML-entity decoding. Pure Dart, unit-tested. |
| `lyrics_view.dart` | The lyrics UI: centred auto-scroll (`Scrollable.ensureVisible`), distance blur/dim, per-frame active line (`Ticker`), per-word sweep (`ShaderMask`) + glow, instrumental dots, user-scroll "browsing" mode and click-to-seek. |
| `panels.dart` | `EdgePanel` (hover/swipe side panel), `NowPlayingPanel` (left), `RightPanel` with tabs, volume control. |
| `token_store.dart` | `TokenStore`: Spotify refresh token in the OS secure store (`flutter_secure_storage`; legacy keychain on macOS so no provisioning profile is needed), migrating older logins out of shared_preferences, falling back to them if the secure store is unavailable. |
| `album_background.dart` | "Living" background: blurred, rotating copies of the cover + saturation/lift colour matrix + film-grain dithering. |
| `progress_line.dart` | 1-physical-pixel progress hairline with a twinkling tip (`CustomPainter`, no rebuilds). |
| `settings.dart` | `Settings` (immutable, every preference + defaults, tolerant JSON), `SettingsController` (live updates, debounced save to shared_preferences), `AppSettings` (InheritedNotifier; widgets read `AppSettings.of(context)`). |
| `settings_screen.dart` | Settings overlay: Lyrics, Fonts, Background, Panels, Window, Account sections. |
| `soft_widgets.dart` | Shared "no hard edges" controls (`SoftIconButton`, `SoftHoverTile`, `SoftTabs`, `SoftSwitch`, `SoftTextButton`, slider theme); follow the glow / solid button setting. |

### Data flow

```
Timer 1.5s ─► active MusicClient.nowPlaying() ─► _now (NowPlaying)
                  │ track changed?
                  ├─► fetchLyricsOptions() ─► _options ─► _lines (selected version)
                  ├─► queue()/recentlyPlayed() ─► right panel (if supported)
                  └─► isLiked() (if supported)
Timer 50ms ─► _tick(): active line index from _now.positionMs + _leadMs
Ticker (active line only) ─► word progress every frame from position()
```

### Word timing (lrclib is usually line-synced only)

Each line spans from its timestamp to `nextLine − 150 ms` (capped at a slow
pace before long instrumental breaks). That span is split across words by
weight `0.6 + syllables` (+1.0 for the last word), with silent gaps after
`, ; : –` (1.2) and `. ! ? …` (2.0). Syllables = vowel groups for Latin,
grapheme clusters otherwise; CJK is split per character. Exact word stamps
are used when an upload has them. The pause and last-word weights are
`WordTiming` (Settings → Lyrics → Word timing); the global offset is
Settings → Lyrics → Timing offset (default +100 ms).

### App icon

The artwork is `app/assets/icon/source.png` (chrome glyph on white).
`dart run tool/make_icons.dart` cuts it out (transparent background, no white
fringe), builds the masters in `assets/icon/` and the multi-size Windows
`app_icon.ico`; `dart run flutter_launcher_icons` then generates the Android
(adaptive + themed monochrome), iOS and macOS icons. After running it, revert
its unwanted edit to `ios/Runner.xcodeproj/project.pbxproj`
(`ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS` must stay `YES`).

### Spotify scopes

`user-read-currently-playing user-read-playback-state user-modify-playback-state
user-read-recently-played user-library-read user-library-modify
user-read-email user-read-private` (the last two for the account section)
Changing `_scopes` automatically forces one re-login (stored scopes mismatch).

---

## Gotchas / decisions worth knowing

- **Release icons:** icon tree-shaking strips *all* Material icons from this
  app (font shrinks to ~1 KB, buttons render blank). Use
  `--no-tree-shake-icons` with `flutter build`. The launchers use
  `flutter run --release`, which preserves icon fonts without this flag;
  `flutter run` does not accept `--no-tree-shake-icons`.
- **Spotify API, Feb 2026 change:** Liked Songs use `/me/library` +
  `/me/library/contains` with `uris=spotify:track:…`; the old
  `/me/tracks{,/contains}` with `ids=` no longer works.
- **Keyboard:** handled globally via `HardwareKeyboard.instance.addHandler`.
  Focus-bound `Shortcuts`/`CallbackShortcuts` stop working as soon as a panel
  button/slider/tab takes focus.
- **Window / full screen (window_manager on Windows):**
  - The runner's show-on-first-frame is disabled in
    `windows/runner/flutter_window.cpp`; Dart shows the window already full
    screen (otherwise a white strip / mis-sized surface appears).
  - The window is created screen-sized then made full screen, so leaving full
    screen restores a real, visible frame (a never-shown frame made the app
    invisible).
  - Windows has no full-screen animation and per-frame `setBounds` stutters;
    the window switches instantly and only the **content** zooms
    (`_zoomed()` in `main.dart`).
  - Window calls are wrapped in a timeout so a hung call can't block toggling.
- **Soft edges everywhere:** `BackdropFilter` and `ShaderMask` both leave a
  faint hard boundary on this renderer, so soft shapes are drawn as blurred
  `BoxShadow`s. Translucent text colour double-draws overlapping glyphs
  (bright dots in Devanagari) — words are drawn opaque and faded as a layer.
- **Background banding:** fixed by a tiled noise texture; its pixels must be
  *premultiplied* or the grain renders as full-strength static.
- **Layout traps:** anything with `OverflowBox` inside the scrolling left
  panel needs an explicit height.
- **Brightness:** the app never changes it. Dimming on dark backgrounds comes
  from Windows "Change brightness based on content" / AMD Vari-Bright.
- **macOS specifics** (`_nativeFullScreen` in `main.dart`): native full screen
  is animated and restores the windowed frame itself, so the Windows
  content-zoom and `setBounds` workarounds are skipped; the app starts
  windowed and enters full screen after the window is shown (a hidden window
  can't). The runner starts the window hidden (`hiddenWindowAtLaunch`) so
  Dart shows it once sized. The template's *Preferences…* menu item is renamed
  *Settings…* and forwarded to Dart over the `lyricsflow/menu` channel,
  because the native menu eats ⌘, before Flutter sees it. The app is not
  sandboxed so it can manage the audio services
  ([ADR](docs/adr-host-management.md)); direct download only, no Mac App Store.

---

## Releases

Builds are made locally (no CI). To release:

1. Move the *Unreleased* entries in `CHANGELOG.md` into a version section.
2. Set `version:` in `app/pubspec.yaml` to `<version>+<build>`, e.g.
   `1.1.0+2`. Always raise the build number: it is the Android
   `versionCode`, and Android refuses to update to a lower one.
3. Run `flutter analyze` and `flutter test`, then build each platform
   (`--release --no-tree-shake-icons --dart-define=SPOTIFY_CLIENT_ID=<id>`):
   Windows installer (below), `flutter build apk` / `flutter build appbundle`
   (signed, see below), and `flutter build macos` on a Mac.
4. Commit, then tag: `git tag v<version> && git push origin v<version>`.

### Android signing

The upload keystore lives outside the repo in
`%USERPROFILE%\.lyricsflow\upload-keystore.jks`, with a copy of its
`key.properties`. **Back both up somewhere safe:** a Play Store app can only be
updated with the same key. `app/android/key.properties` (git-ignored) points
local release builds at it; without that file release builds fall back to the
debug key. A release-signed APK can't be installed over a debug-signed one:
uninstall the old one first (that clears its login).

### Windows installer (local)

```powershell
cd app
flutter build windows --release --no-tree-shake-icons --dart-define=SPOTIFY_CLIENT_ID=<id>
& "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe" /DAppVersion=1.0.0 windows\installer\lyricsflow.iss
# -> build\installer\Lyricsflow-1.0.0-windows-setup.exe
```

Per-user install (no admin) to `%LOCALAPPDATA%\Programs\Lyricsflow`, Start
menu shortcut, optional desktop shortcut, uninstall entry; the Visual C++
runtime DLLs ship next to the exe. Unsigned, so SmartScreen warns until the
installer is code-signed.

---

## audio-sync

[`audio-sync/`](audio-sync/README.md) plays the same audio in sync on the Mac,
the Windows PC and the Android phone over the LAN, using Snapcast (every client
plays the same sample at the same wall-clock moment). The Mac runs the
Snapcast server with two streams, Spotify (via librespot, a Spotify Connect
device) and whole-system audio (via BlackHole), and the other machines run
`snapclient`. It includes start/status scripts, launchd agents for the Mac, a
scheduled task and tray app for Windows, a menu-bar app for the Mac, the
Snapweb web UI, and a tool that measures the acoustic offset between two
clients through the Mac microphone. Setup and operation are documented in its own
README.

It was developed as a separate project and imported here with `git subtree`.
**audio-sync is being merged into the Lyricsflow app**: Devices / Rooms
controls rooms and speakers, and its *This computer* tab manages the local
services and migrates them off this checkout
([setup, migration, rollback](docs/audio-sync-host-setup.md)). The scripts and
tray apps stay until those steps are verified on the hardware.

---

## Roadmap

Planned work is tracked in [TODO.md](TODO.md). Done: Spotify account info /
log out / re-login, the settings screen, the app icon and identity, macOS
support, mobile login, secure token storage, signed Android builds, the
Windows installer and a release process. Open: store submissions, code signing /
notarization, Spotify extended quota and the lyrics-licensing question. Next:
finish signed-device [Apple Music verification](docs/apple-music.md), then
merge [audio-sync](#audio-sync) into the app.

---

## Debugging & tests

```powershell
cd app
flutter analyze
flutter test          # lyrics, settings, token storage, Apple clients, source lifecycle, catalog UI
```

Release builds log to `%TEMP%\lyricsflow.log`: Flutter layout errors (which
otherwise just make widgets vanish), auth/poll/control failures, F11/Esc and
full-screen switch start/done.
