# audio-sync

Synchronized multi-room audio across a Mac, a Windows machine, and an Android
phone on the same LAN, using [Snapcast](https://github.com/snapcast/snapcast).

Snapcast was chosen over Airfoil (the original idea) because it is free, runs on
all three platforms, and does genuine timestamped sync — every client plays the
same sample at the same wall-clock moment, rather than just receiving a stream
independently.

## Prerequisites

Already installed on this Mac; listed for rebuilding elsewhere.

```sh
brew install snapcast sox librespot switchaudio-osx
brew install --cask blackhole-2ch      # needed only for the Mac (system) stream
```

| Tool | Why |
|---|---|
| `snapcast` | server + client (0.35.0; keep the ROG's client on the same version) |
| `sox` | captures BlackHole via CoreAudio — **not** ffmpeg, see below |
| `librespot` | Spotify Connect receiver for the `Spotify` stream |
| `switchaudio-osx` | sets the output device from the CLI |
| `blackhole-2ch` | virtual device for whole-system capture |

The ROG needs snapclient at `C:\snapcast\` and a `Snapclient` scheduled task —
see [ROG (Windows 11) setup](#rog-windows-11-setup).

## After a reboot — getting audio playing again

Nothing on the Mac autostarts. The ROG's client does, via a scheduled task.
Run `./start.sh` from the repo root, or do it by hand:

```sh
# 1. Mac output must be the SPEAKERS (not BlackHole) for the Spotify stream
SwitchAudioSource -s "MacBook Pro Speakers" -t output

# 2. Server — launches sox and librespot as its two sources
snapserver -c ./snapserver.conf &

# 3. Mac's own client
snapclient -h 127.0.0.1 --hostID mac-local &
```

Then:

4. **In Spotify**, click the device picker (speaker icon, bottom right) and
   select **"Snapcast"**. Playback goes through Spotify Connect from here.
5. **Check the ROG connected.** Its scheduled task runs at logon, so it needs
   someone logged in on that machine. If it is missing:
   `ssh krupal-win "schtasks /Run /TN Snapclient"`

Verify everything came up:

```sh
./status.sh
```

Expect two connected clients, both on the `Spotify` stream. If a client sits
on the wrong stream, `./status.sh --spotify` moves both to it.

Stream states depend on what is playing:

| Stream | State | Meaning |
|---|---|---|
| `Spotify` | `idle` | No Spotify Connect session — pick "Snapcast" in Spotify |
| `Spotify` | `playing` | Connected and streaming |
| `Mac` | `playing` | Normal: sox always captures, even silence |

`Mac` reads `playing` whenever the server is up, because sox delivers a
continuous stream regardless of whether anything is routed to BlackHole.

The two sources are mutually exclusive in practice — see
[Local playback on the Mac](#local-playback-on-the-mac).

## Topology

```
  Spotify app ──(Spotify Connect)──> librespot ──┐
                                                 │
  system audio ──> BlackHole 2ch ──> sox ────────┤
                                                 │
                          Mac (z-mac.local) ── snapserver ──┬── snapclient (Mac → Speakers)
                                                            ├── snapclient (ROG, 192.168.1.10)
                                                            └── Snapdroid  (Android)   [pending]
```

Two independent sources, selectable per group:

| Stream | Source | Captures |
|---|---|---|
| **`Spotify`** | librespot | Spotify only — notifications and calls stay out |
| **`Mac`** | sox + BlackHole | Everything the Mac plays |

Audio is encoded as FLAC and distributed to all clients, which play it in
timestamped sync.

**Currently on the `Spotify` stream**, with system output set to *MacBook Pro
Speakers*. The two sources are mutually exclusive in practice: the `Mac`
stream only carries audio when system output points at BlackHole, and doing
that silences the Mac's own speakers (see
[Local playback on the Mac](#local-playback-on-the-mac)).

## Current state

| Device  | Role            | Address        | Autostart | Status |
|---------|-----------------|----------------|-----------|--------|
| Mac     | server + client | `z-mac.local`  | No        | Working |
| ROG     | client          | 192.168.1.10   | Yes (task)| Working |
| Android | client          | —              | —         | Not set up |

Ports: **1704** streaming, **1705** JSON-RPC control, **1780** web UI.
The macOS firewall is disabled, so no port rules were needed.

## Spotify-only capture (librespot)

`librespot` is a **documented first-class Snapcast source**: snapserver
launches it and reads audio from its stdout. Spotify streams to it over
Spotify Connect, so BlackHole is not involved at all on this path — no device
routing, no capture, no feedback loop.

```sh
brew install librespot
```

To use it: open Spotify, click the **device picker** (speaker icon, bottom
right) and select **"Snapcast"**. Then point a group at the `Spotify` stream
in the web UI.

Playback control moves to Spotify Connect — the Mac's Spotify app becomes a
remote, and audio no longer comes out of the app locally. It comes back via
snapclient like any other client.

**Auth is a cached OAuth credential.** librespot 0.8 removed username/password
auth entirely (Spotify retired that API), leaving interactive OAuth — but it
is interactive only once, and `--system-cache` persists the result so later
starts sign in on their own. No credentials appear in the config; they live in
`~/.cache/librespot/credentials.json`.

Zeroconf discovery still works alongside it (the device shows up in the app's
picker either way), but signing in is what registers librespot against the
account, which is what makes it reachable from the Web API — see
[Switching devices from the terminal](#switching-devices-from-the-terminal).

Verify it is advertising:

```sh
dns-sd -B _spotify-connect._tcp        # expect an entry named "Snapcast"
```

If "Snapcast" does not appear in Spotify's picker: both must be on the same
LAN, and the app sometimes needs a restart to re-scan.

### Switching devices from the terminal

`./spotify-device.sh` moves Spotify Connect playback to the `Snapcast` device
over the Web API, so the device picker does not have to be clicked by hand.
`start.sh` calls it automatically at the end of a `spotify`-mode start.

```sh
./spotify-device.sh             # switch to "Snapcast"
./spotify-device.sh --list      # show devices the Web API can see
./spotify-device.sh --auth      # one-time browser authorisation
./spotify-device.sh "Some Name" # switch to a different device
```

Credentials live in `.env` (gitignored, chmod 600):

```
CLIENT_ID=...
CLIENT_SECRET=...
```

Register `http://127.0.0.1:8888/callback` as a redirect URI in the app at
developer.spotify.com, then run `./spotify-device.sh --auth` once. The scopes
are `user-read-playback-state` and `user-modify-playback-state`; a refresh
token minted for other scopes returns `401 Permissions missing`. The cached
token lands in `.spotify-token.json` (gitignored, chmod 600) and refreshes
itself from then on.

> **A zeroconf device is invisible to the Web API until it authenticates
> against the account.** librespot advertises over mDNS, but `GET
> /me/player/devices` only lists devices registered server-side — so with
> zeroconf-only auth, `dns-sd -B _spotify-connect._tcp` shows `Snapcast`
> while `--list` does not, and the switch fails after every restart.
>
> This is why librespot runs with a cached OAuth credential
> (`--system-cache`, see `snapserver.conf`). It signs in at startup, so the
> device is API-visible immediately and no picking in the app is ever needed.
> If `--list` stops showing `Snapcast`, the credential is likely gone — mint
> it again with the command in `snapserver.conf`.

Transfer needs an **active playback session** — with nothing playing anywhere,
Spotify returns 404. It is also Premium-only.

> librespot outputs a fixed **44100:16:2**, and that is what clients receive
> on this stream — snapserver does not upconvert it to match the `Mac`
> stream's 48000. Clients negotiate 44100 and their output device resamples if
> needed (the ROG's WASAPI device reports accepting 48000). This is unrelated
> to the avfoundation resampling problems below, which were a *rate deficit*,
> not a rate mismatch.

## How the Mac capture works

macOS has no native "capture system audio" API that Snapcast can read, and
Snapcast's `alsa` source type is Linux-only. The workaround is a virtual audio
device plus a capture tool:

**Capture is done with `sox`, not ffmpeg.** ffmpeg's avfoundation input
delivers only ~86% of realtime on this machine — 60s of wall clock yields
~51s of audio. Because the source permanently underproduces, every client
starves at a constant rate: snapclient's buffer error sits locked at
−50ms..−90ms and never converges, heard as crackle plus lag. sox reads
CoreAudio directly and measures 99.78% over 60s with zero gaps.

FFmpeg's own developers describe the avfoundation audio input as
["essentially unusable for audio"](https://ffmpeg.org/pipermail/ffmpeg-devel/2021-December/290589.html)
because it drops frames. Still present in ffmpeg 8.0.1.

1. **BlackHole 2ch** (`brew install --cask blackhole-2ch`) creates a virtual
   output device that loops back to an input.
2. **System output is set to BlackHole 2ch** (System Settings → Sound →
   Output). Everything the Mac plays goes into the capture.
3. **sox** (`brew install sox`) reads BlackHole via CoreAudio and pipes raw
   PCM to snapserver, configured as a `process://` source in
   `snapserver.conf`.

sox takes the device *name*, quoted: `-t coreaudio "BlackHole 2ch"`. The
quotes survive the source URI's query string, and there is no device index
to drift when audio hardware is added or removed.

All devices in the chain must agree on **48000 Hz**. Check in Audio MIDI
Setup; `system_profiler SPAudioDataType` prints the current rate of each. A
rate mismatch makes CoreAudio resample continuously, which was a real bug
here once: Speakers and the Multi-Output Device sat at 44100 while BlackHole
was at 48000.

## Local playback on the Mac

**On the `Spotify` stream this just works.** Set system output to the
Speakers and run the Mac's snapclient:

```sh
SwitchAudioSource -s "MacBook Pro Speakers" -t output   # brew install switchaudio-osx
snapclient -h 127.0.0.1 --hostID mac-local
```

Both machines then play from Snapcast on the same timeline, so the Mac's
latency is trimmable in the web UI like any other client. Nothing routes to
BlackHole, so there is no loop — verified at −90.3 dBFS on the capture device
while music plays.

**On the `Mac` stream it does not work, and makes things worse.** That stream
requires system output to be BlackHole, and `snapclient` plays to CoreAudio's
*default output device* — which would then be BlackHole. Its playback feeds
straight back into the capture: the Mac still hears nothing and the ROG hears
the audio doubled. This build cannot be pointed elsewhere — `--player
"coreaudio:?"` reports *"No options available for coreaudio"*, and there is
no `-s`/device flag.

So for whole-system capture *with* local sound, the only option is a
**Multi-Output Device** in Audio MIDI Setup containing **MacBook Pro Speakers
+ BlackHole 2ch**, set as the system output — and no Mac snapclient.

> **The clock assignment matters.** `MacBook Pro Speakers` must be the
> **Primary Device**, with **drift correction enabled on BlackHole 2ch**.
> Getting this backwards causes audible flickering on every client: BlackHole
> is a virtual device with no hardware clock, so making it the timing master
> forces macOS to resample real hardware against a software clock, and samples
> are dropped on the BlackHole side when that correction slips.
>
> Measured over an identical 30s capture — before (BlackHole primary): 10.7ms,
> 32.2ms, 53.4ms and 44.5ms mid-stream gaps. After (Speakers primary): zero
> mid-stream gaps.

Note the tradeoff there: with a Multi-Output Device the Mac hears audio
*directly*, bypassing Snapcast, so it plays ~400ms **ahead** of the ROG and
its latency cannot be trimmed. The `Spotify` stream has no such problem,
because the Mac goes through snapclient like everyone else.

### Capturing one app only

Solved for Spotify by [librespot](#spotify-only-capture-librespot) — it
receives from the app directly, so no capture or routing is involved.

For **any other single app**, it remains impossible with this toolchain:

| Layer | Why not |
|---|---|
| sox | Captures a *device*, not a process |
| Spotify | No output-device picker in this version (checked `~/Library/Application Support/Spotify/prefs` — no audio-device key) |
| Background Music | Per-app *volume* only; one global output device. Tried and uninstalled |
| snapclient | Cannot select an output device |

macOS 14.4+ has a real per-app capture API (Core Audio process taps), but
nothing in this chain uses it. The tools that do are paid — Loopback (~$99)
is the one built for this; Audio Hijack (~$59) also works.

## Running it

The Mac server does not survive a reboot and is started manually. The ROG
client autostarts.

Use the scripts rather than doing this by hand:

| Command | Does |
|---|---|
| `./start.sh` | Full bring-up for the **Spotify** stream: output → Speakers, server, Mac client, nudges the ROG |
| `./start.sh --system` | Bring-up for the **Mac** (whole-system) stream: output → BlackHole, and *no* Mac client |
| `./status.sh` | Streams, clients, processes, current output device |
| `./status.sh --spotify` | Move every connected client to the `Spotify` stream |
| `./status.sh --mac` | Move every connected client to the `Mac` stream |

`start.sh` kills anything already running first, so it is safe to re-run.

By hand, if you prefer:

```sh
# Start the server (from the repo root, so ./snapserver.conf resolves)
snapserver -c ./snapserver.conf

# Mac's own client (safe on the Spotify stream — see the warning below)
snapclient -h 127.0.0.1 --hostID mac-local
```

Both **sox** and **librespot** are launched by snapserver as stream sources —
do not start them separately.

> Do **not** start a snapclient on the Mac while system output is BlackHole
> (i.e. while using the `Mac` stream). It plays back into the capture, so the
> ROG hears everything doubled. It is safe on the `Spotify` stream, where
> output is the Speakers. See
> [Local playback on the Mac](#local-playback-on-the-mac).

Switching a group between streams, from the CLI:

```sh
python3 - <<'EOF'
import socket, json
def rpc(p):
    s=socket.create_connection(('127.0.0.1',1705),3)
    s.sendall((json.dumps(p)+'\r\n').encode())
    buf=b''
    while b'\n' not in buf: buf+=s.recv(65536)
    s.close(); return json.loads(buf.decode().split('\n')[0])

st=rpc({"id":1,"jsonrpc":"2.0","method":"Server.GetStatus"})['result']['server']
for g in st['groups']:
    for c in g['clients']:
        if c['connected']:
            rpc({"id":2,"jsonrpc":"2.0","method":"Group.SetStream",
                 "params":{"id":g['id'],"stream_id":"Spotify"}})   # or "Mac"
            print(c['id'], '-> Spotify')
EOF
```

Note that `nc` is awkward here — group IDs are UUIDs containing `-`, which zsh
tries to interpret. Use the Python form above.

Web UI (Snapweb) for per-client volume and latency trim:
<http://z-mac.local:1780>

Check who is connected:

```sh
echo '{"id":1,"jsonrpc":"2.0","method":"Server.GetStatus"}' \
  | nc -w 3 127.0.0.1 1705 | python3 -m json.tool
```

## Web UI (Snapweb)

`snapweb/` in this repo is **Snapweb v0.9.3**, the real control UI, downloaded
from the [snapweb releases](https://github.com/snapcast/snapweb/releases) and
pointed at by `doc_root` in `snapserver.conf`.

This is checked into the project rather than left in the Homebrew Cellar for two
reasons: Homebrew ships only a *placeholder* page at
`/opt/homebrew/share/snapserver/snapweb/` — pointing `doc_root` there just
serves a "configure your doc_root" message — and Cellar contents are wiped on
package upgrade.

If port 1780 shows a "Snapcast Default Page" or "Snapweb Placeholder", either
`doc_root` is unset or it is pointing at the Homebrew stub.

To upgrade Snapweb later, replace the contents of `snapweb/` with a newer
release and restart the server. The asset filenames are content-hashed
(`assets/index-<hash>.js`), so extract fresh rather than merging over the top.

## ROG (Windows 11) setup

snapclient v0.35.0 lives in `C:\snapcast\`, downloaded from the
[v0.35.0 release](https://github.com/snapcast/snapcast/releases/tag/v0.35.0)
(`snapclient_win64.zip`). Keep the client version matching the server.

It runs as a **scheduled task**, not a service and not a plain SSH-launched
process:

```
schtasks /Create /TN "Snapclient" ^
  /TR "C:\snapcast\snapclient.exe -h z-mac.local --hostID rog" ^
  /SC ONLOGON /RL HIGHEST /F
```

The task created that way carries two defaults that eventually kill the
client, so it is now defined from XML instead (`snapclient-task.xml` in this
repo):

- **`ExecutionTimeLimit`** defaults to **72 hours**, after which Windows stops
  the task even though nothing is wrong. Set to `PT0S` (no limit).
- **No restart on failure.** Added `RestartOnFailure` at 1-minute intervals,
  so a dropped connection or crash recovers on its own.

Install or reinstall it with:

```
schtasks /Create /TN Snapclient /XML C:\Windows\Temp\snapclient-task.xml /F
```

> The XML must be **UTF-16 with a BOM** or `schtasks` rejects it as
> *"malformed / one root element"*. `iconv -t UTF-16LE` is not enough — it
> omits the BOM. Use Python's `.encode('utf-16')`, which includes it.

Two constraints forced this:

- **Processes launched over SSH are killed when the session closes.** Windows
  puts them in a job object tied to the session, so `start /B` and
  `Start-Process -WindowStyle Hidden` both died on disconnect. This showed up as
  the client registering with the server and then immediately going
  `connected=False`.
- **A Windows service would not work either.** Services run in Session 0, which
  has no access to audio devices, so it would run silently forever.

A logon-triggered scheduled task runs in the interactive session (audio works)
and outlives SSH.

Manual control:

```
schtasks /Run /TN Snapclient
schtasks /End /TN Snapclient
```

The client currently outputs to device `0: default` (Realtek speakers). List
alternatives with `C:\snapcast\snapclient.exe --list` and pass `-s <index>` to
change it. Unlike the macOS build, the Windows (WASAPI) player *does* support
device selection.

### Clock sync

The ROG shipped with **no time server configured** — `w32tm /query /status`
reported `Source: Local CMOS Clock`, free-running off the motherboard and
~0.9s behind the Mac. Fixed with:

```
w32tm /config /manualpeerlist:"time.windows.com,0x9" /syncfromflags:manual /update
net stop w32time & net start w32time
w32tm /resync
```

Verify with `w32tm /query /status` — `Last Successful Sync Time` should be
populated and `Source` should name the peer, not `Local CMOS Clock`.

This does **not** affect Snapcast sync: clients align to server timestamps via
Snapcast's own handshake, not the system clock. Worth fixing anyway, and it
rules the clock out when chasing sync problems.

### Smart App Control

The binary was initially blocked with *"blocked by your organization's Device
Guard policy"*. The cause was **Smart App Control**, which blocks unsigned
executables — snapclient is unsigned open-source software.

It was turned off to allow this. **That decision is irreversible**: Smart App
Control cannot be re-enabled without reinstalling Windows, and it has no
per-application exception list.

## Android setup (pending)

Install **Snapdroid** from the Play Store and point it at `z-mac.local`, or let
it auto-discover. Expect to need more latency headroom than the wired clients —
WiFi jitter is usually what forces the buffer up.

## Configuration notes

See `snapserver.conf`. It defines **two sources** — `Mac` (sox + BlackHole)
and `Spotify` (librespot). Both run whenever the server runs; clients choose
between them per group.

Values worth understanding:

- **`buffer = 400`** — end-to-end latency in ms. Was 1000, which was only
  needed to mask the old ffmpeg capture starving the clients; with the sox
  source, 400 runs with zero buffer errors. Lower means less lag but less
  headroom for WiFi hiccups — raise it if crackle returns. Android over WiFi
  is typically what forces it back up.
- **`codec = flac`** — lossless, roughly half the bandwidth of raw PCM, low CPU.
- **`idle_threshold = 30000`** — 30s of silence before the stream is marked
  idle. The default is low enough that quiet passages trigger it, causing
  `playing`/`idle` flapping heard as audio cutting out.
- **`log_stderr=true`** — forwards sox's stderr into the server log, so a
  failing capture is visible rather than silent.
- **`killall=true`** (librespot source) — stops a stale librespot from
  holding the zeroconf name, which would leave "Snapcast" advertised but
  unreachable.

Per-client latency trim lives in the web UI, not this file. If one device
audibly lags another, nudge its latency there rather than changing the global
buffer.

> A per-client trim is for *offsets between clients*. It cannot fix a source
> that underproduces — that starves every client at a growing rate, and no
> fixed offset absorbs it. See the crackle entry under Troubleshooting.

## Latency tuning

Two different numbers, often confused:

- **End-to-end latency** — how far behind the source everything plays. Floor
  here is roughly `buffer` (400ms) plus the client's device buffer (100ms on
  the Mac). **Sub-100ms is not achievable**: Snapcast buffers deliberately so
  every client can hit a common timestamp. It is a synchronization system, not
  a low-latency one.
- **Inter-client offset** — how far the two speakers drift from *each other*.
  This is what makes them sound like one source instead of an echo, and it is
  what the per-client latency trim adjusts. **5–10ms here is very achievable**,
  and is what to aim for.

Tune by ear, bisecting — hearing detects inter-speaker offset far better than
absolute latency:

1. Stand where both speakers are clearly audible
2. Set the trim to 0 and note which speaker leads
3. Step ±30ms, then ±15, ±8, ±4 — halving each time
4. Stop when you cannot tell which leads; that is inside ~5ms

Set it in the web UI, or:

```sh
python3 -c "
import socket,json
s=socket.create_connection(('127.0.0.1',1705),3)
s.sendall((json.dumps({'id':1,'jsonrpc':'2.0','method':'Client.SetLatency',
  'params':{'id':'rog','latency':20}})+'\r\n').encode())
print(s.recv(4096).decode())"
```

### measure-offset.py

`./measure-offset.py` attempts this objectively: it mutes each client in turn,
restarts the Spotify track so both recordings begin at the same musical
moment, records through the Mac's mic, and cross-correlates.

**It did not work on this hardware.** The mic sits inches from the Mac's
speakers and across the room from the ROG's, so the ROG recorded 13dB quieter
(peak 2668 vs 22062) — near the noise floor, and correlation never rose above
~0.1. The mic's auto-gain adapting mid-recording makes it worse.

It is kept because the method is sound where both speakers reach the mic at
comparable levels — placing the Mac midway between them would likely be
enough. It refuses to report a number when correlation is too weak, rather
than guessing.

## Troubleshooting

**No audio reaching the server.** Confirm the Mac's system output is set to
BlackHole 2ch (or a Multi-Output Device containing it), not the speakers
directly. Then verify BlackHole is actually carrying signal:

```sh
sox -q -t coreaudio "BlackHole 2ch" -t raw -r 48000 -b 16 -e signed-integer \
  -c 2 /tmp/test.raw trim 0 4
python3 -c "
import array,math
a=array.array('h'); a.frombytes(open('/tmp/test.raw','rb').read())
pk=max(abs(x) for x in a)
print(f'peak {pk} ({20*math.log10(pk/32768) if pk else -99:.1f} dBFS)')"
```

A peak near `0` (about `-99 dBFS`) means silence — audio is not routed into
BlackHole. Real signal reads around `-7 dBFS` during playback.

**Audio cuts out repeatedly.** Check whether the stream is flapping between
`playing` and `idle` — when idle, the server stops sending audio entirely:

```sh
grep -E "State changed" <server log> | tail -20
```

Rapid `playing => idle => playing` transitions mean `idle_threshold` is too low
and normal quiet passages are being read as "stream stopped". It is set to
30000 (30s) in `snapserver.conf` for this reason. This affects every client at
once, but sounds worse on remote clients, which must also refill their buffer
after each cut.

**Audio crackles and lags on a client.** Check whether the source is keeping
up with realtime — this was the cause of the long-running bad stream, and no
buffer or latency setting fixes it:

```sh
S=$(date +%s.%N)
sox -q -t coreaudio "BlackHole 2ch" -t raw -r 48000 -b 16 -e signed-integer \
  -c 2 /tmp/rt.raw trim 0 30
E=$(date +%s.%N)
python3 -c "
import os; n=os.path.getsize('/tmp/rt.raw')//4
print(f'{n/48000:.2f}s audio in {$E-$S:.2f}s wall -> {n/48000/($E-$S)*100:.1f}% realtime')"
```

Anything below ~99% means the source is underproducing and clients will
starve at a constant rate. Confirm from the client side: snapclient only logs
`pMiniBuffer->mean()` when the error exceeds 50ms, so a healthy stream logs
*nothing*. Persistently negative values mean starvation.

Two things that look like fixes but are not:

- **Raising client latency.** The deficit grows without bound, so no fixed
  buffer absorbs it.
- **`-af aresample=async=1`.** It stretches the short stream up to the
  declared rate, which is audible as a ~2-semitone pitch shift.

**Audio flickers / stutters on clients.** If a Multi-Output Device is in use,
check its clock assignment first (see above) — that was the cause once
already. To confirm whether the *capture* is at fault rather than the network,
capture 30s and scan for gaps:

```sh
sox -q -t coreaudio "BlackHole 2ch" -t raw -r 48000 -b 16 -e signed-integer \
  -c 2 /tmp/cap.raw trim 0 30
python3 - <<'EOF'
import array
a = array.array('h'); a.frombytes(open('/tmp/cap.raw','rb').read())
print(f'captured {len(a)//2/48000:.2f}s')
runs=[]; cur=0; start=0
for i in range(0, len(a), 2):
    if a[i]==0 and a[i+1]==0:
        if cur==0: start=i//2
        cur+=1
    else:
        if cur>240: runs.append((start/48000, cur/48000*1000))
        cur=0
print('gaps >5ms:', len(runs))
for p,l in runs[:10]: print(f'  at {p:6.2f}s {l:8.1f} ms')
EOF
```

A healthy capture shows no mid-stream gaps. Ignore a gap at `0.00s` (device
startup) and any long gap that corresponds to actual silence in the source.

To prove a fault is BlackHole-specific rather than general to the machine,
repeat the capture against the built-in microphone
(`-t coreaudio "MacBook Pro Microphone"`, with `-c 1`) — it should show zero
gaps under the same conditions.

> A shortfall on *both* devices points at the capture backend, not at
> BlackHole. That is how the ffmpeg problem was finally identified: the mic
> shared the same ~86% deficit, which ruled BlackHole out.

Do not use ffmpeg's `-t` duration to measure the rate — it under-reports on
its own, and ffmpeg prints `speed=1x` even while dropping ~14% of frames.
Time the process externally against the wall clock instead.

**"Snapcast" missing from Spotify's device picker.** Check that librespot is
running and advertising:

```sh
pgrep -fl librespot
dns-sd -B _spotify-connect._tcp        # expect an entry named "Snapcast"
```

If it is advertising but Spotify does not list it, both must be on the same
LAN, and the app sometimes needs a restart to re-scan. If librespot is not
running, snapserver failed to launch it — check the server log.

**The `Spotify` stream stays `idle`.** Nothing has connected to librespot
yet. Selecting "Snapcast" in Spotify's picker is what starts it; the stream
flips to `playing` once audio flows.

**The ROG stops connecting after a reboot, but its process is running.**
Almost certainly the Mac's IP changed — it is DHCP, and has moved before
(192.168.1.8 → 192.168.1.5). A hardcoded `-h <ip>` in the scheduled task then
points at nothing.

```sh
ipconfig getifaddr en0                                  # Mac's address now
ssh krupal-win "powershell -NoProfile -Command \
  \"Test-NetConnection -ComputerName z-mac.local -Port 1704 -InformationLevel Quiet\""
```

The task uses `-h z-mac.local` so mDNS tracks the address automatically. If it
ever reverts to an IP, put the hostname back:

```
schtasks /Create /TN "Snapclient" ^
  /TR "C:\snapcast\snapclient.exe -h z-mac.local --hostID rog" ^
  /SC ONLOGON /RL HIGHEST /F
```

The task created that way carries two defaults that eventually kill the
client, so it is now defined from XML instead (`snapclient-task.xml` in this
repo):

- **`ExecutionTimeLimit`** defaults to **72 hours**, after which Windows stops
  the task even though nothing is wrong. Set to `PT0S` (no limit).
- **No restart on failure.** Added `RestartOnFailure` at 1-minute intervals,
  so a dropped connection or crash recovers on its own.

Install or reinstall it with:

```
schtasks /Create /TN Snapclient /XML C:\Windows\Temp\snapclient-task.xml /F
```

> The XML must be **UTF-16 with a BOM** or `schtasks` rejects it as
> *"malformed / one root element"*. `iconv -t UTF-16LE` is not enough — it
> omits the BOM. Use Python's `.encode('utf-16')`, which includes it.

**A client shows `connected=False`.** On Windows this almost always means the
process died with its SSH session. Use the scheduled task rather than launching
the exe directly.

**Frequent `onResync` messages in the server log.** These were constant with
the old ffmpeg capture, whose clock did not align with Snapcast's expected
rate. With the sox source they should be rare. They do not affect sync
*between* clients, which are all aligned to server timestamps — but frequent
resyncs now are worth investigating as a source-rate problem (see the crackle
entry above).

**`diff to server [ms]` reporting an enormous number** (e.g. `-1.78e+12`) in a
client's first log lines. This is snapclient's internal steady-clock epoch,
not a wall-clock comparison, and it is genuinely cosmetic — it appears on
every startup even when everything is healthy.

Do not read it as "settles after startup", though: it never changes. If sync
is genuinely wrong, compare the clocks directly rather than chasing this
number:

```sh
date -u '+%Y-%m-%d %H:%M:%S UTC'
ssh krupal-win "powershell -NoProfile -Command \"(Get-Date).ToUniversalTime()\""
ssh krupal-win "w32tm /query /status"   # confirm a real time source
```

## Not done yet

- Android client
- launchd plists so the Mac server *and* client start on boot (the ROG
  already autostarts; the Mac does not)
- Latency tuning once all three clients are connected. `buffer` is at 400 and
  could go lower for the wired/local case; Android over WiFi will likely
  force it back up.
- Per-app capture for anything other than Spotify — needs a paid tool, see
  [Capturing one app only](#capturing-one-app-only).
- **A cross-platform GUI to manage the whole system.** Today every operation
  is split across a terminal on the Mac, `ssh` into the ROG, `schtasks`, and
  Snapweb — with different tools for each machine. One control surface should
  cover both.

  Snapweb (port 1780) already does the *mixing*: per-client volume, mute,
  latency trim, and stream selection. Do not rebuild that. The gap is
  everything Snapweb has no concept of — services, devices, and host state:

  | Area | Mac | Windows (ROG) |
  |---|---|---|
  | Service | start/stop snapserver + snapclient (`start.sh`) | start/stop the `Snapclient` scheduled task |
  | Service health | are sox and librespot alive? | is the task `Running`, and what was `Last Result`? |
  | Audio device | switch output Speakers ↔ BlackHole (`SwitchAudioSource`) | pick snapclient's output (`--list`, `-s <index>`) |
  | Autostart | launchd plists (not yet written) | task XML: time limit, restart-on-failure |
  | Reachability | — | is the server resolvable as `z-mac.local`, and is 1704 open? |

  Also worth surfacing: the "select Snapcast in Spotify" step, which is the
  one manual action after every server restart, and the buffer/latency values
  that currently require editing `snapserver.conf` by hand.

  **Build notes.** The server already exposes everything about clients and
  streams over JSON-RPC on **1705** — `Server.GetStatus`, `Group.SetStream`,
  `Client.SetVolume`, `Client.SetLatency` — so client-side state needs no new
  agent. What is *not* covered is host-level state: process control, audio
  device selection, and autostart config on each machine. That is the part
  needing either an agent per host or (simpler) SSH, which already works to
  the ROG and is what `start.sh` uses.

  Shape: a small cross-platform app (Tauri/Electron, or SwiftUI + a Windows
  agent) reading 1705 for the live picture and shelling out for host actions.
  A Mac menu-bar item would cover the common path — start, check, switch
  output — with a fuller window for device and autostart management.
