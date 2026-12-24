/// Polls the active music source and owns the track, lyrics, and audible
/// timeline the lyrics screen renders.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lyrics.dart';
import '../settings.dart';
import 'models.dart';
import 'music_client.dart';
import 'source_controller.dart';

typedef LyricsFetcher = Future<List<LyricsOption>> Function({
  required String title,
  required String artist,
  required String album,
  required int durationMs,
  bool preferNativeScript,
});

class PlaybackController extends ChangeNotifier {
  PlaybackController({
    required this.sources,
    required Settings Function() settings,
    required void Function(String message) log,
    int Function(String? deviceId)? outputDelayMs,
    LyricsFetcher? fetchLyrics,
    Future<SharedPreferences> Function()? preferences,
    this.pollInterval = const Duration(milliseconds: 1500),
    this.tickInterval = const Duration(milliseconds: 50),
  })  : _settings = settings,
        _log = log,
        _outputDelayMs = outputDelayMs ?? ((_) => 0),
        _fetchLyrics = fetchLyrics ?? fetchLyricsOptions,
        _preferences = preferences ?? SharedPreferences.getInstance {
    sources.addListener(_onSourceState);
  }

  final SourceController sources;
  final Settings Function() _settings;
  final void Function(String) _log;
  final int Function(String?) _outputDelayMs;
  final LyricsFetcher _fetchLyrics;
  final Future<SharedPreferences> Function() _preferences;
  final Duration pollInterval, tickInterval;

  NowPlaying? _now;
  String? _trackId;
  List<LyricsOption> _options = const [];
  int _selected = 0;
  bool _loadingLyrics = false;
  List<LyricLine> _lines = const [];
  int _index = -1;
  String? _controlError;
  List<TrackSummary> _upNext = const [], _recent = const [];
  bool? _liked;
  MusicAccount? _profile;

  int _observedEpoch = -1;
  int? _pollingEpoch;
  bool _visible = true, _disposed = false;
  Timer? _pollTimer, _tickTimer, _errorTimer, _commitTimer;

  /// A new track the source already plays while the listener still hears
  /// the previous one through a delayed output.
  NowPlaying? _pending;

  /// Last audible position shown for [_trackId], so a resume through a
  /// delayed output holds instead of stepping back by the delay.
  int _shownMs = 0;

  NowPlaying? get now => _now;
  List<LyricsOption> get options => _options;
  int get selected => _selected;
  bool get loadingLyrics => _loadingLyrics;
  List<LyricLine> get lines => _lines;
  int get index => _index;
  String? get controlError => _controlError;
  List<TrackSummary> get upNext => _upNext;
  List<TrackSummary> get recent => _recent;
  bool? get liked => _liked;
  MusicAccount? get profile => _profile;

  MusicClient get _player => sources.player;
  bool get _running => sources.phase == ConnectionPhase.running;

  /// Playback commands need Premium; on a known Free account say so instead
  /// of sending a request Spotify will refuse.
  bool get canControl => _profile?.canControlPlayback ?? true;

  int get _delayMs => _now == null ? 0 : _outputDelayMs(_now!.deviceId);

  /// What the listener hears: the source position minus the calibrated
  /// delay of the room they listen in (0 unless that room plays this track).
  /// Seeks stay in source-track time.
  int audibleMs() {
    final now = _now;
    if (now == null) return 0;
    final delay = _delayMs;
    var ms = now.audibleMs(delay);
    // Resuming through a buffered output: the source restarts at the paused
    // position, but the speakers stay silent for the delay. Hold rather than
    // step back; a larger jump back is a real seek and is followed.
    if (delay > 0 && now.isPlaying && ms < _shownMs && _shownMs - ms <= delay) {
      ms = _shownMs;
    }
    return _shownMs = ms;
  }

  /// Highlight slightly early (Settings offset) so lines feel in time with
  /// the vocals.
  int positionMs() => audibleMs() + _settings().offsetMs;

  // --- lifecycle ---

  /// Nothing is visible: stop polling the music provider and ticking the
  /// lyrics, so a backgrounded phone app uses no network or battery.
  void setVisible(bool visible) {
    _visible = visible;
    if (!visible) {
      _stopTimers();
    } else if (_running && _pollTimer == null) {
      _startTimers();
    }
  }

  /// Settings that change what is shown: re-time or re-rank the lyrics.
  void settingsChanged(Settings old, Settings s) {
    if (s.wordTiming != old.wordTiming && _options.isNotEmpty) {
      _showVersion(_selected);
    }
    if (s.preferNativeScript != old.preferNativeScript && _now != null) {
      _loadLyrics(_now!);
    }
  }

  void _onSourceState() {
    if (_disposed) return;
    if (_observedEpoch != sources.epoch) {
      _observedEpoch = sources.epoch;
      _stopTimers();
      _errorTimer?.cancel();
      _cancelPending();
      _now = null;
      _trackId = null;
      _options = const [];
      _lines = const [];
      _selected = 0;
      _index = -1;
      _shownMs = 0;
      _profile = null;
      _liked = null;
      _upNext = _recent = const [];
      _controlError = null;
      _loadingLyrics = false;
    }
    if (_running && _pollTimer == null && _visible) {
      _loadProfile();
      _startTimers();
    }
    if (sources.error != null && _running) _controlError = sources.error;
    _changed();
  }

  void _startTimers() {
    poll();
    _stopTimers();
    _pollTimer = Timer.periodic(pollInterval, (_) => poll());
    _tickTimer = Timer.periodic(tickInterval, (_) => _tick());
  }

  void _stopTimers() {
    _pollTimer?.cancel();
    _tickTimer?.cancel();
    _pollTimer = _tickTimer = null;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// True while [epoch] is still the live, connected source session.
  bool _current(int epoch) => !_disposed && epoch == sources.epoch;

  Future<void> _loadProfile() async {
    final epoch = sources.epoch, player = _player;
    try {
      final p = await player.profile();
      if (_current(epoch) && _running) {
        _profile = p;
        _changed();
      }
    } catch (e) {
      _log('profile failed: $e');
    }
  }

  // --- polling ---

  Future<void> poll() async {
    if (_pollingEpoch == sources.epoch || !_running) return;
    final player = _player, epoch = sources.epoch;
    _pollingEpoch = epoch;
    try {
      final now = await player.nowPlaying();
      // Logged out while the request was in flight: drop the result.
      if (!_current(epoch) || !_running) return;
      _accept(now);
    } on MusicAuthException catch (e) {
      if (!_current(epoch)) return;
      _log('auth error: $e');
      await sources.logout(expired: true, reason: e.message);
    } catch (e) {
      // Network hiccup: keep the last known state and try again next poll.
      _log('poll failed: $e');
    } finally {
      if (_pollingEpoch == epoch) _pollingEpoch = null;
    }
  }

  void _accept(NowPlaying? now) {
    if (now?.id == _trackId) {
      _cancelPending();
      _now = now;
      _changed(); // refresh play state / panel info
      return;
    }
    // The listener still hears the end of the previous track through a
    // delayed output: keep showing it until the new one reaches the speakers.
    final previous = _now,
        delay = now == null ? 0 : _outputDelayMs(now.deviceId);
    if (now != null && previous != null && previous.isPlaying && delay > 0) {
      final waiting = _pending?.id == now.id;
      _pending = now;
      if (!waiting) {
        _commitTimer?.cancel();
        _commitTimer = Timer(Duration(milliseconds: delay), _commitPending);
      }
      return;
    }
    _cancelPending();
    _showTrack(now);
  }

  void _commitPending() {
    final next = _pending;
    _pending = null;
    if (next != null && !_disposed) _showTrack(next);
  }

  void _cancelPending() {
    _commitTimer?.cancel();
    _commitTimer = null;
    _pending = null;
  }

  void _showTrack(NowPlaying? now) {
    _now = now;
    _trackId = now?.id;
    _options = const [];
    _selected = 0;
    _lines = const [];
    _index = -1;
    _shownMs = 0;
    _changed();
    if (now != null) _loadLyrics(now);
    loadQueue();
    _loadLiked(now?.id);
  }

  void _tick() {
    if (_now == null || _lines.isEmpty) return;
    final pos = positionMs();
    var idx = -1;
    for (var i = 0; i < _lines.length && _lines[i].ms <= pos; i++) {
      idx = i;
    }
    if (idx != _index) {
      _index = idx;
      _changed();
    }
  }

  // --- lyrics versions ---

  static String _choiceKey(String trackId) => 'lyrics_choice_$trackId';

  Future<void> _loadLyrics(NowPlaying track) async {
    final epoch = sources.epoch;
    _loadingLyrics = true;
    _changed();
    final options = await _fetchLyrics(
      title: track.title,
      artist: track.artist,
      album: track.album,
      durationMs: track.durationMs,
      preferNativeScript: _settings().preferNativeScript,
    );
    if (!_current(epoch) || _trackId != track.id) return;

    // Reuse the version picked last time for this track, if still available.
    final prefs = await _preferences();
    final saved = prefs.getInt(_choiceKey(track.id));
    final i = options.indexWhere((o) => o.id == saved);
    if (!_current(epoch) || _trackId != track.id) return;

    _loadingLyrics = false;
    _options = options;
    _showVersion(i < 0 ? 0 : i);
  }

  void _showVersion(int i) {
    if (i >= _options.length) return;
    _selected = i;
    _lines = _options[i].linesFor(_settings().wordTiming);
    _index = -1;
    _changed();
    _tick();
  }

  Future<void> selectVersion(int i) async {
    if (i < 0 || i >= _options.length) return;
    _showVersion(i);
    final id = _trackId, choice = _options[i].id;
    if (id == null) return;
    final prefs = await _preferences();
    await prefs.setInt(_choiceKey(id), choice);
  }

  // --- playback controls ---

  void _showError(String message) {
    _errorTimer?.cancel();
    _controlError = message;
    _changed();
    _errorTimer = Timer(const Duration(seconds: 6), () {
      _controlError = null;
      _changed();
    });
  }

  Future<void> _control(Future<void> Function() action) async {
    if (sources.busy || !_running) return;
    final epoch = sources.epoch;
    try {
      await action();
      if (!_current(epoch)) return;
      if (_controlError != null) {
        _controlError = null;
        _changed();
      }
    } catch (e) {
      _log('control failed: $e');
      if (!_current(epoch)) return;
      _showError(e is MusicControlException
          ? e.message
          : 'Could not reach ${sources.source.serviceName}.');
    }
    // Spotify takes a moment to apply commands; refresh soon after.
    Timer(const Duration(milliseconds: 350), () {
      if (_current(epoch)) poll();
    });
  }

  Future<void> _playback(Future<void> Function() action) => canControl
      ? _control(action)
      : _control(
          () async => throw MusicControlException(switch (sources.source) {
                MusicSource.spotify =>
                  'Playback control needs Spotify Premium.',
                MusicSource.remote =>
                  'The other device’s music account does not allow control.',
                _ =>
                  'An Apple Music subscription is required for catalog playback.',
              }));

  void playPause() => _playback(
      () => (_now?.isPlaying ?? false) ? _player.pause() : _player.play());
  void next() => _playback(_player.next);
  void previous() => _playback(_player.previous);
  void seek(int ms) => _playback(() => _player.seek(ms));
  void setVolume(int percent) {
    final player = _player;
    if (player is VolumeClient) {
      _playback(() => (player as VolumeClient).setVolume(percent));
    }
  }

  Future<void> _loadLiked(String? trackId) async {
    _liked = null;
    _changed();
    final player = _player, epoch = sources.epoch;
    if (trackId == null || player is! FavoritesClient) return;
    try {
      final liked = await (player as FavoritesClient).isLiked(trackId);
      if (_current(epoch) && _trackId == trackId) {
        _liked = liked;
        _changed();
      }
    } catch (e) {
      _log('liked check failed: $e');
    }
  }

  /// Flips Liked Songs for the current song: updates the heart at once and
  /// puts it back if Spotify refuses.
  Future<void> toggleLike() async {
    final id = _trackId, was = _liked;
    final player = _player, epoch = sources.epoch;
    if (id == null || was == null || player is! FavoritesClient) return;
    _liked = !was;
    _changed();
    try {
      await (player as FavoritesClient).setLiked(id, !was);
    } catch (e) {
      _log('like failed: $e');
      if (_current(epoch) && _trackId == id) {
        _liked = was;
        _controlError = e is MusicControlException
            ? e.message
            : 'Could not update Liked Songs.';
        _changed();
      }
    }
  }

  /// Refreshes "Up next" and "Recently played" (on track change and whenever
  /// the right panel opens).
  Future<void> loadQueue() async {
    final player = _player, epoch = sources.epoch;
    if (player is! QueueClient) return;
    final queue = player as QueueClient;
    try {
      final results =
          await Future.wait([queue.queue(), queue.recentlyPlayed()]);
      if (!_current(epoch)) return;
      _upNext = results[0];
      _recent = results[1];
      _changed();
    } catch (e) {
      _log('queue failed: $e');
    }
  }

  /// Queue songs can't be jumped to directly; skip forward to reach one,
  /// which keeps the rest of the queue intact.
  void playUpNext(int i) {
    final player = _player;
    if (player is QueueClient) {
      _playFromList(() => (player as QueueClient).skip(i + 1));
    }
  }

  bool get canEditQueue => _player is QueueEditClient;

  void removeUpNext(int i) {
    final id = _upNext[i].queueId;
    if (id != null) _editQueue((queue) => queue.dequeue(id));
  }

  /// Moves an upcoming song one place earlier or later.
  void moveUpNext(int i, {required bool earlier}) {
    final id = _upNext[i].queueId, target = earlier ? i - 1 : i + 2;
    if (id == null || target < 0 || (!earlier && i + 1 >= _upNext.length)) {
      return;
    }
    final before = target < _upNext.length ? _upNext[target].queueId : null;
    _editQueue((queue) => queue.move(id, before: before));
  }

  void _editQueue(Future<void> Function(QueueEditClient) edit) {
    final player = _player;
    if (player is QueueEditClient) {
      _playFromList(() => edit(player as QueueEditClient));
    }
  }

  void playRecent(int i) {
    final t = _recent[i];
    final player = _player;
    if (player is QueueClient) {
      _playFromList(() =>
          (player as QueueClient).playTrack(t.uri, contextUri: t.contextUri));
    }
  }

  Future<void> _playFromList(Future<void> Function() action) async {
    final epoch = sources.epoch;
    await _playback(action);
    // Spotify updates the queue / history shortly after the change.
    Timer(const Duration(milliseconds: 900), () {
      if (_current(epoch)) loadQueue();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _stopTimers();
    _errorTimer?.cancel();
    _cancelPending();
    sources.removeListener(_onSourceState);
    super.dispose();
  }
}
