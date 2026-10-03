#!/usr/bin/env bash
# Move Spotify Connect playback to the librespot "Snapcast" device.
#
#   ./spotify-device.sh             # switch to "Snapcast"
#   ./spotify-device.sh --list      # show available Connect devices
#   ./spotify-device.sh --auth      # run the one-time browser authorisation
#   ./spotify-device.sh "Some Name" # switch to a different device
#
# Needs a Spotify app (Client ID + secret) in ./.spotify-config, and Premium.
# See the "Switching devices from the terminal" section of the README.

set -euo pipefail
cd "$(dirname "$0")"

python3 - "${1:-Snapcast}" <<'PY'
import base64, http.server, json, os, secrets, sys, threading
import urllib.error, urllib.parse, urllib.request, webbrowser

CONFIG, TOKENS = ".env", ".spotify-token.json"
REDIRECT = "http://127.0.0.1:8888/callback"
SCOPES = "user-read-playback-state user-modify-playback-state"

arg = sys.argv[1]
list_only = arg == "--list"
force_auth = arg == "--auth"
target = "Snapcast" if arg.startswith("--") else arg


def die(msg):
    print(msg, file=sys.stderr)
    sys.exit(1)


def load_config():
    if not os.path.exists(CONFIG):
        die(f"No {CONFIG} found. Create it with:\n\n"
            f"  CLIENT_ID=your_client_id\n"
            f"  CLIENT_SECRET=your_client_secret\n\n"
            f"and add {REDIRECT} as a redirect URI in your Spotify app settings.")
    cfg = {}
    with open(CONFIG) as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                k, _, v = line.partition("=")
                cfg[k.strip()] = v.strip().strip('"').strip("'")
    for key in ("CLIENT_ID", "CLIENT_SECRET"):
        if not cfg.get(key):
            die(f"{CONFIG} is missing {key}")
    # A REFRESH_TOKEN in .env seeds the cache, skipping the browser step.
    if cfg.get("REFRESH_TOKEN") and not os.path.exists(TOKENS):
        save_tokens({"refresh_token": cfg["REFRESH_TOKEN"]})
    return cfg["CLIENT_ID"], cfg["CLIENT_SECRET"]


def basic_auth(cid, secret):
    return base64.b64encode(f"{cid}:{secret}".encode()).decode()


def post_token(cid, secret, data):
    req = urllib.request.Request(
        "https://accounts.spotify.com/api/token",
        data=urllib.parse.urlencode(data).encode(),
        headers={"Authorization": "Basic " + basic_auth(cid, secret),
                 "Content-Type": "application/x-www-form-urlencoded"})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        die(f"Token request failed ({e.code}): {e.read().decode()}")


def authorise(cid, secret):
    """One-time browser consent; caches the refresh token."""
    state = secrets.token_urlsafe(16)
    url = "https://accounts.spotify.com/authorize?" + urllib.parse.urlencode({
        "client_id": cid, "response_type": "code", "redirect_uri": REDIRECT,
        "scope": SCOPES, "state": state})

    box = {}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            box.update({k: v[0] for k, v in q.items()})
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.end_headers()
            ok = "code" in box and box.get("state") == state
            self.wfile.write(b"<h2>Authorised. You can close this tab.</h2>"
                             if ok else b"<h2>Authorisation failed.</h2>")

        def log_message(self, *a):
            pass

    srv = http.server.HTTPServer(("127.0.0.1", 8888), Handler)
    threading.Thread(target=srv.handle_request, daemon=True).start()

    print("Opening your browser to authorise this app...")
    print(f"If it does not open, visit:\n  {url}\n")
    webbrowser.open(url)

    srv_thread_deadline = 180
    t = threading.Event()
    t.wait(0)
    for _ in range(srv_thread_deadline * 10):
        if box:
            break
        t.wait(0.1)
    srv.server_close()

    if "error" in box:
        die(f"Authorisation denied: {box['error']}")
    if "code" not in box:
        die("Timed out waiting for authorisation.")
    if box.get("state") != state:
        die("State mismatch - aborting.")

    tok = post_token(cid, secret, {
        "grant_type": "authorization_code", "code": box["code"],
        "redirect_uri": REDIRECT})
    save_tokens(tok)
    print("Authorised.\n")
    return tok["access_token"]


def save_tokens(tok):
    old = {}
    if os.path.exists(TOKENS):
        with open(TOKENS) as f:
            old = json.load(f)
    if "refresh_token" not in tok and "refresh_token" in old:
        tok["refresh_token"] = old["refresh_token"]
    fd = os.open(TOKENS, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(tok, f)


def access_token(cid, secret):
    if force_auth or not os.path.exists(TOKENS):
        return authorise(cid, secret)
    with open(TOKENS) as f:
        tok = json.load(f)
    refreshed = post_token(cid, secret, {
        "grant_type": "refresh_token", "refresh_token": tok["refresh_token"]})
    save_tokens(refreshed)
    return refreshed["access_token"]


def api(token, method, path, body=None):
    req = urllib.request.Request(
        "https://api.spotify.com/v1" + path, method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": "Bearer " + token,
                 "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


cid, secret = load_config()
token = access_token(cid, secret)

status, data = api(token, "GET", "/me/player/devices")
if status != 200:
    die(f"Could not list devices ({status}): {data}")
devices = data.get("devices", [])

if list_only:
    if not devices:
        print("No Spotify Connect devices visible.")
    for d in devices:
        print(f"  {'*' if d['is_active'] else ' '} {d['name']:24} "
              f"{d['type']:12} {d['id']}")
    sys.exit(0)

if force_auth:
    print("Authorisation complete. Run without --auth to switch devices.")
    sys.exit(0)

match = next((d for d in devices if d["name"] == target), None)
if not match:
    names = ", ".join(d["name"] for d in devices) or "(none)"
    die(f"No Connect device named '{target}'.\nVisible devices: {names}\n\n"
        f"If 'Snapcast' is missing, check librespot is running "
        f"(./status.sh) and advertising:\n  dns-sd -B _spotify-connect._tcp")

if match["is_active"]:
    print(f"Already playing on '{target}'.")
    sys.exit(0)

status, body = api(token, "PUT", "/me/player", {"device_ids": [match["id"]]})
if status == 204:
    print(f"-> playback moved to '{target}'")
elif status == 404:
    die("No active playback session. Start something playing in Spotify first.")
elif status == 403:
    die(f"Refused (403). Transfer requires Spotify Premium.\n{body}")
else:
    die(f"Transfer failed ({status}): {body}")
PY
