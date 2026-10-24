#!/bin/bash
# Apple Music AirPlay receiver -> the always-on Snapcast server's TCP source.
# Pick "Snapcast AirPlay" in Music's AirPlay picker (Mac or iPhone).
# Exits when either side dies so launchd restarts the pair.
HOST=${SNAP_HOST:-100.89.203.96}
fifo=$(mktemp -u /tmp/applemusic-feed.XXXXXX)
mkfifo "$fifo"
/usr/bin/nc "$HOST" 4953 < "$fifo" & nc_pid=$!
/opt/homebrew/bin/shairport-sync -a "Snapcast AirPlay" -p 5001 -o stdout \
  > "$fifo" 2>>/tmp/shairport.log & sp_pid=$!
trap 'kill $nc_pid $sp_pid 2>/dev/null; rm -f "$fifo"' EXIT
while kill -0 $nc_pid 2>/dev/null && kill -0 $sp_pid 2>/dev/null; do sleep 2; done
