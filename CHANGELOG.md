# Changelog

All notable changes to Lyricsflow. Versions follow
[Semantic Versioning](https://semver.org/); the format is based on
[Keep a Changelog](https://keepachangelog.com/).

How to release: see *Releases* in the README (move the *Unreleased* entries
into a new version section, set `version:` in `app/pubspec.yaml`, build
locally, tag `v<version>`).

## [Unreleased]

### Added
- Control the Mac's music from another device: pair with a code, then use the app
  (**Another device**) or a web page served by the Mac. Paired devices can be removed.
- Play on this iPhone too: the iPhone app can be one of the speakers, without another app.
- `app/tool/lyricsflow.dart`: control a sharing Mac from the command line.
- Menu bar item on the Mac: the song, playback, several speakers, and opening at login.
- Apple Music queue editing (play next, play last, reorder, remove), and starting your
  playlists and Apple's recommendations.
- Keep playing: tops up the queue with similar songs from ListenBrainz, or Last.fm with
  your own API key.
- Play on several speakers: sends everything the Mac plays to Snapcast speakers in
  sync, without BlackHole. Needs macOS 14.4 and `brew install snapcast`.
- Devices / Rooms backend: persistent Snapcast control, authoritative room state,
  reconnects, confirmed receiver volume/mute/latency and group stream commands,
  Spotify device discovery and verified transfer using the existing PKCE login.
  Explicit stream/device bindings report partial routing failures and stale data.
  Devices / Rooms UI exposes server setup, speaker controls, Spotify outputs,
  receiver pairing, and confirmed room routing. Live multi-device verification
  remains separate work.
- Lyrics follow the room you listen in: pick it in Devices and calibrate its
  speaker delay; lyrics and progress shift only while Spotify plays to that room.
- Devices → This computer: status, start/stop/restart, start at login, output
  mode with a feedback guard, logs, and a backed-up migration (with rollback) of
  the audio services off the standalone audio-sync checkout. Windows runs
  snapclient under a supervising wrapper that restarts it.
- Apple Music sources alongside Spotify: native in-app MusicKit playback with
  catalog search, and following the separate Music app on macOS/iOS.
- Source selection in connection/account screens, provider-specific controls,
  persisted connections, and protection against stale results after switching.
- Apple Music setup/verification guide and the audio-sync integration TODO.

### Changed
- Closing the Mac window keeps the music, speakers and sharing going; Quit ends them.
- The macOS app is no longer sandboxed (needed to manage audio services);
  existing preferences are imported once. Mac distribution is direct download.
- Playback polling and lyric timing moved into `PlaybackController`; resume and
  track changes through a delayed room no longer jump.
- Playback position stops extrapolating 8 s after the last successful poll.
- Concurrent Spotify token refreshes share one request; account changes invalidate
  in-flight device operations, and logout waits for pending token storage writes.
- Spotify client ID is optional for Apple-only launches.
- Pause the Lyricsflow-owned player when switching sources; external playback
  continues. Apple capabilities and platform requirements are documented in
  `docs/apple-music.md`; signed-device playback validation is still required.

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
