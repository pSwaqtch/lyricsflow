# Apple Music setup and verification

Lyricsflow has three sources in the connection screen and **Settings → Account**:
Spotify, **Apple Music · Lyricsflow player**, and **Apple Music · Music app**.
The selected source is remembered. Lyrics still come from lrclib; MusicKit does
not supply the lyrics used by this app.

## Supported modes

| Source | Platform | Playback and available controls |
|---|---|---|
| Spotify | Existing supported platforms | Follows the active Spotify device; existing Premium controls, queue, history, likes, volume |
| Lyricsflow player | macOS 14+, iOS 15+ | Native MusicKit catalog search and playback, play/pause, next/previous, seek, player queue, history from this app session |
| Music app | macOS 12+ | Follows the local Music app through Apple Events; metadata, artwork, position, play/pause, next/previous, seek, app volume |
| Music app | iOS 15+ | Follows the local Music app through MusicKit's `SystemMusicPlayer`; song metadata, artwork, position, play/pause, next/previous, seek |

Apple sources are disabled on Windows, Android, and Linux in this implementation.
The macOS application can still run on macOS 12–13; choosing its MusicKit player
explains the macOS 14 requirement. Music app mode remains available there.

Music app mode observes playback on the same device. It does not discover remote
Apple devices. Its queue/history/likes are not exposed by Lyricsflow. Use system
volume controls for MusicKit playback. Catalog search starts the selected song
as a new one-song queue; this integration does not include playlist browsing or
queue editing. Apple history is held in memory for the current app session.

## Native MusicKit setup

1. In Apple Developer **Certificates, Identifiers & Profiles**, enable the
   **MusicKit App Service** for the app's explicit bundle identifier. The existing
   runners use `com.krupalvirani.lyricsflow`; if changing it, update both runners
   and register the matching identifier.
2. Open the relevant Runner workspace in a current Xcode (16 or newer), select
   your development team, and use signing/provisioning for that identifier. Native MusicKit generates
   developer tokens automatically. No private key or developer token belongs in
   the Flutter app, `.env.local`, or source control.
   When using Xcode 27, install Flutter 3.44.8 or newer; earlier versions fail
   architecture verification during universal builds, before MusicKit compiles
   ([Flutter fix](https://github.com/flutter/flutter/pull/188625)).
3. Sign into Music on the device with the Apple account used for playback. An
   active Apple Music subscription is needed for catalog playback inside Lyricsflow.
4. Rebuild the native app after adding the plugin (`flutter pub get`, then
   `flutter run -d macos`, or run the iOS target from Xcode). Hot reload cannot
   register a new Swift plugin. The plugin supports Swift Package Manager and
   CocoaPods; the runners' minimums are macOS 12 and iOS 15.
5. Choose **Lyricsflow player**, connect, and allow Music access. Open **Search
   Apple Music** from the empty player, left panel, or Account settings. Search
   for a song and select it to play.

The runners include `NSAppleMusicUsageDescription`. The iOS runner also enables
background audio; the in-app player configures its audio session for playback.
Spotify's client ID is optional when using only Apple Music: `app/run.sh` and
`app/run.ps1` accept its environment variable or `../.env.local` when present.

## Following the Music app

On macOS, select **Music app** and connect. The first connection opens Music and
requests Automation access. Allow Lyricsflow to control Music. If denied, enable
it under **System Settings → Privacy & Security → Automation**, then reconnect.
This mode does not require a MusicKit developer token or a subscription to follow
purchased/local songs. It uses Music's public scripting dictionary because
`SystemMusicPlayer` is unavailable on macOS.

On iOS, select **Music app**, grant Music access, and start a song in Music. This
mode uses `SystemMusicPlayer` and needs the native MusicKit configuration above.
Playback permission is checked without incorrectly requiring a catalog
subscription for local library playback.

Switching away from the Lyricsflow player pauses its audio. Switching away from
Spotify or Music app mode leaves those external players playing. Disconnecting
forgets Lyricsflow's connection preference; Apple account sign-out and permission
revocation remain system settings. Previously connected Music app mode on macOS
waits for Music to open without launching it during restore/polling.

The macOS runner is no longer sandboxed so it can manage the audio services
([host-management ADR](adr-host-management.md)); Apple Events still require the
user's Automation consent for `com.apple.Music`.

## Verification before shipping

Automated checks cover provider selection, session invalidation, connection
failures, timeout handling, catalog search/play errors, source capabilities,
artwork cache keys, and the shared lyric clock. Run `flutter analyze` and
`flutter test` from `app/`.

Live account and device checks remain necessary:

- [ ] Signed macOS 14+ app: authorize, search, play a full catalog song, pause,
      seek, confirm lyric timing, and switch back to Spotify.
- [ ] macOS Music app: connect/deny/revoke Automation permission; follow a song,
      seek from either app, change volume, quit/reopen Music, and confirm artwork.
- [ ] iOS device: authorize both players, confirm separate queues, background
      audio and foreground lyric refresh, and test a local library song.
- [ ] Missing subscription, offline catalog, unavailable song, and revoked Music
      access: verify useful errors and successful retry/reconnection.
- [ ] macOS 12–13: verify the in-app requirement message and Music app fallback.
- [ ] Existing Windows/Android Spotify flows and native release packaging.

This change does not route Apple audio through audio-sync/Snapcast. That work is
tracked separately in the [integration TODO](audio-sync-integration-todo.md).

## API references

- [Automatic developer token generation](https://developer.apple.com/documentation/musickit/using-automatic-token-generation-for-apple-music-api)
- [ApplicationMusicPlayer](https://developer.apple.com/documentation/musickit/applicationmusicplayer)
- [SystemMusicPlayer](https://developer.apple.com/documentation/musickit/systemmusicplayer)
- [MusicKit integration](https://developer.apple.com/documentation/musickit/using-musickit-to-integrate-with-apple-music)

## Local validation record

The initial validation used Flutter 3.41.6 / Dart 3.11.4 with offline-resolved
cached dependencies. A subsequent local launch resolved the lockfile for that
SDK. Repeat the standard checks with the upgraded release toolchain. The restricted test environment
blocks localhost sockets, so tests were compiled and executed directly in
`flutter_tester` using the bundled Dart test engine, without the socket runner.
All 79 tests passed; Flutter analysis reported no issues. The shell launcher,
property lists, CocoaPods Ruby syntax, and documentation links also passed checks.

The Swift bridge was type-checked for macOS 12 and iOS 15 against the installed
Xcode SDKs, including availability guards for macOS 14 APIs. Account-authorized
audio playback has not been exercised by automated checks. Full `flutter build
macos` could not complete in the restricted workspace because Xcode needed access
to its home-directory caches and services. Complete the live checklist with a
signed build before treating Apple playback as release-verified.

The subsequent Terminal build reached `release_unpack_macos` and exposed the
Flutter 3.41.6 / Xcode 27 `lipo -verify_arch` incompatibility. Both framework
architectures passed individual checks; checking both in one invocation failed.
Flutter 3.44.8 verifies each architecture separately.

On 2026-10-17, Flutter 3.47.7 / Dart 3.13.5 with Xcode 27 exposed a second
build failure: the generated registrant could not call the plugin's main-actor
isolated registration method. The plugin now exposes a nonisolated entry point
and synchronously verifies main-actor isolation inside it. `flutter build macos
--release` passed for both arm64 and x86_64, and `./run.sh --release` built and
launched successfully. The Apple Music channel surfaced a missing Music access
permission at startup. Account-authorized playback and iOS runtime verification
remain separate checks.
