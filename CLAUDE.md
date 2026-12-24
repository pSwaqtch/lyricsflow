# Lyricsflow

## Signing

- Sign and install only with **Krupal Virani's own team** (`8BV78P6RQ7`), on every
  Apple platform. Never use any other team or certificate on this Mac, even if
  Xcode or Flutter offers or picks it.
- Two certificates here have similar names, so check the team ID, not the name:
  `codesign -dv <app>` must show `TeamIdentifier=8BV78P6RQ7`.
- If that team cannot sign something, stop and say so. Do not fall back.
