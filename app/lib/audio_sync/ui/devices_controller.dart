/// Coordinates visible device actions and polling without owning the audio service.
library;

import 'package:flutter/foundation.dart';
import '../../playback/music_client.dart';
import '../../playback/source_controller.dart';
import '../audio_sync.dart';

class DevicesController extends ChangeNotifier {
  DevicesController({required this.backend, required this.sources}) {
    backend.addListener(_changed);
    sources.addListener(_changed);
    _syncMonitoring();
  }

  final AudioSyncBackend backend;
  final SourceController sources;
  bool _working = false,
      _monitoring = false,
      _visible = true,
      _disposed = false;
  String? message;
  bool messageIsError = false;

  bool get spotifyConnected =>
      sources.source == MusicSource.spotify &&
      sources.phase == ConnectionPhase.running &&
      !sources.busy;
  bool get busy =>
      _working ||
      backend.busy ||
      backend.rooms.busy ||
      backend.spotify.state.busy ||
      sources.busy;
  bool get canEditRooms => !busy && backend.session.state.isFresh;
  bool get canUseSpotify => !busy && spotifyConnected;

  void setVisible(bool visible) {
    _visible = visible;
    _syncMonitoring();
  }

  void _syncMonitoring() {
    final desired = _visible && spotifyConnected && !_working;
    if (_monitoring == desired) return;
    _monitoring = desired;
    if (desired) {
      backend.spotify.startMonitoring(refreshImmediately: false);
    } else {
      backend.spotify.stopMonitoring();
    }
  }

  void _changed() {
    if (_disposed) return;
    _syncMonitoring();
    notifyListeners();
  }

  Future<bool> run(Future<void> Function() action, {String? success}) async {
    if (_disposed || busy) return false;
    _working = true;
    message = null;
    _changed();
    try {
      await action();
      if (!_disposed) {
        message = success;
        messageIsError = false;
      }
      return true;
    } on Exception catch (error) {
      // Typed backend errors already omit credentials and include recovery guidance.
      if (!_disposed) {
        message = error is MusicControlException ? error.message : '$error';
        messageIsError = true;
      }
      return false;
    } finally {
      _working = false;
      _changed();
    }
  }

  Future<void> refresh() async {
    await run(() async {
      // A failed server refresh must not hide independently available Spotify devices.
      final results = await Future.wait<Exception?>([
        if (backend.session.state.isFresh)
          _capture(() async {
            await backend.session.refresh(fresh: true);
          }),
        if (spotifyConnected) _capture(backend.spotify.refresh),
      ]);
      final failure = results.whereType<Exception>().firstOrNull;
      if (failure != null) throw failure;
    });
  }

  Future<Exception?> _capture(Future<void> Function() action) async {
    try {
      await action();
      return null;
    } on Exception catch (error) {
      return error;
    }
  }

  Future<void> connectSpotify() async {
    await run(() async {
      await sources.select(MusicSource.spotify);
      if (sources.source != MusicSource.spotify) {
        throw MusicControlException(
            sources.error ?? 'Could not select Spotify.');
      }
      if (sources.phase != ConnectionPhase.running) await sources.login();
      if (!spotifyConnected) {
        throw MusicControlException(
            sources.error ?? 'Spotify connection was cancelled.');
      }
      await backend.spotify.refresh();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    backend.removeListener(_changed);
    sources.removeListener(_changed);
    backend.spotify.stopMonitoring();
    super.dispose();
  }
}
