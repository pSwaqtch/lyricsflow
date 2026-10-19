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
    ElapsedMilliseconds? elapsedMilliseconds,
  }) : _elapsed = elapsedMilliseconds ?? _startClock();

  final String id, title, artist, album;
  final int durationMs, progressMs;
  final bool isPlaying;
  final String? artUrl, coverUrl;
  final int? volumePercent;
  final ElapsedMilliseconds _elapsed;

  int get positionMs =>
      (progressMs + (isPlaying ? _elapsed() : 0)).clamp(0, durationMs);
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
      this.contextUri});

  TrackSummary.fromJson(Map<String, dynamic> t, {this.contextUri})
      : uri = t['uri'] as String? ?? '',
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

  static String? _smallestImage(Map<String, dynamic> t) {
    final images = ((t['album'] as Map?)?['images'] as List?) ?? const [];
    return images.isEmpty ? null : (images.last as Map)['url'] as String?;
  }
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
