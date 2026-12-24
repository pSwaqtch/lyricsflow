/// Provider-neutral track metadata and an injectable playback clock.
library;

typedef ElapsedMilliseconds = int Function();

class NowPlaying {
  NowPlaying({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    required this.progressMs,
    required this.isPlaying,
    this.artUrl,
    this.coverUrl,
    this.volumePercent,
    this.deviceId,
    ElapsedMilliseconds? elapsedMilliseconds,
  }) : _elapsed = elapsedMilliseconds ?? _startClock();

  final String id, title, artist, album;
  final int durationMs, progressMs;
  final bool isPlaying;
  final String? artUrl, coverUrl;
  final int? volumePercent;

  /// The Spotify Connect device playing this track; null for other sources.
  final String? deviceId;
  final ElapsedMilliseconds _elapsed;

  /// The same reading with a volume the player itself doesn't report.
  NowPlaying withVolume(int? percent) => NowPlaying(
      id: id,
      title: title,
      artist: artist,
      album: album,
      durationMs: durationMs,
      progressMs: progressMs,
      isPlaying: isPlaying,
      artUrl: artUrl,
      coverUrl: coverUrl,
      volumePercent: percent,
      deviceId: deviceId,
      elapsedMilliseconds: _elapsed);

  /// When polls keep failing, stop extrapolating instead of running ahead of
  /// the last known playback state indefinitely.
  static const maxExtrapolationMs = 8000;

  /// Source-track time, the position seek commands use.
  int get positionMs =>
      (progressMs + (isPlaying ? _elapsed().clamp(0, maxExtrapolationMs) : 0))
          .clamp(0, durationMs);

  /// What the listener hears through an output [outputDelayMs] behind the
  /// source. After a pause the output keeps draining its buffer, so the
  /// audible position catches up to the paused source position.
  int audibleMs(int outputDelayMs) {
    if (outputDelayMs <= 0) return positionMs;
    final lag = isPlaying
        ? outputDelayMs
        : (outputDelayMs - _elapsed()).clamp(0, outputDelayMs);
    return (positionMs - lag).clamp(0, durationMs);
  }
}

ElapsedMilliseconds _startClock() {
  final clock = Stopwatch()..start();
  return () => clock.elapsedMilliseconds;
}

class TrackSummary {
  const TrackSummary(
      {required this.uri,
      required this.title,
      required this.artist,
      required this.durationMs,
      this.imageUrl,
      this.contextUri,
      this.queueId});

  TrackSummary.fromJson(Map<String, dynamic> t, {this.contextUri})
      : queueId = null,
        uri = t['uri'] as String? ?? '',
        title = t['name'] as String? ?? '',
        artist = ((t['artists'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map((a) => a['name'] as String? ?? '')
            .join(', '),
        imageUrl = _smallestImage(t),
        durationMs = t['duration_ms'] as int? ?? 0;

  final String uri, title, artist;
  final String? imageUrl, contextUri;
  final int durationMs;

  /// Identifies this entry in an editable queue; null elsewhere.
  final String? queueId;

  static String? _smallestImage(Map<String, dynamic> t) {
    final images = ((t['album'] as Map?)?['images'] as List?) ?? const [];
    return images.isEmpty ? null : (images.last as Map)['url'] as String?;
  }
}

class MusicCollection {
  const MusicCollection(
      {required this.id,
      required this.title,
      required this.section,
      this.subtitle,
      this.imageUrl});
  final String id, title, section;
  final String? subtitle, imageUrl;
}

class MusicAccount {
  const MusicAccount(
      {required this.name,
      this.email,
      this.imageUrl,
      this.country,
      this.followers,
      this.profileUrl,
      this.planLabel,
      this.canControlPlayback = true});

  final String name;
  final String? email, imageUrl, country, profileUrl, planLabel;
  final int? followers;
  final bool canControlPlayback;
}
