# Snapcast server + librespot for the always-on host (arm64 Oracle VM).
# Versions match the clients: snapserver 0.35.0, librespot 0.8.0.
FROM rust:1-bookworm AS librespot
RUN cargo install librespot --version 0.8.0 --locked --no-default-features \
      --features rustls-tls-native-roots

FROM debian:bookworm-slim
ARG SNAPCAST_DEB=snapserver_0.35.0-1_arm64_bookworm.deb
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl \
 && curl -fsSL -o /tmp/snap.deb \
      https://github.com/badaix/snapcast/releases/download/v0.35.0/$SNAPCAST_DEB \
 && apt-get install -y --no-install-recommends /tmp/snap.deb \
 && rm -rf /tmp/snap.deb /var/lib/apt/lists/*
COPY --from=librespot /usr/local/cargo/bin/librespot /usr/local/bin/librespot
COPY snapserver.conf /etc/snapserver.conf
ENTRYPOINT ["snapserver", "-c", "/etc/snapserver.conf"]
