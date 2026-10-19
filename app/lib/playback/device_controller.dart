/// Serializes Spotify device actions and reports transfer success only after observing it.
library;

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'devices.dart';

class PlaybackDevicesState {
  PlaybackDevicesState(
      {Iterable<PlaybackDevice> devices = const [],
      this.playback,
      this.busy = false,
      this.stale = true,
      this.failure,
      this.retryAt,
      this.receivedAt})
      : devices = List.unmodifiable(devices);
  final List<PlaybackDevice> devices;
  final DevicePlayback? playback;
  final bool busy, stale;
  final PlaybackDeviceFailure? failure;
  final DateTime? retryAt;
  final DateTime? receivedAt;
}

class PlaybackDevicesController extends ChangeNotifier {
  PlaybackDevicesController(
      {required PlaybackDeviceClient client,
      required PlaybackDeviceLogger log,
      DateTime Function()? now,
      Future<void> Function(Duration)? delay,
      this.confirmationAttempts = 5,
      this.refreshInterval = const Duration(seconds: 15),
      this.staleAfter = const Duration(seconds: 30),
      this.confirmationInterval = const Duration(seconds: 1)})
      : _client = client,
        _log = log,
        _now = now ?? DateTime.now,
        _delay = delay ?? Future<void>.delayed {
    if (confirmationAttempts < 1 ||
        confirmationInterval < Duration.zero ||
        refreshInterval <= Duration.zero ||
        staleAfter < refreshInterval) {
      throw ArgumentError('Invalid Spotify transfer confirmation policy.');
    }
    _accountRevision = client.sessionRevision;
  }
  final PlaybackDeviceClient _client;
  final PlaybackDeviceLogger _log;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _delay;
  final int confirmationAttempts;
  final Duration confirmationInterval;
  final Duration refreshInterval, staleAfter;
  static const rateLimitFallback = Duration(seconds: 30);
  PlaybackDevicesState _state = PlaybackDevicesState();
  bool _busy = false, _disposed = false;
  int _accountRevision = 0, _operationId = 0;
  DateTime? _retryAt;
  Timer? _monitor;

  PlaybackDevicesState get state {
    if (_accountRevision != _client.sessionRevision) {
      return PlaybackDevicesState();
    }
    final receivedAt = _state.receivedAt;
    if (!_state.stale &&
        (receivedAt == null || _now().difference(receivedAt) >= staleAfter)) {
      return PlaybackDevicesState(
          devices: _state.devices,
          playback: _state.playback,
          busy: _busy,
          failure: _state.failure,
          retryAt: _retryAt,
          receivedAt: receivedAt);
    }
    return _state;
  }

  int get sessionRevision => _client.sessionRevision;

  Future<void> refresh() => _operation((revision) async {
        final devices = await _client.devices();
        final playback = await _client.currentPlayback();
        _checkAccount(revision);
        _publish(
            devices: devices, playback: playback, stale: false, observed: true);
        _checkAccount(revision);
      });

  Future<void> transfer(String deviceId, {bool resume = false}) =>
      _operation((revision) async {
        final devices = await _client.devices();
        _checkAccount(revision);
        final target = devices.where((d) => d.id == deviceId).firstOrNull;
        if (target == null) {
          throw const PlaybackDeviceFailure(DeviceFailureKind.unavailable,
              'The selected receiver is missing. Start it and refresh Spotify devices.');
        }
        if (!target.canTransfer) {
          throw const PlaybackDeviceFailure(DeviceFailureKind.restricted,
              'Spotify does not allow playback transfer to this device.');
        }
        var playback = await _client.currentPlayback();
        _checkAccount(revision);
        _publish(
            devices: devices, playback: playback, stale: false, observed: true);
        _checkAccount(revision);
        if (playback?.device.id == deviceId && (!resume || playback!.playing)) {
          return;
        }
        PlaybackDeviceFailure? uncertain;
        try {
          await _client.transferPlayback(deviceId, resume: resume);
        } on PlaybackDeviceFailure catch (error) {
          if (![DeviceFailureKind.network, DeviceFailureKind.timeout]
              .contains(error.kind)) {
            rethrow;
          }
          uncertain = error;
          _log('spotify.transfer_uncertain',
              {'operationId': _operationId, 'reason': error.kind.name});
        }
        for (var attempt = 0; attempt < confirmationAttempts; attempt++) {
          if (attempt > 0) await _delay(confirmationInterval);
          _checkAccount(revision);
          playback = await _client.currentPlayback();
          _checkAccount(revision);
          _publish(
              devices: devices,
              playback: playback,
              stale: false,
              observed: true);
          _checkAccount(revision);
          if (playback?.device.id == deviceId &&
              (!resume || playback!.playing)) {
            final confirmedDevices = await _client.devices();
            _checkAccount(revision);
            _publish(
                devices: confirmedDevices, playback: playback, stale: false);
            _checkAccount(revision);
            _log('spotify.transfer_confirmed',
                {'operationId': _operationId, 'deviceId': deviceId});
            return;
          }
        }
        throw uncertain ??
            const PlaybackDeviceFailure(DeviceFailureKind.unconfirmed,
                'Spotify accepted the request but has not confirmed the receiver. Refresh before retrying.');
      });

  Future<void> _operation(Future<void> Function(int revision) action) async {
    if (_disposed) {
      throw const PlaybackDeviceFailure(DeviceFailureKind.sessionChanged,
          'The Spotify device controller is closed.');
    }
    if (_busy) {
      throw const PlaybackDeviceFailure(DeviceFailureKind.busy,
          'Wait for the pending Spotify device operation.');
    }
    if (_accountRevision != _client.sessionRevision) {
      _state = PlaybackDevicesState();
      _retryAt = null;
    }
    if (_retryAt != null && _now().isBefore(_retryAt!)) {
      throw PlaybackDeviceFailure(DeviceFailureKind.rateLimited,
          'Wait for Spotify’s request limit to reset.',
          retryAfter: _retryAt!.difference(_now()));
    }
    final revision = _accountRevision = _client.sessionRevision;
    _operationId++;
    _busy = true;
    _publish(
        devices: state.devices, playback: state.playback, stale: state.stale);
    try {
      await action(revision);
    } on Exception catch (error) {
      final failure = error is PlaybackDeviceFailure
          ? error
          : const PlaybackDeviceFailure(DeviceFailureKind.network,
              'Spotify device information could not be updated. Reconnect or refresh.');
      if (failure.kind == DeviceFailureKind.rateLimited) {
        _retryAt = _now().add(failure.retryAfter ?? rateLimitFallback);
      }
      _publish(
          devices: state.devices,
          playback: state.playback,
          stale: true,
          failure: failure);
      _log('spotify.devices_failed',
          {'operationId': _operationId, 'reason': failure.kind.name});
      throw failure;
    } finally {
      _busy = false;
      if (!_disposed) {
        _state = PlaybackDevicesState(
            devices: state.devices,
            playback: state.playback,
            stale: state.stale,
            failure: _state.failure,
            retryAt: _retryAt,
            receivedAt: _state.receivedAt);
        notifyListeners();
      }
    }
  }

  void _checkAccount(int revision) {
    if (_disposed || revision != _client.sessionRevision) {
      throw const PlaybackDeviceFailure(DeviceFailureKind.sessionChanged,
          'The Spotify account changed. Refresh its devices.');
    }
  }

  void _publish(
      {required List<PlaybackDevice> devices,
      required DevicePlayback? playback,
      required bool stale,
      bool observed = false,
      PlaybackDeviceFailure? failure}) {
    if (_disposed) return;
    _state = PlaybackDevicesState(
        devices: devices,
        playback: playback,
        busy: _busy,
        stale: stale,
        failure: failure,
        retryAt: _retryAt,
        receivedAt: observed ? _now() : _state.receivedAt);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _monitor?.cancel();
    super.dispose();
  }

  /// Start after Spotify is connected; authentication failures stop background polling.
  void startMonitoring({bool refreshImmediately = true}) {
    if (_disposed) throw StateError('The Spotify device controller is closed.');
    _monitor ??= Timer.periodic(refreshInterval, (_) => _refreshInBackground());
    if (refreshImmediately) unawaited(_refreshInBackground());
  }

  void stopMonitoring() {
    _monitor?.cancel();
    _monitor = null;
  }

  Future<void> _refreshInBackground() async {
    if (_disposed ||
        _busy ||
        (_retryAt != null && _now().isBefore(_retryAt!))) {
      return;
    }
    try {
      await refresh();
    } on PlaybackDeviceFailure catch (error) {
      if (error.kind == DeviceFailureKind.authentication) stopMonitoring();
      _log('spotify.monitoring_delayed', {'reason': error.kind.name});
    }
  }
}
