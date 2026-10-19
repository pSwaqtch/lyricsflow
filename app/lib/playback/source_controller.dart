/// Serializes provider connections and invalidates work belonging to old sessions.
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'music_client.dart';

enum ConnectionPhase { loading, needsLogin, running }

class SourceController extends ChangeNotifier {
  SourceController({
    required Map<MusicSource, MusicClient> clients,
    required void Function(String) log,
    Future<SharedPreferences> Function()? preferences,
  })  : clients = Map.unmodifiable(clients),
        _log = log,
        _preferences = preferences ?? SharedPreferences.getInstance {
    if (MusicSource.values.any((source) => clients[source]?.source != source)) {
      throw ArgumentError('Provide a client for every music source.');
    }
  }

  static const preferenceKey = 'music_source';
  final Map<MusicSource, MusicClient> clients;
  final void Function(String) _log;
  final Future<SharedPreferences> Function() _preferences;
  MusicSource _source = MusicSource.spotify;
  ConnectionPhase _phase = ConnectionPhase.loading;
  bool _busy = false, _disposed = false, _chooseAccount = false;
  int _epoch = 0;
  String? _error;

  MusicSource get source => _source;
  MusicClient get player => clients[_source]!;
  ConnectionPhase get phase => _phase;
  bool get busy => _busy;
  bool get canCancelLogin =>
      _busy &&
      _phase == ConnectionPhase.needsLogin &&
      player is CancelableConnection &&
      (player as CancelableConnection).canCancelLogin;
  int get epoch => _epoch;
  String? get error => _error;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _operation(Future<void> Function() action) async {
    if (_busy || _disposed) return;
    _busy = true;
    _error = null;
    _notify();
    try {
      await action();
    } on MusicLoginCancelledException {
      _error = null;
      _phase = ConnectionPhase.needsLogin;
    } catch (error) {
      _log('music source ${_source.name}: $error');
      _error = '$error';
      if (_phase == ConnectionPhase.loading) {
        _phase = ConnectionPhase.needsLogin;
      }
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<void> _restorePlayer() async {
    final restored = player.isConfigured && await player.restore();
    _phase = restored ? ConnectionPhase.running : ConnectionPhase.needsLogin;
  }

  Future<void> restore() => _operation(() async {
        final saved = (await _preferences()).getString(preferenceKey);
        final preferred =
            MusicSource.values.where((s) => s.name == saved).firstOrNull;
        _source = preferred != null && clients[preferred]!.isConfigured
            ? preferred
            : MusicSource.values.firstWhere((s) => clients[s]!.isConfigured,
                orElse: () => MusicSource.spotify);
        _epoch++;
        await _restorePlayer();
      });

  Future<void> select(MusicSource source) async {
    if (source == _source) return;
    await _operation(() async {
      if (!clients[source]!.isConfigured) {
        throw MusicControlException(
            clients[source]!.unavailableReason ?? 'Music source unavailable.');
      }
      // Only Lyricsflow owns the in-app player; external players keep playing.
      // A failed pause leaves the current session intact so switching is retryable.
      if (_source == MusicSource.appleMusic &&
          _phase == ConnectionPhase.running) {
        await player.pause();
      }
      _source = source;
      _phase = ConnectionPhase.loading;
      _epoch++;
      _chooseAccount = false;
      _notify();
      await (await _preferences()).setString(preferenceKey, source.name);
      await _restorePlayer();
    });
  }

  Future<void> login() => _operation(() async {
        if (_phase == ConnectionPhase.running) return;
        if (!player.isConfigured) {
          throw MusicControlException(
              player.unavailableReason ?? 'Music source unavailable.');
        }
        await player.login(chooseAccount: _chooseAccount);
        _epoch++;
        _chooseAccount = false;
        _phase = ConnectionPhase.running;
      });

  Future<void> cancelLogin() async {
    if (!canCancelLogin) return;
    try {
      await (player as CancelableConnection).cancelLogin();
    } catch (error) {
      _log('cancel connection ${_source.name}: $error');
      _error = '$error';
      _notify();
    }
  }

  Future<void> logout(
      {bool expired = false,
      bool switchAccount = false,
      String? reason}) async {
    await _operation(() async {
      _epoch++;
      _phase = ConnectionPhase.loading;
      _notify();
      try {
        await player.logout();
      } finally {
        _phase = ConnectionPhase.needsLogin;
        _chooseAccount = !expired;
        _error = reason;
      }
    });
    if (switchAccount && _error == null) await login();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
