# ADR: Separate Apple playback ownership from lyric presentation

## Context

Lyricsflow originally coupled the lyric screen to Spotify's client, profile, and
capabilities. Apple support must both play music inside Lyricsflow and follow the
separate Music app. Those players have different queues, permissions, and control
surfaces. MusicKit's system player is unavailable on macOS.

## Decision

Use one active `MusicClient`, selected by `SourceController`. Shared immutable
track/account models feed the existing lyric renderer and timing clock. Optional
interfaces expose queue, search, favorites, and volume only where supported.
Spotify keeps its existing authentication and API implementation.

Implement a local Flutter plugin using native MusicKit `ApplicationMusicPlayer`
for in-app playback, `SystemMusicPlayer` for iOS Music app playback, and the public
Music AppleScript dictionary for macOS Music app playback. Use automatic native
token generation; no signing secrets cross the Flutter channel. Restore only a
previously connected Apple mode, without prompting for new permission.

Keep the native plugin and its playback sessions main-actor isolated. Expose a
nonisolated registration method for Flutter's generated registrant, using
`MainActor.assumeIsolated` to check Flutter's main-thread registration contract.
Registration remains synchronous so the channel is ready for the first Dart call;
the generated registrant needs no hand edits.

Serialize connection transitions. Each transition invalidates the old session's
results before the new source can render them. Pause the owned in-app player
before switching; a pause failure preserves that session and surfaces the error.
External Spotify and Music app playback remain under the user's control.

Keep audio-sync/Snapcast separate. Its eventual integration consumes playback
metadata and output timing through explicit boundaries rather than coupling the
lyric view to Snapcast process management.

## Consequences

Native Apple playback requires Apple platforms, a correctly registered/signed app,
permission, and (for catalog playback) a subscription. Windows/Android Apple
support would need a separate platform implementation. macOS Music app automation
needs a narrowly scoped sandbox exception and Automation consent. Metadata polls
use a bounded AppleScript timeout; a stalled Music process can delay that call.

The UI cannot assume Spotify feature parity: Music app mode has no queue/history
browser, MusicKit has no per-player volume control here, and the in-app history is
session-local. UI tests, mocked channel tests, and native compilation do not replace
signed-device playback checks. See [setup and verification](apple-music.md).
