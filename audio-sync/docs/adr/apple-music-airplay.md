# ADR: Feed Apple Music into Snapcast through AirPlay

## Context

Spotify Connect already feeds Snapcast through librespot, allowing the Mac and
Windows clients to play the same stream. Apple Music needs an equivalent input
while macOS keeps MacBook Pro Speakers as its default output. Whole-system
BlackHole capture can feed local Snapcast playback back into itself; a direct
multi-output path also bypasses Snapcast's synchronization on the Mac.

## Decision

Use Snapcast's `airplay://` source to own a Shairport Sync process. Advertise
it as `Snapcast AirPlay` and expose the stream as `AppleMusic`. Listen on RTSP
port 5001 because macOS's built-in receiver already occupies 5000 and 7000.
Do not start a separate Homebrew Shairport service.

Music selects only the AirPlay receiver. Both Snapcast clients select
`AppleMusic`; the Mac client plays through the default MacBook speakers and
Windows keeps its installed wired-headphone device selection.

## Consequences

The existing Snapcast LaunchAgent owns receiver startup and shutdown, and
Spotify remains a separate selectable source. No multi-output device is needed.
AirPlay adds playback-control delay, while both clients share the buffered
Snapcast stream. This supports Music's AirPlay output, not arbitrary app capture.

The installed configuration and this repository live in different directories;
deploy the source addition explicitly to preserve installation-specific
settings. Removing that source and selecting Spotify reverses the integration.
Windows audio-device invalidation still requires restarting the current client;
its detached launcher does not supervise the child process.
