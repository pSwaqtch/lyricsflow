# ADR: Separate room control from audio transport and presentation

## Context

Devices / Rooms must control the existing Snapcast installation even when
Spotify is disconnected. Snapweb and other controllers can change the same rooms.
A lost response does not prove that a volume, stream, or Spotify transfer command
failed. Spotify playback transfer and Snapcast stream selection cannot commit as
one transaction.

## Decision

Implement the backend in `app/lib/audio_sync`, with Spotify device capabilities
in `app/lib/playback`. `AudioSyncBackend` owns configuration, a Snapcast session,
room commands, and a Spotify device controller. It has no widget or service-host
dependencies. The UI will consume its state and operations in a separate pass.

Use Snapcast's newline-delimited JSON-RPC TCP control protocol, with an injectable
transport, bounded frames and pending requests, request deadlines, coalesced
snapshot refreshes, periodic health checks, and capped reconnect backoff. Every
reconnect requires a new server snapshot. Room commands are absolute settings,
serialized locally, and verified by a subsequent snapshot. Lost writes are not
replayed. Old snapshots remain available with explicit stale connection state.

Persist the server and Snapweb addresses plus explicit stream-ID to Spotify
device-ID bindings in one versioned preferences value. No machine-specific host
is baked into the backend. Only Spotify receiver streams can be bound; display
names never establish identity. Raw Snapcast source URLs are discarded because
they can contain credentials.

Reuse the existing PKCE session for Spotify device discovery and transfer. Share
concurrent token refreshes and reject results belonging to a previous account.
Transfers are confirmed by reading Spotify playback state. Optional monitoring
refreshes device state; old observations expire even when monitoring is stopped.
Respect rate-limit cooldowns and never automatically resend a transfer.

For a room transfer, verify the Spotify receiver first, then change the room's
stream, then read both systems again. Reject a room stream changed elsewhere
since the operation began. Report the completed stages on partial failure;
automatic rollback could overwrite a newer change in Spotify or Snapweb.

## Consequences

Audio remains supervised by the existing OS services. Disconnecting this backend
or exiting Lyricsflow closes control connections without stopping audio. Service
installation, LaunchAgent migration, embedded receivers, and lyric-delay
calibration remain separate milestones.

The TCP interface is the existing LAN control interface, not an Internet-facing
service. Initial connection and individual Snapcast requests default to five
seconds. Frames are capped at 16 MiB and pending requests at 64. The initial
1 MiB cap rejected a live 3.7 MB status response containing embedded AirPlay album
artwork. The larger bounded cap permits those responses; models still discard
artwork and credential-bearing source URLs. Notifications
coalesce over 100 ms; health snapshots run every 15 seconds; reconnect delays cap
at 30 seconds. Large installations can revisit these explicit limits.

Neither Snapcast nor Spotify offers a cross-system transaction. Read/check/write
cannot prevent every external race, so the final observed state determines
success. A matching route identifies the intended source; it does not assert
that speakers are audible or lyrics are acoustically calibrated.

Backend compilation does not validate actual LAN devices, account permissions,
or speaker behavior. Those checks accompany the subsequent Devices / Rooms UI.

Protocol references: [Snapcast control API](https://github.com/badaix/snapcast/blob/develop/doc/json_rpc_api/control.md),
[Spotify devices](https://developer.spotify.com/documentation/web-api/reference/get-a-users-available-devices),
[Spotify transfer](https://developer.spotify.com/documentation/web-api/reference/transfer-a-users-playback),
[Apple local-network access](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy).
