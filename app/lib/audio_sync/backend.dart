/// Composes persistent audio-server settings, room commands, and explicit Spotify routing.
library;

import 'dart:async';
import 'package:flutter/foundation.dart';
import '../playback/device_controller.dart';
import '../playback/devices.dart';
import 'calibration.dart';
import 'failures.dart';
import 'playback_route.dart';
import 'room_commands.dart';
import 'rpc_client.dart';
import 'session.dart';
import 'settings_store.dart';

class AudioSyncBackend extends ChangeNotifier {
  /// Owns its connection and controllers; it never starts or stops audio services.
  AudioSyncBackend(
      {required PlaybackDeviceClient spotifyClient,
      required AudioSyncLogger log,
      AudioSyncSettingsStore? settings,
      ListeningCalibrationStore? calibrationStore,
      SnapcastRpc? rpc})
      : _log = log,
        _settings = settings ?? PreferencesAudioSyncStore(),
        _calibrationStore = calibrationStore ?? PreferencesCalibrationStore(),
        session =
            SnapcastSession(rpc: rpc ?? SnapcastRpcClient(log: log), log: log),
        spotify = PlaybackDevicesController(client: spotifyClient, log: log) {
    rooms = SnapcastRoomCommands(session: session, log: log);
    session.addListener(_changed);
    rooms.addListener(_changed);
    spotify.addListener(_changed);
  }
  final AudioSyncLogger _log;
  final AudioSyncSettingsStore _settings;
  final ListeningCalibrationStore _calibrationStore;
  final SnapcastSession session;
  final PlaybackDevicesController spotify;
  late final SnapcastRoomCommands rooms;
  AudioSyncConfiguration? _configuration;
  ListeningCalibration _calibration = ListeningCalibration();
  Exception? _failure;
  bool _busy = false, _initialized = false, _closed = false;
  int _operationId = 0;
  Future<void>? _closing;

  AudioSyncConfiguration? get configuration => _configuration;
  ListeningCalibration get calibration => _calibration;
  Exception? get failure => _failure;
  bool get busy => _busy;
  Uri? get snapwebUri => _configuration?.endpoint.webUri;

  Future<void> initialize() => _operation(() async {
        if (_initialized) return;
        final configuration = await _settings.load();
        _ensureOpen();
        _configuration = configuration;
        _initialized = true;
        if (configuration != null) {
          _calibration = await _calibrationStore.load(configuration.endpoint);
          _ensureOpen();
        }
        if (configuration?.autoConnect == true) {
          await session.connect(configuration!.endpoint);
        }
      });

  /// Saving before connecting keeps a failed server address editable and retryable.
  Future<void> configure(AudioSyncConfiguration configuration) =>
      _operation(() async {
        await _settings.save(configuration);
        _ensureOpen();
        _calibration = await _calibrationStore.load(configuration.endpoint);
        _ensureOpen();
        _configuration = configuration;
        _initialized = true;
        if (configuration.autoConnect) {
          await session.connect(configuration.endpoint);
        } else {
          await session.disconnect();
        }
      });

  Future<void> connect() => _operation(() async {
        final configuration = _requireConfiguration();
        if (!await session.connect(configuration.endpoint)) {
          throw session.state.failure ?? disconnectedFailure;
        }
      });

  /// Disconnecting control leaves Snapcast's audio transport and receivers running.
  Future<void> disconnect() => _operation(() async {
        final configuration = _configuration;
        if (configuration != null) {
          final updated = AudioSyncConfiguration(
              endpoint: configuration.endpoint,
              spotifyRoutes: configuration.spotifyRoutes,
              autoConnect: false);
          await _settings.save(updated);
          _ensureOpen();
          _configuration = updated;
        }
        await session.disconnect();
      });

  Future<void> forgetServer() => _operation(() async {
        await _settings.clear();
        _ensureOpen();
        _configuration = null;
        _calibration = ListeningCalibration();
        await session.disconnect();
      });

  /// The user binds exact IDs; display names and source names never establish a route.
  Future<void> bindSpotifyStream(String streamId, String? deviceId) =>
      _operation(() async {
        final configuration = _requireConfiguration();
        final routes = Map<String, String>.of(configuration.spotifyRoutes);
        if (deviceId == null) {
          routes.remove(streamId);
        } else {
          final connection = session.revision,
              account = spotify.sessionRevision;
          _checkRouteSession(connection, account);
          final snapshot = await session.refresh(fresh: true);
          if (snapshot.stream(streamId)?.isSpotifyReceiver != true) {
            throw const AudioSyncFailure(AudioSyncFailureKind.configuration,
                'Select a Spotify receiver stream on the audio server.');
          }
          await spotify.refresh();
          _checkRouteSession(connection, account);
          final device =
              spotify.state.devices.where((d) => d.id == deviceId).firstOrNull;
          if (device == null || !device.canTransfer) {
            throw const PlaybackDeviceFailure(DeviceFailureKind.unavailable,
                'Select an available, controllable Spotify receiver.');
          }
          routes[streamId] = deviceId;
        }
        final updated = AudioSyncConfiguration(
            endpoint: configuration.endpoint,
            autoConnect: configuration.autoConnect,
            spotifyRoutes: routes);
        await _settings.save(updated);
        _ensureOpen();
        _configuration = updated;
      });

  /// Audible delay for lyrics; 0 unless the listening room plays [activeDeviceId].
  int lyricDelayMs(String? activeDeviceId) => listeningDelayMs(
      server: session.state,
      configuration: _configuration,
      calibration: _calibration,
      activeDeviceId: activeDeviceId);

  /// Not an [_operation]: calibration is tuned while routing may be pending.
  Future<void> selectListeningGroup(String? groupId) =>
      _saveCalibration(_calibration.withListeningGroup(groupId));

  Future<void> setListeningDelay(String groupId, int ms) {
    final group = session.state.snapshot?.group(groupId);
    if (group == null) throw disconnectedFailure;
    return _saveCalibration(
        _calibration.withDelay(group.streamId, groupId, ms));
  }

  Future<void> _saveCalibration(ListeningCalibration value) async {
    _ensureOpen();
    final endpoint = _requireConfiguration().endpoint;
    _calibration = value;
    _changed();
    await _calibrationStore.save(endpoint, value);
  }

  GroupPlaybackRoute routeForGroup(String groupId) =>
      GroupPlaybackRoute.resolve(
          groupId: groupId,
          server: session.state,
          spotify: spotify.state,
          configuration: _configuration);

  Future<void> transferToRoom(
          {required String groupId,
          required String streamId,
          bool resume = false}) =>
      _operation(() async {
        final configuration = _requireConfiguration();
        final deviceId = configuration.spotifyRoutes[streamId];
        _checkRouteSession(session.revision, spotify.sessionRevision);
        if (deviceId == null) {
          throw const AudioSyncFailure(AudioSyncFailureKind.configuration,
              'Bind this stream to a Spotify receiver before transferring playback.');
        }
        if (rooms.busy) {
          throw const AudioSyncFailure(
              AudioSyncFailureKind.busy, 'Wait for the pending room change.');
        }
        final snapshot = await session.refresh(fresh: true);
        final group = snapshot.group(groupId);
        if (group == null ||
            snapshot.stream(streamId)?.isSpotifyReceiver != true ||
            !group.receivers.any((r) => r.connected)) {
          throw const AudioSyncFailure(AudioSyncFailureKind.disconnected,
              'The room needs an available stream and at least one connected receiver.');
        }
        final connection = session.revision, account = spotify.sessionRevision;
        var stage = RoomTransferStage.spotify;
        var spotifyConfirmed = false, roomConfirmed = false;
        try {
          await spotify.transfer(deviceId, resume: resume);
          spotifyConfirmed = true;
          _checkRouteSession(connection, account);
          stage = RoomTransferStage.room;
          await rooms.setGroupStream(groupId, streamId,
              expectedStreamId: group.streamId);
          roomConfirmed = true;
          stage = RoomTransferStage.confirmation;
          await spotify.refresh();
          await session.refresh(fresh: true);
          _checkRouteSession(connection, account);
          final route = routeForGroup(groupId);
          if (!route.matchesSpotify ||
              route.streamId != streamId ||
              route.expectedDeviceId != deviceId ||
              route.connectedReceivers == 0 ||
              (resume && !route.playing)) {
            throw const AudioSyncFailure(AudioSyncFailureKind.unconfirmed,
                'Playback changed during the transfer. Check the active device and room stream.');
          }
          _log('audio_sync.route_confirmed', {
            'operationId': _operationId,
            'groupId': groupId,
            'streamId': streamId,
            'deviceId': deviceId
          });
        } on Exception catch (error) {
          // These systems cannot commit atomically. Report partial success; do not undo
          // a later user action in Spotify or Snapweb with an automatic rollback.
          throw RoomTransferFailure(
              stage: stage,
              spotifyConfirmed: spotifyConfirmed,
              roomConfirmed: roomConfirmed,
              cause: error);
        }
      });

  void _checkRouteSession(int connection, int account) {
    _ensureOpen();
    if (connection != session.revision ||
        account != spotify.sessionRevision ||
        !session.state.isFresh ||
        _configuration?.endpoint != session.state.endpoint) {
      throw const AudioSyncFailure(AudioSyncFailureKind.unconfirmed,
          'The server or Spotify account changed during routing. Refresh both before retrying.');
    }
  }

  AudioSyncConfiguration _requireConfiguration() =>
      _configuration ??
      (throw const AudioSyncFailure(AudioSyncFailureKind.configuration,
          'Configure an audio server first.'));

  void _ensureOpen() {
    if (_closed) throw disposedFailure;
  }

  void _changed() {
    if (!_closed) notifyListeners();
  }

  Future<void> _operation(Future<void> Function() action) async {
    _ensureOpen();
    if (_busy) {
      throw const AudioSyncFailure(AudioSyncFailureKind.busy,
          'Wait for the pending audio setup or routing operation.');
    }
    _busy = true;
    _failure = null;
    _operationId++;
    _changed();
    try {
      _ensureOpen();
      await action();
    } on Exception catch (error) {
      _failure = error;
      _log('audio_sync.operation_failed',
          {'operationId': _operationId, 'type': error.runtimeType.toString()});
      rethrow;
    } finally {
      _busy = false;
      _changed();
    }
  }

  Future<void> close() {
    if (_closing != null) return _closing!;
    _closed = true;
    session.removeListener(_changed);
    rooms.removeListener(_changed);
    spotify.removeListener(_changed);
    rooms.dispose();
    spotify.dispose();
    return _closing = _release();
  }

  Future<void> _release() async {
    await session.close();
    session.dispose();
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }
}
