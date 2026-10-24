# lyricsflowd

Small Go service that keeps a computer's Lyricsflow audio services running and
exposes a token-protected API for the app. No third-party dependencies.

| Role | Runs | Where |
|---|---|---|
| `hub` | the Snapcast server (`docker compose up`) | always-on host (the Oracle VM) |
| `node` | `snapclient`, plus the Apple Music AirPlay feed | each computer |

The API listens on the Tailscale address only and needs `Authorization: Bearer <token>`.

| Request | Does |
|---|---|
| `GET /v1/status` | role, host, OS, service states |
| `POST /v1/services/{name}/{start,stop,restart}` | control a configured service |
| `GET /v1/outputs`, `POST /v1/output {"name"}` | list / switch audio output (macOS) |

Only configured services and listed outputs can be touched; there is no way to
run an arbitrary command through the API.

## Set up

```sh
go build -o lyricsflowd .            # GOOS=linux GOARCH=arm64 for the VM

# Mac (node)
lyricsflowd init -role node -listen <tailscale-ip>:7480 -hub <server-ip> \
  -host-id mac-local -latency 35 -snapclient /opt/homebrew/bin/snapclient \
  -shairport /opt/homebrew/bin/shairport-sync
lyricsflowd install                  # launchd agent com.lyricsflow.agent

# VM (hub), as root
lyricsflowd init -role hub -listen <tailscale-ip>:7480 \
  -compose /home/opc/snapserver/docker-compose.yml -config /etc/lyricsflowd/agent.json
lyricsflowd install -config /etc/lyricsflowd/agent.json   # systemd unit
```

`init` prints the token once; it is stored in the config (mode 0600).
Windows service support is not written yet.
