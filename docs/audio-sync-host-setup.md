# Audio services on this computer: setup, migration, rollback

Lyricsflow's **Devices → This computer** tab manages the audio services on the
machine it runs on. Background and trade-offs: [host-management ADR](adr-host-management.md).

## What it shows and does

| | macOS (audio server) | Windows (speaker) |
|---|---|---|
| Status | Server and speaker agents: not installed / off at login / loaded but stopped / running (pid), and whether this speaker is connected to the server | `Snapclient` task and the managed `snapclient.exe` |
| Start / Restart / Stop | `launchctl bootstrap`/`kickstart`/`bootout` | Task start; supervisor stop flag + managed process stop |
| Start at login | `launchctl enable`/`disable` | Enable/disable the task |
| What this computer sends | Spotify / AirPlay (speaker runs, output = chosen speakers) or all system audio (output = BlackHole, speaker stopped) | Not managed |
| Logs | Opens the agent's log in Console | Opens `client.log` |

Stopping audio leaves it stopped until Start or the next login. Closing or
quitting Lyricsflow never stops audio.

## Prerequisites

- **macOS:** `brew install snapcast sox librespot shairport-sync switchaudio-osx`
  and `brew install --cask blackhole-2ch`. Missing tools are listed in the tab
  with the command to install them. The librespot credential is minted once as
  described in [`audio-sync/snapserver.conf`](../audio-sync/snapserver.conf).
- **Windows:** `snapclient.exe` at `C:\snapcast\` (or wherever the existing
  task's wrapper points). See the [audio-sync README](../audio-sync/README.md#rog-windows-11-setup).

## Migrating from the standalone audio-sync checkout

The tab shows **Move to Lyricsflow** while the installed services still point at
the standalone checkout. It:

1. Backs up the files it will replace into
   `…/Lyricsflow/audio-sync/backups/<timestamp>/` (with `manifest.json`).
2. macOS: copies `snapserver.conf` (paths into the old checkout rewritten) and
   Snapweb into `~/Library/Application Support/Lyricsflow/audio-sync/`, and
   rewrites the two agents in `~/Library/LaunchAgents/` with resolved binary
   paths, logs in `~/Library/Logs/Lyricsflow/`, and the speaker's existing host
   ID and latency.
   Windows: writes `snapclient-supervisor.vbs` to
   `%LOCALAPPDATA%\Lyricsflow\audio-sync\` and re-registers the `Snapclient`
   task (same trigger, no elevation) to run it; logs go to `logs\client.log`.
3. Restarts the services and waits up to 15 s (Windows: 10 s) for them to run.
4. Restores the backup automatically if any step fails.

Running it again regenerates the same files under the same labels; it never
adds a second agent or task.

## Rolling back

- **From the app:** *Restore previous setup* re-applies the latest backup and
  restarts the services.
- **By hand on macOS**, if the app cannot start:
  ```sh
  launchctl bootout gui/$(id -u)/com.audiosync.client
  launchctl bootout gui/$(id -u)/com.audiosync.server
  cd ~/Library/Application\ Support/Lyricsflow/audio-sync/backups/<latest>
  cat manifest.json   # original path -> backup copy (null: did not exist)
  cp 0-com.audiosync.server.plist ~/Library/LaunchAgents/com.audiosync.server.plist
  cp 1-com.audiosync.client.plist ~/Library/LaunchAgents/com.audiosync.client.plist
  launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.audiosync.server.plist
  launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.audiosync.client.plist
  ```
- **By hand on Windows:**
  ```powershell
  $b = "$env:LOCALAPPDATA\Lyricsflow\audio-sync\backups\<latest>"
  Register-ScheduledTask -TaskName Snapclient -Xml (Get-Content -Raw "$b\task.xml") -Force
  Start-ScheduledTask -TaskName Snapclient
  ```

## Hardware checks before retiring the tray apps and checkout

Not yet run. Record results here.

- [ ] Mac: migrate, then Start/Stop/Restart; quit Lyricsflow and confirm audio
      continues; log out and in, confirm both agents return.
- [ ] Mac: switch to all system audio and back; confirm no feedback on other
      rooms and that the chosen speakers are restored.
- [ ] Mac: make migration fail (e.g. rename `snapserver` temporarily) and
      confirm the previous agents are restored and play.
- [ ] Windows: migrate; kill `snapclient.exe` and confirm it returns within
      seconds; Stop keeps it stopped; reboot and confirm it starts at logon.
- [ ] Both: *Restore previous setup* returns to the standalone services.
- [ ] Then remove the Mac menu-bar app and Windows tray, and stop using the
      standalone `/Volumes/Power/projects/audio-sync` checkout.
