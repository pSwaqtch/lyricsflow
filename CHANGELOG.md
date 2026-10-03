# Changelog

All notable changes to Lyricsflow. Versions follow
[Semantic Versioning](https://semver.org/); the format is based on
[Keep a Changelog](https://keepachangelog.com/).

How to release: move the *Unreleased* entries into a new version section,
set `version:` in `app/pubspec.yaml` to the same number, commit, then push a
tag `v<version>`. CI builds the Windows installer, signed Android APK/AAB
and macOS app and publishes them as a GitHub Release with this section as
notes. The build number (Android `versionCode`) is the CI run number.

## [Unreleased]

## [1.0.0] - Unreleased

First release.

### Added
- Full-screen, Apple Music–style live synced lyrics for whatever Spotify is
  playing (lyrics from lrclib.net), with per-word highlighting, a living
  album-art background and hidden side panels: now playing and controls on
  the left; lyrics versions, up next and recently played on the right.
- Spotify account: profile with plan badge, log out, switch account. Free
  accounts get playback controls greyed out.
- Settings for lyrics style, timing, fonts per script, background, panels,
  buttons and window behaviour; saved automatically.
- Windows, macOS and Android apps (iOS and Linux scaffolding), app icon on
  every platform, and a PowerShell terminal version.
- Mobile login via `lyricsflow://callback`; desktop login via a loopback
  redirect.
- One-finger touch swipes open and close the side panels.
- Spotify refresh token kept in the OS secure store (Keychain, Android
  Keystore, Windows DPAPI, libsecret); older saved logins are migrated.
- Polling stops while the app is hidden or in the background.
- Windows installer (per-user, Start menu, uninstall entry, VC++ runtime
  included), signed Android builds, and CI that tests every push and builds
  releases from tags.
