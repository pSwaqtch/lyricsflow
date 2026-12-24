# Plan: one player, any source, any speaker

Status: code for phases 1–5 written 2026-12-24, **not yet tried on real devices**. Personal use first; public release is out of scope.

## Goal

Play music on one device, control it from any paired device on the same network,
see live lyrics everywhere, and add more speakers when wanted.

- **Direct (default):** the host plays the music itself. Best quality, no
  streaming delay. Other devices only send commands.
- **Together:** two or more devices play in sync through Snapcast, at 44.1 kHz
  stereo with a short delay.

## Decisions

| Decision | Why |
|---|---|
| The Mac app is the first host | The Apple Music player lives inside the app, so the app must serve it. `lyricsflowd` keeps managing Snapcast only. |
| The iPhone uses the existing Flutter app | It already has the lyrics and controls. A joined host becomes one more `MusicClient`, so those screens are reused. |
| The web page comes after the iPhone app | It is a separate, smaller client for guests and other computers. The Flutter app uses `dart:io` and cannot run in a browser as is. |
| Local first, VM kept | The VM stays available as an optional Together server. Nothing is removed. |
| Suggestions come from a neutral source | Spotify's recommendations API is reported closed to newer apps, and its policy restricts mixing its content with other services. |

## Phase 0: Apple account and signing

- [x] iOS project points at Krupal Virani's team.
- [ ] Confirm Xcode shows the paid membership. On 2026-12-24 its saved data still
      listed this team as a free Personal Team. Refresh the account in Xcode; if the
      paid team has a different ID, update the project and `CLAUDE.md`.
- [ ] Register `com.krupalvirani.lyricsflow` under this team and enable the
      **MusicKit** App Service. If another team already holds the ID, release it
      there or choose a new one.
- [ ] Sign the macOS app with the same team (it is ad-hoc signed today).

**Done when:** `codesign -dv` shows the right team on the Mac and iPhone builds, and
an Apple Music search plays a full song in Lyricsflow on the Mac.

## Phase 1: Control the Mac from the iPhone

- [x] Host server in the Mac app: now playing, play, pause, next, previous, seek,
      and volume. Remotes ask for updates about once a second; no stream was needed.
- [x] Serve whichever Apple Music source is selected: Lyricsflow's player or the
      Music app.
- [x] Pairing: the Mac shows a short code that expires and allows few attempts; the
      phone swaps it for a saved token. Paired devices can be removed.
- [x] `RemoteClient` in the app, implementing `MusicClient`, with a "Another device"
      choice next to the existing sources. Enter the address by hand at first.
- [x] Clear states for host asleep, unreachable, and unpaired.

**Done when:** the iPhone controls Apple Music on the Mac, lyrics on both screens
agree within 200 ms, an unpaired device is refused, and the phone reconnects by
itself after the Mac wakes.

## Phase 2: Choose music from the phone

- [x] Search from the phone, using the Mac's Apple Music account.
- [x] A real queue in Lyricsflow's player: play next, add to end, remove, reorder.
- [x] Browse library playlists and Apple's own recommendations.

**Done when:** a whole evening of music can be run from the phone.

## Phase 3: Suggestions

- [ ] Trial first: 20 favourite songs through Last.fm and ListenBrainz, compared
      side by side with Apple's recommendations. Krupal picks the winner, or none.
- [x] Match suggestions to Apple Music by title, artist, version and length. Skip
      uncertain matches. (Neither service supplies recording codes.)
- [x] "Keep playing": top up the queue when it runs low, avoid recent repeats, and
      learn from skips.

**Done when:** the trial has a winner and the queue continues for two hours without
wrong versions or repeats.

## Phase 4: Easy joining and the web page

- [x] Find hosts automatically on the network (Bonjour), keeping manual entry.
- [x] Small web page served by the Mac: pair, controls, lyrics.

**Done when:** a new device goes from opening the app or page to controlling music
in under a minute.

## Phase 5: Together mode

- [x] **Add speaker** on the host: start a local Snapcast server, route the Mac's
      sound into it, and make the Mac one of the synced speakers.
- [x] Return to Direct when the last extra speaker leaves. The Mac's output is never
      switched, so there is nothing to restore.
- [x] Shift lyrics by the measured speaker delay on each device.
- [x] Android and Windows as speakers through the existing Snapcast clients; a
      built-in receiver is decided later.

**Done when:** Mac, Windows and Android play together for an hour without audible
drift, and switching either way always leaves sound working.

## Phase 6: Clean up

- [ ] Retire the tray apps, old scripts and in-app host management that Phase 5
      replaces, then update the README, TODO and changelog.

## Not planned

App Store release, hosting on iPhone or Windows, Dolby Atmos or hi-res in Together
mode, and lyrics or control for people outside the home network.

## Risks

| Risk | Response |
|---|---|
| Apple Music signing or MusicKit does not work under the team | Phase 0 proves it first. Following the Music app still works without MusicKit. |
| iOS suspends the app when the phone is locked | Reconnect on return. Lock-screen controls are a later option. |
| Suggestions are not good enough | Run the trial before relying on it; the source can be switched. |
| Capturing the Mac's sound is fragile | It uses macOS's own capture (14.4+), which ends with the app, so direct sound returns by itself. |
| Control traffic is not encrypted | Anyone already on the home network could read it. Pairing keeps others from controlling playback in normal use; do not open port 7490 to the internet. |
| The host sleeps | macOS stays awake while it plays sound; remotes say when they can't reach it. |

## Test checklist

Apple Music in the Lyricsflow player needs Phase 0 first. Items marked * work
without it, by choosing **Apple Music · Music app** on the Mac.

- [ ] *Mac: Devices → This player → turn on sharing. Allow local network access.
- [ ] *Phone browser: open the address shown, pair, then control a song.
- [ ] iPhone app: choose **Another device**, pick the Mac, pair, compare lyrics.
- [ ] *Let the Mac sleep and wake; the phone reconnects by itself.
- [ ] *Remove the phone on the Mac; it is refused.
- [ ] Search from the phone, play next, play last, reorder, remove, start a playlist.
- [ ] Suggestion trial: `dart run tool/suggestions_trial.dart songs.txt` in `app/`,
      with one `Artist - Title` per line.
- [ ] Keep playing: let the queue run low and check what is added.
- [ ] *Together: turn it on, allow audio recording, connect a Snapcast app to the Mac,
      set the lyrics delay, then turn it off. Sound must work after each step.
- [ ] *Together: quit the app, and force-quit it; direct sound must return.
