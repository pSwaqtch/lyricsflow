# Devices / Rooms backend integration

The backend is implemented independently of the screens. Import
`package:lyricsflow/audio_sync/audio_sync.dart`. Construct one `AudioSyncBackend`
with the existing `SpotifyClient.devices`, an `AudioSyncLogger`, and optionally
injected settings and RPC adapters. It must share the app's existing Spotify
client so credentials and account changes stay consistent.

`initialize()` loads the versioned configuration and reconnects only when a saved
server has `autoConnect` enabled. With no saved server it remains disconnected.
Snapcast setup and controls never require Spotify to be connected.

## Public operations

| Operation | Contract |
|---|---|
| `configure(AudioSyncConfiguration(...))` | Save the server, Snapweb address, auto-connect preference, and stream/device bindings; connect when enabled. A failed connection remains visible in `session.state` and retries. |
| `connect()` | Connect to the saved server; report the initial attempt's failure while bounded background reconnects continue. |
| `disconnect()` | Close control and disable saved auto-connect; leave server and receiver audio running. |
| `forgetServer()` | Remove the local configuration and disconnect control. |
| `session.refresh(fresh: true)` | Read a new snapshot after pending reads finish; reject a changed connection. |
| `rooms.setVolume(receiverId, percent)` | Set 0–100% receiver volume while preserving the latest mute state. |
| `rooms.setMuted(receiverId, muted)` | Set mute while preserving the latest volume. |
| `rooms.setLatency(receiverId, milliseconds)` | Set Snapcast receiver latency trim; this is not lyric calibration. |
| `rooms.setGroupMuted(groupId, muted)` | Set the group's mute state. |
| `rooms.setGroupStream(groupId, streamId)` | Select an existing stream and confirm the group's resulting stream. |
| `spotify.refresh()` | Fetch available devices and current playback; reject stale account results. |
| `spotify.startMonitoring()` / `stopMonitoring()` | Optionally poll while the Devices feature needs fresh Spotify state. Authentication failure stops polling. |
| `spotify.transfer(deviceId, resume: false)` | Resolve the exact current device ID, reject restricted/missing targets, transfer once, then verify playback state. `resume: false` preserves playback state. |
| `bindSpotifyStream(streamId, deviceId)` | Persist an explicit binding between a librespot stream and a controllable Spotify device; pass `null` to remove a binding. |
| `transferToRoom(groupId: ..., streamId: ..., resume: false)` | Verify the Spotify transfer, select the room stream, then confirm both systems; report completed stages on partial failure. |
| `routeForGroup(groupId)` | Distinguish a matched source, unrelated active device, unbound/unavailable stream, stale Spotify state, missing room, or disconnected server. |
| `snapwebUri` | Return the configured browser destination for the Open Snapweb action. |
| `close()` / `dispose()` | Release connections, polling timers, and listeners. Await `close()` when shutdown ordering matters, then call `dispose()`. |

`SnapcastEndpoint.parse('z-mac.local:1705')` accepts a hostname or manual IP and
optional control port. IPv6 literals use brackets. The default Snapweb address
uses the same host on port 1780; pass `webUri` for another HTTP(S) address.
Credentials in either address are rejected.

## State and failure handling

Listen to `AudioSyncBackend` for component changes. Use `session.state` for
connection phase, snapshot, timestamp, and connection errors; `rooms.failure`
and `rooms.pendingCommand` for room operations; `spotify.state` for devices,
playback, rate-limit cooldown, and stale status; `backend.failure` for setup and
cross-system routing failures. Await command futures and surface their typed
errors. Do not discard errors merely because notifier state also exposes them.

Snapshots remain available during reconnects but `isFresh` becomes false and
writes are disabled. Each disconnected connection invalidates pending room and
routing operations. Snapshot refreshes are serialized and notifications are
coalesced. A malformed or oversized reply closes the connection before resync.

All room writes set an absolute value and confirm it with a subsequent snapshot.
An uncertain write is not retried automatically. Retrying after a refresh is
safe; a command already reflected by the server becomes a no-op. Spotify transfer
also checks the current device before sending another request. Rate-limited
Spotify operations expose a retry time and suppress background retries until it.

Spotify observations expire after 30 seconds by default. Call `startMonitoring()`
after Spotify is connected and restart it after a successful reconnect. Account
revision checks prevent old device results or pending transfers from crossing
login/logout boundaries. Monitoring is independent of Snapcast connectivity.

Cross-system transfers are not atomic. `RoomTransferFailure` contains the failed
stage and whether Spotify and the room were confirmed. Do not automatically
roll back or retry: a user may have changed either system in the meantime.

## Delivery boundary

The app shell owns one backend for its lifetime and initializes saved server
connections independently of the selected music provider. Devices / Rooms is
available from the player panel, the connection screen, and Settings → Devices.
Presentation lives in `app/lib/audio_sync/ui/`; `DevicesController` serializes
foreground actions and owns Spotify monitoring only while the dialog is visible.
Closing the dialog releases its listeners and Spotify polling, but leaves the
server control connection and external audio services running.

The Rooms tab exposes server setup, connection state, Snapweb, room source/mute,
speaker volume/mute, and latency trim. The Spotify devices tab exposes verified
transfers and explicit stream/receiver pairing. Pairing does not move playback;
Play Spotify here requests playback and confirms both source and room state.
Selecting a source alone does not transfer Spotify. Dropdowns and completed
volume gestures display confirmed server values, including after rejected writes.

Host-service migration, receiver authentication, and lyric calibration remain
separate from this control interface.

On 2026-10-18 a read-only request through `SnapcastRpcClient` and
`SnapcastSnapshot` successfully read the local server: six groups, two connected
receivers, and Mac, Spotify, and AppleMusic streams. Its embedded artwork exposed
and verified the fix for the message-size limit. No playback or speaker settings
were changed. Real Spotify transfer and audible speaker verification remain open.
Architecture and protocol references are in the [ADR](adr-audio-sync-backend.md).

## Trying the interface

1. Open **Settings → Devices → Open Devices / Rooms**, or use the Devices / Rooms
   button beneath the player controls.
2. In **Rooms**, connect to `z-mac.local:1705` (or the server's LAN IP). Snapweb
   defaults to port 1780. The address is saved only when Save & connect is used.
3. Change a speaker's volume/mute, choose a room source, or open its timing control.
   Offline receivers remain visible with disabled controls.
4. In **Spotify devices**, refresh outputs and pair the server's Spotify source
   with the receiver it advertises. This saves a binding without transferring music.
5. In **Rooms**, select that Spotify source and choose **Play Spotify here**.
   The result confirms routing, while room/speaker mute states remain explicit.
