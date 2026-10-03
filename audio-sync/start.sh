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

# The Mac side runs as two LaunchAgents (see launchd/ in this repo), so audio
# survives quitting Terminal.app and comes back at login.
#
# This needs a real agent, not backgrounding. macOS tracks a "responsible
# process" chain separately from Unix process groups: anything spawned from a
# terminal stays Terminal.app's responsibility and dies when Terminal quits --
# even with PPID 1, its own process group and no controlling tty. launchctl
# submit was not enough either: those jobs are scoped LimitLoadToSessionType
# = Aqua and carry no KeepAlive.
#
# This script now just (re)starts those agents. The menubar app
# ("AudioSync Tray") does the same thing from the GUI.
UID_NUM="$(id -u)"
AGENTS="$HOME/Library/LaunchAgents"

agent_up() {
  local label="$1"
  if launchctl print "gui/$UID_NUM/$label" >/dev/null 2>&1; then
    launchctl kickstart -k "gui/$UID_NUM/$label" >/dev/null 2>&1
  else
    launchctl bootstrap "gui/$UID_NUM" "$AGENTS/$label.plist" >/dev/null 2>&1
  fi
}

say "stopping anything already running"
# bootout, not pkill: KeepAlive would respawn anything merely killed.
launchctl bootout "gui/$UID_NUM/com.audiosync.client" 2>/dev/null || true
launchctl bootout "gui/$UID_NUM/com.audiosync.server" 2>/dev/null || true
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
agent_up com.audiosync.server
sleep 6

if ! pgrep -f "snapserver -c" > /dev/null; then
  echo "snapserver failed to start. Last lines of /tmp/snapserver.log:" >&2
  tail -20 /tmp/snapserver.log >&2
  exit 1
fi

if [[ "$MODE" == "spotify" ]]; then
  say "starting Mac client"
  agent_up com.audiosync.client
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
