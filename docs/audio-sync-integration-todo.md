# TODO: Merge audio-sync into Lyricsflow

Implementation checklist for one Lyricsflow app controlling lyrics, Spotify
playback, and synchronized audio across the existing Mac, Windows PC, and Android
phone. Repository consolidation is already complete; app and runtime integration
remain open.

Backend implementation now lives in `app/lib/audio_sync/`, with Spotify device
support under `app/lib/playback/`. Devices / Rooms screens and application-shell
wiring are implemented under `app/lib/audio_sync/ui/`. Live hardware verification
remains open.
See [backend architecture](adr-audio-sync-backend.md) and
[integration contract](audio-sync-backend.md).

## Scope and architecture

Assume the Mac remains the Snapcast server on the existing LAN. Lyricsflow becomes
the shared control surface. Snapcast remains responsible for audio transport,
buffering, and synchronized playback; OS supervision keeps audio running when the
Lyricsflow window closes or the app exits.

| Component | Responsibility |
|---|---|
| Lyricsflow app | Lyrics, playback controls, rooms/devices, connection and error states |
| Snapcast client/controller | Typed RPC requests, server events, authoritative room state |
| Playback controller | Spotify session, active device, playback state and commands |
| Playback timeline | Source position, selected output calibration, lyric timing |
| Platform adapters | Service supervision, output-device selection, autostart, diagnostics |
| Snapcast/librespot/sox | Existing audio engine and source capture |

Keep Snapweb available for advanced configuration during migration. Android uses
Lyricsflow as the controller and Snapdroid as the receiver in the first release.
Embedding a mobile receiver is a separate phase because it requires native audio
playback and background-lifecycle work.

## Current evidence and migration constraints

- [x] audio-sync was imported into Lyricsflow using Git subtree.
- [x] Compare the imported and standalone source: scripts, configuration, and
  application assets match; ignore rules and local runtime files differ.
- [ ] Migrate the installed Mac LaunchAgents: they still reference the standalone
  `/Volumes/Power/projects/audio-sync` directory. *Code done: Devices → This
  computer → Move to Lyricsflow ([host setup](audio-sync-host-setup.md)); not
  yet run on the Mac.*
- [x] Replace imported absolute paths in the server plist, `snapserver.conf`, and
  Mac tray with generated configuration or platform application-data paths.
  Migration generates them under application data; the tray is retired instead.
- [x] Repair Windows supervision: `snapclient-hidden.vbs` spawns the client and
  exits, so scheduled-task failure recovery does not supervise the client lifetime.
  Replaced by a generated supervisor (`windows_host.dart`); unverified on Windows.
- [x] Establish a passing Flutter baseline. `flutter analyze` is clean and
  `flutter test` passes (2026-10-20). Live Snapcast runtime health is still
  unverified.

## Phase 1: App boundaries and baseline

- [x] Restore dependencies, run `flutter analyze` and `flutter test`, and resolve
  failures before adding integration code.
- [x] Extract playback orchestration from `main.dart` into a controller with
  injected Spotify access and clock dependencies; preserve existing behavior.
  `PlaybackController` (`playback/playback_controller.dart`).
- [x] Add an app shell that exposes Devices independently of Spotify login,
  playback availability, or missing Spotify client configuration.
- [x] Place new integration code under feature folders such as
  `app/lib/audio_sync/` and `app/lib/playback/`; keep widgets, domain state, and
  platform/transport adapters separate, with one responsibility per file.
- [x] Define typed contracts for server connection, streams, groups, clients,
  selected listening output, platform capabilities, and command results.
  `audio_sync/models.dart`, `calibration.dart`, `host/host_models.dart`.
- [x] Give network and host operations bounded timeouts, named configuration,
  explicit error states, and diagnostics that omit credentials.
  Snapcast 5 s; host commands 10 s; readiness 15 s (macOS) / 10 s (Windows).
- [x] Record an ADR for independent audio supervision, platform-helper boundaries,
  and receiver packaging before implementing host management.
  [`adr-host-management.md`](adr-host-management.md).

## Phase 2: Devices and room controls — first delivery

- [x] Persist a configurable server address; support the existing hostname and
  manual IP entry without requiring discovery to succeed.
- [x] Implement Snapcast JSON-RPC with an initial `Server.GetStatus` snapshot and
  server notifications over a persistent connection.
- [x] Handle request IDs, RPC errors, malformed messages, disconnects, bounded
  reconnect backoff, and a fresh snapshot after reconnection.
- [x] Treat server responses/events as authoritative when Snapweb or another
  Lyricsflow instance changes state. Use stable IDs rather than display names.
- [x] Show groups, client names, connection status, and selected streams in a
  Devices screen that follows the existing Lyricsflow visual system.
- [x] Add per-client volume, mute, latency trim, and per-group stream selection.
  Distinguish room volume from Spotify source volume.
  Backend commands and screen controls are implemented; live verification remains.
- [x] Show disconnected/stale state explicitly; surface failed commands and allow
  retry. Reconcile uncertain writes before retrying; never replay stale commands
  automatically after reconnecting.
- [x] Keep advanced settings reachable through an Open Snapweb action.
- [x] Add Spotify device listing and transfer through the existing PKCE client,
  replacing the app's need for `spotify-device.sh` and its client secret.
  Backend discovery, transfer, monitoring, and UI are implemented.
- [x] Resolve the receiver by device ID, confirm availability, handle missing
  receiver/Premium/auth errors, and verify transfer before reporting success.
- [x] Retain separate librespot receiver credentials; a Web API token does not
  replace receiver authentication. Avoid competing browser flows on port 8888.
  The generated server keeps librespot's `--system-cache`; the app never starts
  librespot's OAuth flow.
- [x] Identify the active Spotify device and selected group's source so unrelated
  Spotify playback is not presented as the audio heard in that room.
  Route matching, stale-state expiry, explicit bindings, and presentation are implemented.

## Phase 3: Lyrics aligned with the listening output — first delivery

- [x] Add explicit listening-output selection, including a controller-only device
  whose screen follows another room's speakers. Devices → room → “I listen in
  this room” (`audio_sync/calibration.dart`).
- [x] Store calibration by server, source route, and listening output, separately
  from the user's existing lyric lead/lag preference and Snapcast latency trim.
- [ ] Measure audible delay on the actual hardware. Do not assume that subtracting
  the configured 400 ms server buffer gives the correct lyric position.
- [x] Apply compensation only when the active playback source matches the selected
  output. Preserve normal lyric timing outside that route. Matching uses the
  device ID from each Spotify poll, so it works with the Devices screen closed.
- [x] Use a shared timeline for lyrics and displayed audible progress; keep seek
  commands expressed in source-track time (`NowPlaying.audibleMs`).
- [x] Handle pause/resume, seek, track changes, source changes, and reconnects;
  account for buffered transitions rather than blindly subtracting a constant.
  Done: a pause drains to the paused position, a new track holds at 0 until the
  buffer arrives, server loss or a route change falls back to normal timing.
  Resume now holds instead of stepping back, and a track change keeps the
  previous track until the new one is audible. Unverified on hardware.
- [x] Define stale-position behavior when Spotify polling fails so extrapolation
  does not advance indefinitely beyond valid playback state. Extrapolation stops
  8 s after the last successful poll (`NowPlaying.maxExtrapolationMs`).
- [ ] Measure and document residual alignment error and an acceptance tolerance on
  each supported output; Spotify polling does not establish sample-accurate timing.

## Phase 4: Host management and runtime migration

- [x] Implement platform adapters for local service status, start, stop, restart,
  autostart, output-device selection, and log access. Explicitly report unsupported
  actions on other platforms.
  *`host/mac_host.dart`, `host/windows_host.dart`; Windows output devices reported unsupported. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [x] Decide and verify the macOS helper/service integration against the app's
  existing sandbox and signing configuration before relying on shell commands.
  *Decided: no sandbox ([ADR](adr-host-management.md)); debug build verified unsandboxed. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [x] Keep Mac server/client supervision under launchd. Distinguish a loaded job,
  a running process, and a connected client in health reporting.
  *Status reports not installed / disabled / loaded / running; connection comes from Snapcast. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [x] Repair Windows supervision with a supported per-user supervisor or a task
  wrapper that waits for snapclient and propagates its exit status. Preserve the
  interactive audio session, hidden launch, and restart behavior.
  *Generated supervisor with backoff and a stop flag. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [x] Serialize host mutations and make repeated start/stop/install operations
  safe. Restart must be explicit and target only managed processes.
  *`SerializedHost`; one manager per app. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [x] Preserve the system-capture feedback guard: either stop the local receiver
  or explicitly route it to an output excluded from BlackHole capture.
  *Receiver stops before output moves to BlackHole and stays stopped. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [x] Capture output-device state before changes and recover it on failure without
  overwriting a subsequent user selection.
  *Restores only when output is still what Lyricsflow set. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [x] Restrict initial host management to the local machine. For remote host
  lifecycle actions, record a separate SSH-versus-agent decision; Snapcast room
  controls alone cannot start a stopped remote client.
  *Local only; remote lifecycle deferred in the ADR. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [x] Generate host-specific configuration in application-data directories;
  resolve binary paths and audio devices without embedding usernames or repo paths.
  *Application-data paths; binaries resolved from Homebrew. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [x] Back up existing configuration, migrate required local settings/credentials
  without logging secrets, switch service references, and verify readiness.
  *Backup with manifest; readiness check. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [x] Restore the previous configuration and service references if migration
  fails. Re-running migration must not create duplicate jobs or clients.
  *Automatic on failure, and Restore previous setup. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [x] Package the required desktop runtime dependencies or validate their presence
  with actionable setup errors; keep installation and upgrades reproducible.
  *Missing tools listed with install commands; not bundled. Code only; hardware checks in [host setup](audio-sync-host-setup.md).*
- [ ] Replace the separate tray controls only after equivalent operations work
  through Lyricsflow and audio survives closing or quitting the app.
- [ ] Retire the standalone checkout only after installed services, shortcuts,
  runtime assets, and credentials no longer depend on it and rollback is verified.

## Phase 5: Verification and handoff

- [ ] Add behavior tests for each new public contract and error path: RPC parsing,
  concurrent requests, disconnect/reconnect, external state changes, command
  failures, and Spotify transfer failures. Use fake transports and clocks.
  No tests cover `app/lib/audio_sync/` or `playback/device_controller.dart` yet.
- [x] Test timeline behavior for calibration, unrelated sources, paused playback,
  seek, buffered track transitions, and stale state without sleeps
  (`test/listening_timeline_test.dart`).
- [ ] Test Devices while logged out, connecting, connected, disconnected, and after
  failed commands; verify desktop and phone layouts and accessible controls.
- [ ] Test host-adapter errors, repeated operations, partial installation, failed
  migration, and rollback with injected process runners and filesystem access.
- [ ] Verify Mac and Windows clients together on the real LAN: room controls,
  stream changes, lyric alignment, server restart, client crash, and network loss.
- [ ] Verify Android controller plus Snapdroid end to end, including screen-off
  receiver playback and recovery after WiFi interruption.
- [ ] Verify system capture without feedback, app exit without interrupted audio,
  and autostart/recovery after logout/login and reboot on each desktop.
- [ ] Run `flutter analyze`, `flutter test`, and supported release builds; document
  hardware checks separately from automated coverage.
- [ ] Update README, setup/migration/rollback instructions, and CHANGELOG. Remove
  obsolete duplicate instructions after their replacements are verified.
  Written: [host setup](audio-sync-host-setup.md); removal waits for verification.

First delivery is complete when Phases 1–3 pass their relevant verification checks
on Mac and Windows, Android can control rooms with Snapdroid receiving audio, and
existing playback remains operational. Full desktop integration additionally
requires Phase 4 and all applicable Phase 5 checks.

## References

- [Main roadmap](../TODO.md)
- [Lyricsflow architecture](../README.md#architecture-for-picking-up-the-codebase)
- [Existing audio setup and operational history](../audio-sync/README.md)
- [Imported Mac server configuration](../audio-sync/launchd/com.audiosync.server.plist)
- [Existing lyric timeline](../app/lib/main.dart)
- [Windows client wrapper](../audio-sync/snapclient-hidden.vbs)
- [Snapcast control API](https://github.com/snapcast/snapcast/blob/develop/doc/json_rpc_api/control.md)
- [Spotify playback transfer](https://developer.spotify.com/documentation/web-api/reference/transfer-a-users-playback)
