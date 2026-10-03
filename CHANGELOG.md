# Changelog

All notable changes to Lyricsflow. Versions follow
[Semantic Versioning](https://semver.org/); the format is based on
[Keep a Changelog](https://keepachangelog.com/).

How to release: see *Releases* in the README (move the *Unreleased* entries
into a new version section, set `version:` in `app/pubspec.yaml`, build
locally, tag `v<version>`).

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
  included) and signed Android builds.
