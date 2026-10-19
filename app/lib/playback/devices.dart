/// Defines Spotify Connect device discovery, transfer, and observable failure contracts.
library;

import 'music_client.dart';

typedef PlaybackDeviceLogger = void Function(
    String event, Map<String, Object?> fields);

enum DeviceFailureKind {
  authentication,
  unavailable,
  restricted,
  premium,
  rateLimited,
  network,
  timeout,
  invalidResponse,
  unconfirmed,
  busy,
  sessionChanged,
}

class PlaybackDeviceFailure extends MusicControlException {
  const PlaybackDeviceFailure(this.kind, super.message, {this.retryAfter});
  final DeviceFailureKind kind;
  final Duration? retryAfter;
}

class PlaybackDevice {
  static const minimumVolumePercent = 0;
  static const maximumVolumePercent = 100;
  const PlaybackDevice(
      {required this.id,
      required this.name,
      required this.type,
      required this.active,
      required this.restricted,
      required this.privateSession,
      required this.supportsVolume,
      this.volumePercent});
  final String? id;
  final String name, type;
  final bool active, restricted, privateSession, supportsVolume;
  final int? volumePercent;
  bool get canTransfer => id != null && id!.isNotEmpty && !restricted;

  factory PlaybackDevice.fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final volume = json['volume_percent'];
    if ((id != null && id is! String) ||
        json['name'] is! String ||
        json['type'] is! String ||
        json['is_active'] is! bool ||
        json['is_restricted'] is! bool ||
        (volume != null &&
            (volume is! int ||
                volume < minimumVolumePercent ||
                volume > maximumVolumePercent))) {
      throw const FormatException('Invalid Spotify device.');
    }
    return PlaybackDevice(
        id: id as String?,
        name: json['name'] as String,
        type: json['type'] as String,
        active: json['is_active'] as bool,
        restricted: json['is_restricted'] as bool,
        privateSession: json['is_private_session'] == true,
        supportsVolume: json['supports_volume'] == true,
        volumePercent: volume as int?);
  }
}

class DevicePlayback {
  const DevicePlayback({required this.device, required this.playing});
  final PlaybackDevice device;
  final bool playing;
}

abstract interface class PlaybackDeviceClient {
  /// Changes on account login/logout, so results from an old account can be dropped.
  int get sessionRevision;
  Future<List<PlaybackDevice>> devices();
  Future<DevicePlayback?> currentPlayback();
  Future<void> transferPlayback(String deviceId, {bool resume = false});
}
