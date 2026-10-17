#!/usr/bin/env bash
# Show what snapserver thinks is going on, and optionally switch streams.
#
#   ./status.sh             # report streams, clients, processes, devices
#   ./status.sh --spotify   # move every client to the Spotify stream
#   ./status.sh --apple-music # move every client to the AppleMusic stream
#   ./status.sh --mac       # move every client to the Mac (system capture) stream

set -uo pipefail
cd "$(dirname "$0")"

TARGET=""
case "${1:-}" in
  --spotify) TARGET="Spotify" ;;
  --apple-music) TARGET="AppleMusic" ;;
  --mac)     TARGET="Mac" ;;
  "")        ;;
  *) echo "usage: $0 [--spotify|--apple-music|--mac]" >&2; exit 2 ;;
esac

python3 - "$TARGET" <<'PY'
import json, socket, subprocess, sys

target = sys.argv[1] if len(sys.argv) > 1 else ""


def rpc(payload):
    s = socket.create_connection(("127.0.0.1", 1705), 3)
    s.sendall((json.dumps(payload) + "\r\n").encode())
    buf = b""
    while b"\n" not in buf:
        buf += s.recv(65536)
    s.close()
    return json.loads(buf.decode().split("\n")[0])


try:
    server = rpc({"id": 1, "jsonrpc": "2.0", "method": "Server.GetStatus"})["result"]["server"]
except (ConnectionRefusedError, OSError):
    print("snapserver is not running (nothing listening on 1705).")
    print("Start it with ./start.sh")
    sys.exit(1)

if target:
    for g in server["groups"]:
        if any(c["connected"] for c in g["clients"]):
            rpc({"id": 2, "jsonrpc": "2.0", "method": "Group.SetStream",
                 "params": {"id": g["id"], "stream_id": target}})
    server = rpc({"id": 1, "jsonrpc": "2.0", "method": "Server.GetStatus"})["result"]["server"]
    print(f"-> moved all connected clients to the '{target}' stream\n")

print("STREAMS")
for s in server["streams"]:
    print(f"  {s['id']:10} {s['status']}")

print("\nCLIENTS")
any_client = False
for g in server["groups"]:
    for c in g["clients"]:
        if c["connected"]:
            any_client = True
            v = c["config"]["volume"]
            print(f"  {c['id']:10} stream={g['stream_id']:8} "
                  f"vol={v['percent']:3}%{' MUTED' if v['muted'] else ''} "
                  f"latency={c['config']['latency']}ms")
if not any_client:
    print("  (none connected)")

print("\nPROCESSES")
for name, pat in (("snapserver", "snapserver -c"),
                  ("sox", "sox -q -t coreaudio"),
                  ("librespot", "librespot"),
                  ("shairport", "shairport-sync"),
                  ("snapclient", "snapclient -h 127.0.0.1")):
    r = subprocess.run(["pgrep", "-f", pat], capture_output=True)
    print(f"  {name:11} {'running' if r.returncode == 0 else 'NOT running'}")

out = subprocess.run(["SwitchAudioSource", "-c", "-t", "output"],
                     capture_output=True, text=True)
if out.returncode == 0:
    print(f"\nMac output device: {out.stdout.strip()}")

# Which Connect device Spotify is playing on. Reuses spotify-device.sh so the
# OAuth handling lives in one place; stays quiet if it is not set up.
spot = subprocess.run(["./spotify-device.sh", "--list"],
                      capture_output=True, text=True, timeout=30)
print("\nSPOTIFY DEVICES")
if spot.returncode == 0:
    lines = [l for l in spot.stdout.splitlines() if l.strip()]
    for l in lines:
        # "  * Name   Type   id" -> keep the marker, drop the id
        marker, rest = ("*" if l.startswith("  *") else " "), l[3:]
        name, _, tail = rest.partition("  ")
        kind = tail.strip().split()[0] if tail.strip() else ""
        print(f"  {marker} {name.strip():24} {kind}".rstrip())
    if not lines:
        print("  (none visible)")
    elif not any(l.startswith("  *") for l in lines):
        print("  (none active)")
    if "Snapcast" not in spot.stdout:
        print("  Snapcast is not visible to the Web API -- "
              "check librespot's cached credential (see snapserver.conf)")
else:
    print("  (unavailable -- try ./spotify-device.sh --list)")
PY
