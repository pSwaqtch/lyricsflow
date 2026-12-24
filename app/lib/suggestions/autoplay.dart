/// "Keep playing": tops up the queue with similar songs when it runs low.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../playback/models.dart';
import '../playback/music_client.dart';
import 'matcher.dart';
import 'suggestion_source.dart';

class AutoplayController extends ChangeNotifier {
  AutoplayController({
    required MusicClient? Function() player,
    required void Function(String) log,
    SuggestionSource Function(String? lastFmKey)? source,
    this.interval = const Duration(seconds: 5),
    DateTime Function()? clock,
  })  : _player = player,
        _log = log,
        _sourceFor = source ??
            ((key) => key == null ? ListenBrainzSource() : LastFmSource(key)),
        _clock = clock ?? DateTime.now;

  /// The local in-app player while it is connected; null otherwise.
  final MusicClient? Function() _player;
  final void Function(String) _log;
  final SuggestionSource Function(String?) _sourceFor;
  final Duration interval;
  final DateTime Function() _clock;

  static const _enabledKey = 'autoplay', _lastFmKey = 'lastfm_api_key';
  static const _heardKey = 'autoplay_heard', _skippedKey = 'autoplay_skipped';

  /// Refill below this many upcoming songs, adding [_batch] at a time.
  static const lowWater = 2, _batch = 5;
  static const _maxLookups = 15;
  static const _heardLimit = 200, _skippedLimit = 500;

  /// Leaving a song this early counts as not wanting it.
  static const _skipFraction = 0.3;
  static const _retryAfter = Duration(minutes: 2);

  bool _enabled = false, _busy = false, _disposed = false;
  String? _apiKey, _problem;
  List<String> _heard = [], _skipped = [];
  NowPlaying? _last;
  int _lastPosition = 0;
  DateTime _pausedUntil = DateTime(0);
  Timer? _timer;

  bool get enabled => _enabled;
  String? get lastFmKey => _apiKey;
  String get sourceName => _apiKey == null ? 'ListenBrainz' : 'Last.fm';

  /// Why the queue could not be extended; null when all is well.
  String? get problem => _problem;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    _enabled = prefs.getBool(_enabledKey) ?? false;
    _apiKey = prefs.getString(_lastFmKey);
    _heard = prefs.getStringList(_heardKey) ?? [];
    _skipped = prefs.getStringList(_skippedKey) ?? [];
    _schedule();
    _changed();
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    _problem = null;
    _pausedUntil = DateTime(0);
    _schedule();
    _changed();
    await (await SharedPreferences.getInstance()).setBool(_enabledKey, value);
  }

  /// An empty key goes back to ListenBrainz.
  Future<void> setLastFmKey(String value) async {
    final key = value.trim();
    _apiKey = key.isEmpty ? null : key;
    _problem = null;
    _pausedUntil = DateTime(0);
    _changed();
    final prefs = await SharedPreferences.getInstance();
    key.isEmpty
        ? await prefs.remove(_lastFmKey)
        : await prefs.setString(_lastFmKey, key);
  }

  void _schedule() {
    _timer?.cancel();
    _timer = _enabled && !_disposed
        ? Timer.periodic(interval, (_) => unawaited(check()))
        : null;
  }

  /// One look at the player; adds songs when few are left.
  Future<void> check() async {
    final player = _player();
    if (_busy ||
        !_enabled ||
        player is! QueueClient ||
        player is! QueueEditClient ||
        player is! SearchClient) {
      return;
    }
    _busy = true;
    try {
      final now = await player!.nowPlaying();
      await _observe(now);
      if (now == null || !now.isPlaying || _clock().isBefore(_pausedUntil)) {
        return;
      }
      final upNext = await (player as QueueClient).queue();
      if (upNext.length >= lowWater) return;
      final added = await _extend(player, now, upNext);
      _problem = added > 0
          ? null
          : '$sourceName has no new songs like “${now.title}”.';
      if (added == 0) _pausedUntil = _clock().add(_retryAfter);
      _changed();
    } catch (e) {
      _log('autoplay: $e');
      _problem = e is SuggestionFailure || e is MusicControlException
          ? '$e'
          : 'Could not add songs to the queue.';
      _pausedUntil = _clock().add(_retryAfter);
      _changed();
    } finally {
      _busy = false;
    }
  }

  Future<void> _observe(NowPlaying? now) async {
    final last = _last;
    if (now?.id != last?.id) {
      if (last != null &&
          now != null &&
          last.durationMs > 0 &&
          _lastPosition < last.durationMs * _skipFraction) {
        _skipped = _remember(
            _skipped, songKey(last.title, last.artist), _skippedLimit);
      }
      if (now != null) {
        _heard = _remember(_heard, songKey(now.title, now.artist), _heardLimit);
        // A new song is a new seed: try again at once.
        _pausedUntil = DateTime(0);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_heardKey, _heard);
      await prefs.setStringList(_skippedKey, _skipped);
    }
    _last = now;
    _lastPosition = now?.positionMs ?? 0;
  }

  static List<String> _remember(List<String> list, String key, int limit) {
    final next = [...list.where((k) => k != key), key];
    return next.length > limit ? next.sublist(next.length - limit) : next;
  }

  Future<int> _extend(
      MusicClient player, NowPlaying now, List<TrackSummary> upNext) async {
    final avoid = {
      ..._heard,
      ..._skipped,
      for (final t in upNext) songKey(t.title, t.artist)
    };
    final songs = await _sourceFor(_apiKey).similar(SongRef(
        title: now.title, artist: now.artist, durationMs: now.durationMs));
    var added = 0, lookups = 0;
    for (final song in songs) {
      if (added >= _batch || lookups >= _maxLookups) break;
      if (!avoid.add(songKey(song.title, song.artist))) continue;
      lookups++;
      final results =
          await (player as SearchClient).search('${song.title} ${song.artist}');
      final match = matchSong(song, results);
      if (match == null) continue;
      // The user may have switched source or turned this off meanwhile.
      if (_disposed || !_enabled || !identical(_player(), player)) break;
      await (player as QueueEditClient).enqueue(match.uri);
      added++;
    }
    return added;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
