#!/usr/bin/env bash
# Runs the app with SPOTIFY_CLIENT_ID from ../.env.local (macOS / Linux).
# Only the client ID is passed in; the app uses PKCE and never needs the secret.
#   ./run.sh            debug on macOS
#   ./run.sh --release  release build
#   ./run.sh -d <id>    another device
set -euo pipefail
cd "$(dirname "$0")"

env_file="../.env.local"
id="${SPOTIFY_CLIENT_ID:-}"
if [[ -z "$id" && -f "$env_file" ]]; then
  id="$(sed -n 's/^[[:space:]]*SPOTIFY_CLIENT_ID[[:space:]]*=[[:space:]]*//p' "$env_file" | tr -d '\r[:space:]')"
fi
device="macos"
release=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    -d)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo '-d requires a device ID' >&2
        exit 1
      fi
      device="$2"; shift 2 ;;
    --release)
      release=true; shift ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

# Keep this array nonempty for macOS's Bash 3.2 with nounset enabled.
flutter_args=(run -d "$device")
if [[ -n "$id" ]]; then
  flutter_args+=("--dart-define=SPOTIFY_CLIENT_ID=$id")
fi
if "$release"; then
  # `flutter run` preserves icon fonts; --no-tree-shake-icons is build-only.
  flutter_args+=(--release)
fi
flutter "${flutter_args[@]}"
