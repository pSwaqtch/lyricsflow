#!/usr/bin/env python3
"""
Measure the acoustic offset between two Snapcast clients.

Records both speakers together through the Mac's mic and finds the echo delay
between them by autocorrelation. Use it to set per-client latency trim
objectively instead of by ear.

    ./measure-offset.py            # measure current offset
    ./measure-offset.py --seconds 20

Method: both clients play the same stream, so the mic hears the same music
twice, offset by the sync error. Autocorrelating the envelope reveals that
offset as a peak at a non-zero lag -- the same principle as echo detection.
Sequential recordings cannot work here: each would capture a different part
of the song, leaving nothing to correlate.

The sign is resolved by a follow-up A/B: mute one client and see which
direction the peak moves.
"""
import argparse
import array
import json
import math
import socket
import subprocess
import sys
import time

SOX = "/opt/homebrew/bin/sox"
RATE = 16000  # mic rate; plenty for correlation, keeps the FFT small


def rpc(payload):
    s = socket.create_connection(("127.0.0.1", 1705), 3)
    s.sendall((json.dumps(payload) + "\r\n").encode())
    buf = b""
    while b"\n" not in buf:
        buf += s.recv(65536)
    s.close()
    return json.loads(buf.decode().split("\n")[0])


def status():
    return rpc({"id": 1, "jsonrpc": "2.0", "method": "Server.GetStatus"})["result"]["server"]


def clients():
    out = []
    for g in status()["groups"]:
        for c in g["clients"]:
            if c["connected"]:
                out.append((c["id"], c["config"]["volume"]["percent"], c["config"]["latency"]))
    return out


def set_muted(cid, muted, percent):
    rpc({"id": 2, "jsonrpc": "2.0", "method": "Client.SetVolume",
         "params": {"id": cid, "volume": {"muted": muted, "percent": percent}}})


def restart_track():
    """Seek to the start of the current track and play. Both clients then get
    the same audio from a known point, which correlates far better than an
    arbitrary mid-song moment."""
    try:
        subprocess.run(["osascript", "-e", 'tell application "Spotify" to set player position to 0'],
                       check=True, capture_output=True, timeout=10)
        subprocess.run(["osascript", "-e", 'tell application "Spotify" to play'],
                       check=True, capture_output=True, timeout=10)
        time.sleep(2.5)  # let both clients fill their buffers
        return True
    except Exception as e:
        print(f"      (could not restart playback: {e})")
        return False


def record(path, seconds):
    subprocess.run(
        [SOX, "-q", "-t", "coreaudio", "MacBook Pro Microphone",
         "-t", "raw", "-r", str(RATE), "-b", "16", "-e", "signed-integer",
         "-c", "1", path, "trim", "0", str(seconds)],
        check=True, stderr=subprocess.DEVNULL,
    )
    a = array.array("h")
    a.frombytes(open(path, "rb").read())
    return list(a)


def envelope(x, win):
    """Rectify + smooth. Correlating envelopes is far more robust than raw
    waveforms when two speakers have different frequency responses."""
    out = []
    acc = 0.0
    for i, v in enumerate(x):
        acc += abs(v)
        if i >= win:
            acc -= abs(x[i - win])
        out.append(acc / win)
    m = sum(out) / len(out)
    return [v - m for v in out]


def xcorr(a, b, max_lag):
    """Lag (samples) maximising normalised cross-correlation between two
    recordings of the same track. Positive => b lags a, i.e. b plays later."""
    na = math.sqrt(sum(v * v for v in a)) or 1.0
    nb = math.sqrt(sum(v * v for v in b)) or 1.0
    best, best_score = 0, -2.0
    for lag in range(-max_lag, max_lag + 1):
        s = 0.0
        if lag >= 0:
            n = min(len(a) - lag, len(b))
            for i in range(0, n, 4):   # stride 4: ~4x faster, no loss at 16kHz
                s += a[i + lag] * b[i]
        else:
            n = min(len(a), len(b) + lag)
            for i in range(0, n, 4):
                s += a[i] * b[i - lag]
        score = s / (na * nb)
        if score > best_score:
            best_score, best = score, lag
    return best, best_score


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--seconds", type=float, default=10.0)
    args = p.parse_args()

    cs = clients()
    if len(cs) < 2:
        sys.exit("Need two connected clients; found: " + (", ".join(c[0] for c in cs) or "none"))
    (a_id, a_vol, a_lat), (b_id, b_vol, b_lat) = cs[0], cs[1]

    print(f"Measuring {a_id} (latency {a_lat}ms) vs {b_id} (latency {b_lat}ms)")
    print("Play music on both, keep the room quiet, and do not move the Mac.\n")

    win = RATE // 500                 # 2ms smoothing
    max_lag = int(0.150 * RATE)       # search +/-150ms

    # Record each speaker alone, each against a restart of the same track, so
    # both recordings begin at the same musical moment. Cross-correlating them
    # then yields the playback offset directly, with an unambiguous sign.
    def solo(mute_id, keep_id, mute_vol, path, step):
        print(f"[{step}/2] recording {keep_id} alone ({args.seconds:.0f}s)...")
        try:
            set_muted(mute_id, True, mute_vol)
            time.sleep(0.5)
            if not restart_track():
                print("      WARNING: playback not restarted; result unreliable")
            return envelope(record(path, args.seconds), win)
        finally:
            set_muted(mute_id, False, mute_vol)
            time.sleep(0.3)

    ea = solo(b_id, a_id, b_vol, "/tmp/off_a.raw", 1)
    eb = solo(a_id, b_id, a_vol, "/tmp/off_b.raw", 2)

    lag, score = xcorr(ea, eb, max_lag)
    ms = lag * 1000.0 / RATE

    print(f"\ncorrelation {score:+.3f}")
    if score < 0.20:
        print("Weak correlation -- result unreliable. Both recordings must start")
        print("at the same point in the track, so Spotify must respond to the")
        print("restart. Check volumes are similar and retry with --seconds 20.")
        return

    print(f"offset {ms:+.1f} ms")
    if abs(ms) < 5:
        print(f"\n{a_id} and {b_id} are within 5ms. Nothing to do.")
        return

    if ms > 0:
        print(f"\n{b_id} plays {abs(ms):.1f}ms LATER than {a_id}")
        print(f"  suggested: {b_id} latency = {b_lat - round(ms)}  (was {b_lat})")
    else:
        print(f"\n{b_id} plays {abs(ms):.1f}ms EARLIER than {a_id}")
        print(f"  suggested: {b_id} latency = {b_lat + round(-ms)}  (was {b_lat})")


if __name__ == "__main__":
    main()
