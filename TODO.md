# TODO

Planned features. See [README.md](README.md) for the current architecture.

---

## 1. Spotify account: profile, log out, re-login

Show who is signed in and let the user switch or sign out.

- [x] **Fetch the profile** — `GET /v1/me` in `SpotifyClient` (`spotify.dart`):
  - display name, profile picture (`images`), profile URL
  - email (needs scope `user-read-email`)
  - country, subscription (`product`: premium / free), followers
    (need `user-read-private`)
  - ⚠️ Check which fields `/me` still returns for Development Mode apps after
    the Feb 2026 Web API changes; hide anything missing instead of failing.
    *Done in code: every field is optional (`SpotifyProfile`) and missing
    ones are hidden; still worth confirming against a live Dev Mode app.*
  - Adding scopes forces one re-login automatically (stored-scopes check).
- [x] **Account section** (in the Settings screen, and/or a small avatar in the
      left panel): picture, name, email, plan badge (Premium / Free).
  - Free accounts: explain that play/pause/seek/volume/skip need Premium, and
    grey those controls out instead of failing on click.
- [x] **Log out** — clear the stored refresh token + scopes
      (`SpotifyClient.logout()` already exists), stop polling, return to the
      "Connect Spotify" screen.
- [x] **Re-login / switch account** — log out, then start the PKCE flow again.
      Pass `show_dialog=true` to `/authorize` so Spotify offers to pick a
      different account instead of silently reusing the browser session.
- [x] Clear per-account caches on logout (lyrics-version choices are keyed by
      track, so they can stay; queue/recent/liked state must reset).

---

## 2. Settings screen (customize the whole app)

A small overlay/dialog opened from a **settings (gear) button** — e.g. in the
left panel's bottom row next to like / full screen — plus a keyboard shortcut
(e.g. `Ctrl+,`). Settings persist with `shared_preferences` and apply live.

Suggested structure: a `Settings` model (`settings.dart`) exposed to the tree
(InheritedNotifier / ValueNotifier), so widgets read it instead of constants.

### Lyrics (the main screen)

- [x] **Highlight style**
  - *Flow* — continuous left→right sweep through each word (current)
  - *Discrete words* — each word lights up whole when it starts
  - *Line only* — whole line lights up, no per-word timing
- [x] Glow on/off and strength; word lift on/off
- [x] Text alignment: centre (current) / left (Apple Music)
- [x] Text size (scale factor on top of the width-based size)
- [x] Blur + dimming of inactive lines on/off, dim level
- [x] Number of surrounding lines visible (or "compact" mode)
- [x] Timing offset slider (replaces the `_leadMs` constant, ± seconds)
- [x] Word-timing tuning (advanced): comma/stop pauses, last-word hold
- [x] Instrumental dots on/off
- [x] Lyrics source preference: prefer native script / prefer romanized
      (replaces `preferNativeScript`)

### Fonts per language / script

- [x] Font family per script (Latin, Devanagari, Arabic, CJK, …), with
      fallbacks; detected script already exists (`scriptName` in `lyrics.dart`)
- [x] Font weight (currently w800)
- [ ] Optionally bundle a few good fonts (e.g. Noto Sans Devanagari) as assets *(deferred)*
      instead of relying on the OS fallback

### Background & visuals

- [x] Background: living album art (current) / static blurred cover /
      solid colour / pure black
- [x] Background motion speed, darkness tint, colour boost, grain on/off
- [x] **Sparkle progress line** at the bottom: on/off, brightness,
      twinkle on/off
- [x] **Buttons: soft glow (current) vs solid** (filled play button, solid
      selected tab / tiles)

### Panels & controls

- [x] Enable/disable the **left panel** and **right panel** individually
- [x] Panel open triggers: edge hover / two-finger swipe / both
- [x] Auto-hide delay for swipe-opened panels (now 3.5 s, shared with
      lyrics re-follow)
- [x] Right panel tabs to show (Lyrics / Up next / Recent)
- [x] Toggle individual controls: volume, like, full-screen button, times

### Window & behaviour

- [x] Start in full screen or windowed; remember last window size
- [x] Double-click toggles full screen on/off
- [x] Keep screen awake on/off (wakelock)
- [x] Keyboard shortcuts on/off (Space / arrows / F11 / Esc)
- [x] Reset all settings to defaults

### Account

- [x] The account section from §1 (profile, log out, switch account)

---

## 3. App icon & identity

- [x] Design an original app icon (lyrics / sound-wave motif). It must **not**
      use Spotify's logo, name or green per Spotify's branding guidelines.
      *Done: chrome music-note + lyric-lines artwork
      (`app/assets/icon/source.png`).*
- [x] Pick a public app name without "Spotify" in it (e.g. "… for Spotify"
      wording only as allowed by the guidelines). *Done: **Lyricsflow** (repo,
      package `lyricsflow`, window titles, store labels).*
- [x] Generate all sizes with `flutter_launcher_icons` (Windows `.ico`,
      macOS `AppIcon.appiconset`, iOS `AppIcon`, Android adaptive icon +
      monochrome for Android 13+ themed icons).
- [x] Replace the placeholder bundle / application id `com.example.lyrics_app`
      on every platform (Android `applicationId`, iOS/macOS
      `PRODUCT_BUNDLE_IDENTIFIER`), window title, `pubspec.yaml` description.
      *Done: `com.krupalvirani.lyricsflow` everywhere.*

---

## 4. Public, distributable builds (Windows, Android, iOS, macOS)

### Blockers to clear first

- [ ] **Spotify quota:** Development Mode apps only work for users added in the
      dashboard. Apply for **extended quota mode** (review by Spotify; check
      current eligibility rules) before any public release.
- [ ] **Spotify Developer Terms & branding** review (naming, logo use,
      attribution, no implied endorsement).
- [ ] **Lyrics rights:** displaying third-party lyrics (lrclib) in a publicly
      distributed app raises copyright/licensing questions. Investigate a
      licensed lyrics provider or keep the app personal/open-source-only;
      app stores may reject unlicensed lyrics.
- [ ] Privacy policy (required by Play Store / App Store): what is stored
      (refresh token, preferences), what is sent where (Spotify, lrclib).

### Cross-platform code work

- [x] **Mobile-friendly auth:** the loopback `HttpServer` redirect
      (`127.0.0.1:8888`) won't work reliably on iOS/Android. Use a custom
      scheme / app link redirect (e.g. `lyricsflow://callback`) via
      `flutter_web_auth_2` or `app_links`; register it in the Spotify
      dashboard. Keep loopback for desktop.
- [x] Store tokens securely (`flutter_secure_storage`: Keychain / Keystore)
      instead of `shared_preferences`. *Done: `token_store.dart`; older
      saved logins are migrated, falls back to preferences if the secure
      store is unavailable.*
- [ ] Guard desktop-only code (`window_manager`, full-screen, edge hover) and
      design touch equivalents: swipe-in panels, tap to show controls,
      landscape/portrait layouts, safe areas / notches. *Desktop code is
      guarded and touch swipes open the panels; phone layouts left as they
      are for now.*
- [x] Verify `wakelock_plus`, immersive mode and background polling behaviour
      on mobile (app paused → stop polling). *Done: polling and the lyrics
      tick stop while the app is hidden; immersive mode and keep-awake are
      re-applied when it returns.*

### Android

- [x] `INTERNET` permission in `src/main/AndroidManifest.xml` (debug-only now).
- [x] Release signing (upload keystore, `key.properties`, not committed).
      *Done: `android/key.properties` (git-ignored); falls back to the debug
      key when absent.*
- [ ] `flutter build appbundle` → Google Play Console (internal testing →
      closed → production); target current API level requirements.

### iOS

- [ ] Apple Developer Program membership, bundle id, signing & provisioning.
- [x] URL scheme for the auth redirect in `Info.plist`. *Not needed:
      `flutter_web_auth_2` uses ASWebAuthenticationSession, which handles
      `lyricsflow://` without an Info.plist entry (untested until an iOS
      build).*
- [ ] `flutter build ipa` → TestFlight → App Store review.

### macOS

- [x] Entitlements: `com.apple.security.network.client` (and `.server` only
      while loopback auth is used) in `DebugProfile`/`Release.entitlements`.
- [x] macOS runner + Dart behaviour (native full screen, Settings… menu item,
      hidden-at-launch window, `run.sh`). *Tested on a Mac.*
- [ ] Sign with Developer ID, **notarize** + staple for direct download
      (`.dmg`). The app is unsandboxed to manage audio services, so not the
      Mac App Store ([ADR](docs/adr-host-management.md)).

### Windows

- [x] Release build includes `--no-tree-shake-icons` (see README gotchas) and
      the client ID via `--dart-define`; ship the whole
      `build\windows\x64\runner\Release` folder (exe + DLLs + `data\`).
      *Done: the installer packages the whole folder (README → Releases).*
- [x] App metadata: product name, company, version, copyright in
      `windows/runner/Runner.rc`; icon in `windows/runner/resources/app_icon.ico`.
- [x] Installer: **MSIX** (`msix` package; clean install/uninstall, auto-update
      via App Installer) or **Inno Setup** `.exe` for a classic installer;
      Start-menu shortcut, uninstall entry. *Done: Inno Setup,
      `windows/installer/lyricsflow.iss` (per-user, no admin). MSIX would
      need a trusted signing certificate to install.*
- [x] Bundle / check the **VC++ runtime** (MSVC redistributable) on clean
      machines. *Done: the installer puts the runtime DLLs next to the exe.*
- [ ] **Code signing** (OV/EV certificate or Azure Trusted Signing) so
      SmartScreen doesn't block the download.
- [ ] Distribution: GitHub Releases and/or **Microsoft Store** (MSIX), plus
      `winget` manifest for `winget install`.
- [ ] Test on a clean Windows 10 + 11 machine: HiDPI scaling, multi-monitor
      full screen, touchpad gestures, loopback login through the firewall
      (port 8888 prompt).

### Release pipeline

- [x] Versioning scheme (`pubspec.yaml` `version:`), changelog. *Done:
      semver + build number in `pubspec.yaml`, `CHANGELOG.md`; local release
      steps in the README.*
- [ ] ~~CI (e.g. GitHub Actions / Codemagic)~~ — not wanted for now; builds
      are made locally.

---

## 5. Merge audio-sync into Lyricsflow

Detailed checklist: [audio-sync integration TODO](docs/audio-sync-integration-todo.md).

Use Lyricsflow as the shared control surface while Snapcast remains an independent
background audio engine. The repository import is complete; app and runtime
integration remain open.

- [ ] First delivery: playback/app boundaries, Devices screen, room controls,
      Spotify transfer, and lyric timing calibrated to the listening output.
- [ ] Desktop integration: service management, reliable Windows supervision,
      runtime-path migration, packaging, and replacement tray controls.
      *Code done ([host setup](docs/audio-sync-host-setup.md)); hardware
      checks open.*
- [ ] Verify Mac, Windows, and Android behavior, migration/rollback, recovery,
      and updated operating documentation before retiring the standalone checkout.

---

## 6. Apple Music alongside Spotify

Implementation and setup: [Apple Music guide](docs/apple-music.md). Architecture:
[provider boundary ADR](docs/adr-apple-music-providers.md).

- [x] Provider-neutral playback contract and shared track/account models.
- [x] Persist source selection and isolate in-flight responses between sessions.
- [x] Native MusicKit in-app playback and catalog song search on Apple platforms.
- [x] Follow the local Music app: Apple Events on macOS, system player on iOS.
- [x] Capability-aware controls, Apple permission errors, and bounded native calls.
- [x] Keep Spotify available; allow Apple-only launches without a Spotify client ID.
- [x] Client, lifecycle, catalog UI, and shared model tests.
- [ ] Configure the MusicKit App Service and signing for the app identifier.
- [ ] Complete the signed-device and release-build checks in the Apple Music guide.

---

## Notes for implementation

- ~~Move user-facing tunables into the settings model~~ — done (`settings.dart`).
  Internal animation constants (`_edge`, `_glowRiseMs`, `_tailMs`,
  `_wordBase`, …) stay as constants.
- Settings UI follows the "no hard edges" style (`soft_widgets.dart`).
- Tests: `test/settings_test.dart` (model, load/save/defaults, word timing,
  profile parsing), `test/settings_screen_test.dart` (every section at
  desktop + phone width), highlight styles in `test/lyrics_view_test.dart`.
