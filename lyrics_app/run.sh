#!/usr/bin/env bash
# Runs the app with SPOTIFY_CLIENT_ID from ../.env.local (macOS / Linux).
# Only the client ID is passed in; the app uses PKCE and never needs the secret.
#   ./run.sh            debug on macOS
#   ./run.sh --release  release build
#   ./run.sh -d <id>    another device
set -euo pipefail
cd "$(dirname "$0")"

env_file="../.env.local"
id="$(sed -n 's/^[[:space:]]*SPOTIFY_CLIENT_ID[[:space:]]*=[[:space:]]*//p' "$env_file" | tr -d '\r[:space:]')"
if [[ -z "$id" ]]; then
  echo "SPOTIFY_CLIENT_ID not found in $env_file" >&2
  exit 1
fi

device="macos"
release=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -d) device="$2"; shift 2 ;;
    --release)
      # Icon tree-shaking strips every Material icon from this app's release
      # build (the panel buttons render blank), so ship the full icon font.
      release=(--release --no-tree-shake-icons); shift ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

flutter run -d "$device" "--dart-define=SPOTIFY_CLIENT_ID=$id" "${release[@]}"
