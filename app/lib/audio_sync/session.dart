/// Maintains fresh Snapcast snapshots, bounded reconnects, and stale-state visibility.
library;

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'endpoint.dart';
import 'failures.dart';
import 'json_values.dart';
import 'models.dart';
import 'rpc_client.dart';

enum SnapcastConnectionPhase {
  disconnected,
  connecting,
  ready,
  reconnecting,
  closed
}

class SnapcastConnectionState {
  const SnapcastConnectionState(
      {required this.phase,
      this.endpoint,
      this.snapshot,
      this.receivedAt,
      this.failure});
  final SnapcastConnectionPhase phase;
  final SnapcastEndpoint? endpoint;
  final SnapcastSnapshot? snapshot;
  final DateTime? receivedAt;
  final AudioSyncFailure? failure;
  bool get isFresh => phase == SnapcastConnectionPhase.ready;
}

class SnapcastSession extends ChangeNotifier {
  SnapcastSession(
      {required SnapcastRpc rpc,
      required AudioSyncLogger log,
      DateTime Function()? now,
      this.refreshInterval = const Duration(seconds: 15),
      this.notificationDelay = const Duration(milliseconds: 100)})
      : _rpc = rpc,
        _log = log,
        _now = now ?? DateTime.now {
    if (refreshInterval <= Duration.zero || notificationDelay < Duration.zero) {
      throw ArgumentError('Invalid audio-server refresh intervals.');
    }
    _events = _rpc.notifications.listen(_onNotification);
    _losses = _rpc.disconnections.listen(_onDisconnected);
  }
  static const reconnectDelays = [1, 2, 4, 8, 16, 30];
  final SnapcastRpc _rpc;
  final AudioSyncLogger _log;
  final DateTime Function() _now;
  final Duration refreshInterval, notificationDelay;
  late final StreamSubscription<SnapcastNotification> _events;
  late final StreamSubscription<AudioSyncFailure> _losses;
  SnapcastConnectionState _state = const SnapcastConnectionState(
      phase: SnapcastConnectionPhase.disconnected);
  SnapcastConnectionState get state => _state;
  int get revision => _revision;
  int _revision = 0, _retryAttempt = 0;
  SnapcastEndpoint? _desired;
  Timer? _retry, _heartbeat, _notification;
  Future<bool>? _opening;
  Future<SnapcastSnapshot>? _refreshing;
  bool _dirty = false, _closed = false;
  Future<void>? _closing;

  void _publish(SnapcastConnectionPhase phase,
      {AudioSyncFailure? failure,
      SnapcastSnapshot? snapshot,
      bool clear = false}) {
    if (_closed) return;
    _state = SnapcastConnectionState(
        phase: phase,
        endpoint: _desired,
        snapshot: snapshot ?? (clear ? null : _state.snapshot),
        receivedAt: snapshot != null
            ? _now()
            : clear
                ? null
                : _state.receivedAt,
        failure: failure);
    notifyListeners();
  }

  Future<bool> connect(SnapcastEndpoint endpoint) async {
    if (_closed) throw disposedFailure;
    if (_desired == endpoint && _state.isFresh) return true;
    final changed = _desired != endpoint;
    final revision = ++_revision;
    _desired = endpoint;
    _cancelTimers();
    _retryAttempt = 0;
    _publish(SnapcastConnectionPhase.connecting, clear: changed);
    await _rpc.disconnect();
    await _opening;
    if (_closed || revision != _revision) return false;
    return _attempt(revision);
  }

  Future<bool> _attempt(int revision) async {
    final operation = _open(revision);
    _opening = operation;
    try {
      return await operation;
    } finally {
      if (identical(_opening, operation)) _opening = null;
    }
  }

  Future<bool> _open(int revision) async {
    final endpoint = _desired;
    if (_closed || endpoint == null || revision != _revision) return false;
    try {
      await _rpc.connect(endpoint);
      if (_closed || revision != _revision) return false;
      await refresh(fresh: true);
      if (_closed || revision != _revision) return false;
      _retry?.cancel();
      _retry = null;
      _retryAttempt = 0;
      _heartbeat?.cancel();
      _heartbeat =
          Timer.periodic(refreshInterval, (_) => _refreshInBackground());
      return true;
    } on Exception catch (error) {
      if (_closed || revision != _revision) return false;
      final failure = _failure(error);
      _publish(SnapcastConnectionPhase.reconnecting, failure: failure);
      _log('snapcast.connect_failed',
          {'connection': revision, 'reason': failure.kind.name});
      _scheduleReconnect();
      return false;
    }
  }

  Future<SnapcastSnapshot> refresh({bool fresh = false}) async {
    if (_closed) throw disposedFailure;
    if (!_rpc.connected || _desired == null) throw disconnectedFailure;
    final revision = _revision;
    while (_refreshing != null) {
      final pending = _refreshing!;
      if (!fresh) return pending;
      await pending;
    }
    if (_closed) throw disposedFailure;
    if (!_rpc.connected || revision != _revision) throw disconnectedFailure;
    final operation = _readSnapshot(revision);
    _refreshing = operation;
    try {
      return await operation;
    } finally {
      if (identical(_refreshing, operation)) {
        _refreshing = null;
        if (_dirty && !_closed && _rpc.connected) _queueRefresh();
      }
    }
  }

  Future<SnapcastSnapshot> _readSnapshot(int revision) async {
    _dirty = false;
    try {
      final result = await _rpc.request('Server.GetStatus');
      final snapshot = SnapcastSnapshot.fromJson(jsonObject(result['server']));
      if (_closed || revision != _revision || !_rpc.connected) {
        throw disconnectedFailure;
      }
      _publish(SnapcastConnectionPhase.ready, snapshot: snapshot);
      return snapshot;
    } on Exception catch (error) {
      final failure = _failure(error);
      if (!_closed && revision == _revision) {
        _revision++;
        _publish(SnapcastConnectionPhase.reconnecting, failure: failure);
        await _rpc.disconnect();
        _scheduleReconnect();
      }
      throw failure;
    }
  }

  Future<Map<String, Object?>> call(
      String method, Map<String, Object?> params) {
    if (_closed) return Future.error(disposedFailure);
    if (!_state.isFresh) return Future.error(disconnectedFailure);
    return _rpc.request(method, params);
  }

  void _onNotification(SnapcastNotification event) {
    if (_closed || _desired == null) return;
    if (['Client.', 'Group.', 'Stream.', 'Server.']
        .any(event.method.startsWith)) {
      _dirty = true;
      _queueRefresh();
    } else {
      _log('snapcast.unknown_notification', {'connection': _revision});
    }
  }

  void _queueRefresh() {
    _notification ??= Timer(notificationDelay, () {
      _notification = null;
      if (_refreshing == null) _refreshInBackground();
    });
  }

  Future<void> _refreshInBackground() async {
    if (_closed || !_rpc.connected) return;
    try {
      await refresh();
    } on Exception catch (error) {
      _log('snapcast.refresh_failed',
          {'connection': _revision, 'reason': _failure(error).kind.name});
    }
  }

  void _onDisconnected(AudioSyncFailure failure) {
    if (_closed || _desired == null || _rpc.connected) return;
    _revision++;
    _heartbeat?.cancel();
    _publish(SnapcastConnectionPhase.reconnecting, failure: failure);
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_closed || _desired == null || _retry != null) return;
    final index = _retryAttempt.clamp(0, reconnectDelays.length - 1);
    _retryAttempt++;
    _retry = Timer(Duration(seconds: reconnectDelays[index]), () {
      _retry = null;
      if (_opening != null) {
        _scheduleReconnect();
      } else {
        unawaited(_attempt(_revision));
      }
    });
  }

  AudioSyncFailure _failure(Object error) => error is AudioSyncFailure
      ? error
      : AudioSyncFailure(
          error is FormatException
              ? AudioSyncFailureKind.protocol
              : AudioSyncFailureKind.connection,
          error is FormatException
              ? 'The audio server returned invalid room data.'
              : 'The audio server could not complete the operation.');

  void _cancelTimers() {
    _retry?.cancel();
    _heartbeat?.cancel();
    _notification?.cancel();
    _retry = _heartbeat = _notification = null;
    _dirty = false;
  }

  Future<void> disconnect() async {
    if (_closed) return;
    _revision++;
    _desired = null;
    _cancelTimers();
    _publish(SnapcastConnectionPhase.disconnected);
    await _rpc.disconnect();
  }

  Future<void> close() {
    if (_closing != null) return _closing!;
    _publish(SnapcastConnectionPhase.closed);
    _closed = true;
    _revision++;
    _cancelTimers();
    return _closing = _release();
  }

  Future<void> _release() async {
    await _events.cancel();
    await _losses.cancel();
    await _rpc.close();
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }
}
