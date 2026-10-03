#!/usr/bin/env bash
# Bring up the Mac side of audio-sync after a reboot.
#
#   ./start.sh              # Spotify stream (output -> Speakers)
#   ./start.sh --system     # whole-system capture (output -> BlackHole, no Mac client)
#
# The ROG's client autostarts via a scheduled task at logon; this script only
# nudges it if it has not connected.

set -euo pipefail
cd "$(dirname "$0")"

MODE="spotify"
[[ "${1:-}" == "--system" ]] && MODE="system"

say() { printf '\n=== %s ===\n' "$1"; }

say "stopping anything already running"
pkill -f "snapclient -h 127.0.0.1" 2>/dev/null || true
pkill -f "snapserver -c" 2>/dev/null || true
sleep 2
pkill -f "sox -q -t coreaudio" 2>/dev/null || true
pkill -f "librespot" 2>/dev/null || true
sleep 1

if [[ "$MODE" == "spotify" ]]; then
  say "output -> MacBook Pro Speakers"
  SwitchAudioSource -s "MacBook Pro Speakers" -t output
else
  # Whole-system capture needs everything routed into BlackHole. Running the
  # Mac's snapclient in this mode would play back into that capture and double
  # on every other client, so it is deliberately skipped below.
  say "output -> BlackHole 2ch (system capture)"
  SwitchAudioSource -s "BlackHole 2ch" -t output
fi

say "starting snapserver"
nohup snapserver -c ./snapserver.conf > /tmp/snapserver.log 2>&1 &
sleep 6

if ! pgrep -f "snapserver -c" > /dev/null; then
  echo "snapserver failed to start. Last lines of /tmp/snapserver.log:" >&2
  tail -20 /tmp/snapserver.log >&2
  exit 1
fi

if [[ "$MODE" == "spotify" ]]; then
  say "starting Mac client"
  nohup snapclient -h 127.0.0.1 --hostID mac-local > /tmp/snapclient.log 2>&1 &
  sleep 4
else
  echo "(skipping Mac client: it would feed back into the BlackHole capture)"
fi

say "nudging the ROG if absent"
if ! ./status.sh 2>/dev/null | grep -q '^  rog'; then
  ssh -o ConnectTimeout=8 krupal-win "schtasks /Run /TN Snapclient" 2>/dev/null \
    && sleep 4 || echo "(could not reach the ROG over ssh; check it is awake and logged in)"
fi

if [[ "$MODE" == "spotify" ]]; then
  ./status.sh --spotify
  say "pointing Spotify at Snapcast"
  # librespot signs in with a cached OAuth credential, so it is API-visible
  # as soon as it starts. If that credential is missing this fails, and the
  # fallback below covers it -- see snapserver.conf for how to mint a new one.
  ./spotify-device.sh || cat <<'EOF'

Next: open Spotify, click the device picker (speaker icon, bottom right)
and select "Snapcast".
EOF
else
  ./status.sh --mac
fi
