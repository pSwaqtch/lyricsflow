# ADR: Manage local audio services from an unsandboxed app

## Context

Phase 4 of the [audio-sync integration](audio-sync-integration-todo.md) moves the
Mac menu-bar app's and the Windows tray's controls into Lyricsflow. Those
controls drive OS service managers: `launchctl` and `~/Library/LaunchAgents` on
macOS, Task Scheduler on Windows, plus `SwitchAudioSource` for the Mac output
device. The macOS runner was sandboxed, and a sandboxed app can do none of this.

Audio must keep playing when Lyricsflow closes, so the services cannot be child
processes of the app ([backend ADR](adr-audio-sync-backend.md)).

## Decision

- **No sandbox on macOS.** `com.apple.security.app-sandbox` is `false` in both
  entitlement files; the app calls `launchctl` and `SwitchAudioSource` directly.
  Lyricsflow ships on the Mac as a Developer ID–signed, notarized download, not
  through the Mac App Store. A sandboxed app plus an XPC helper
  (`SMAppService`) was rejected for now: much more native code, and it cannot be
  verified without signing. Preferences saved inside the old sandbox container
  are imported once at startup (`_importSandboxedPreferences` in `main.dart`).
- **OS supervisors keep owning the services.** macOS keeps the existing launchd
  agents (`com.audiosync.server`, `com.audiosync.client`, `KeepAlive`,
  `RunAtLoad`). Windows keeps the `Snapclient` logon task but runs a generated
  supervisor script that waits for `snapclient.exe`, restarts it with backoff
  (2 s doubling to 60 s, reset after a minute of healthy running), and exits when
  a stop flag exists. The old wrapper exited right after spawning the client, so
  Task Scheduler never saw a failure.
- **This computer only.** Host actions affect the machine Lyricsflow runs on.
  Remote rooms are controlled through Snapcast, which cannot start a stopped
  remote client; an SSH or agent-based remote lifecycle is left for a separate
  decision.
- **Generated, per-user configuration.** Migration writes `snapserver.conf`,
  Snapweb, the agents' logs, and the Windows supervisor under application data
  (`~/Library/Application Support/Lyricsflow/audio-sync`,
  `~/Library/Logs/Lyricsflow`, `%LOCALAPPDATA%\Lyricsflow\audio-sync`). An
  existing `snapserver.conf` is copied with only its paths into the old checkout
  rewritten, so tuned values survive.
- **Backed-up, reversible migration.** Each migration saves the files it
  replaces (or records that they were absent), switches services in place under
  the same labels/task name, waits for readiness (agents running, port 1705
  open; Windows: managed `snapclient.exe` running) and restores the backup on any
  failure. "Restore previous setup" re-applies the latest backup by hand.
- **Feedback guard.** Selecting whole-system capture stops the local receiver
  before routing macOS output to BlackHole, and Start/Restart leave it stopped
  while output is BlackHole.
- **Receiver credentials stay with librespot.** The server keeps
  `--system-cache ~/.cache/librespot`; Lyricsflow never starts librespot's OAuth
  flow, so it cannot compete with the app's Spotify login on port 8888.

## Consequences

- No Mac App Store build without revisiting this decision.
- Host code lives in `app/lib/audio_sync/host/` (one adapter per platform,
  serialized mutations, typed `HostFailure`s) and the "This computer" tab in
  Devices. Android and iOS report no host capabilities.
- Windows output-device selection (`snapclient --soundcard`) is not managed yet
  and is reported as unsupported.
- The standalone tray apps and checkout are retired only after the hardware
  checks in [the host setup guide](audio-sync-host-setup.md) pass.
