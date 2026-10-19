/// Playback contracts; optional interfaces describe provider capabilities.
library;

import 'models.dart';

enum MusicSource {
  spotify('Spotify'),
  appleMusic('Apple Music · Lyricsflow player'),
  musicApp('Apple Music · Music app');

  const MusicSource(this.label);
  final String label;
  String get serviceName => this == spotify ? 'Spotify' : 'Apple Music';
}

abstract interface class MusicClient {
  MusicSource get source;
  bool get isConfigured;
  String? get unavailableReason;
  Future<bool> restore();
  Future<void> login({bool chooseAccount = false});
  Future<void> logout();
  Future<MusicAccount?> profile();
  Future<NowPlaying?> nowPlaying();
  Future<void> play();
  Future<void> pause();
  Future<void> next();
  Future<void> previous();
  Future<void> seek(int positionMs);
}

abstract interface class QueueClient {
  Future<List<TrackSummary>> queue();
  Future<List<TrackSummary>> recentlyPlayed({int limit = 15});
  Future<void> skip(int count);
  Future<void> playTrack(String trackUri, {String? contextUri});
}

abstract interface class SearchClient {
  Future<List<TrackSummary>> search(String query);
  Future<void> playTrack(String trackUri, {String? contextUri});
}

abstract interface class FavoritesClient {
  Future<bool?> isLiked(String trackId);
  Future<void> setLiked(String trackId, bool liked);
}

abstract interface class VolumeClient {
  Future<void> setVolume(int percent);
}

abstract interface class CancelableConnection {
  bool get canCancelLogin;
  Future<void> cancelLogin();
}

class MusicLoginCancelledException implements Exception {
  const MusicLoginCancelledException();
  @override
  String toString() => 'Sign-in canceled.';
}

class MusicAuthException implements Exception {
  const MusicAuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

class MusicControlException implements Exception {
  const MusicControlException(this.message);
  final String message;
  @override
  String toString() => message;
}
