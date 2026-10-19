/// Persists one versioned server configuration and explicit Spotify route bindings.
library;

import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'endpoint.dart';
import 'failures.dart';
import 'json_values.dart';

class AudioSyncConfiguration {
  AudioSyncConfiguration(
      {required this.endpoint,
      this.autoConnect = true,
      Map<String, String> spotifyRoutes = const {}})
      : spotifyRoutes = Map.unmodifiable(spotifyRoutes) {
    if (spotifyRoutes.entries
        .any((e) => e.key.trim().isEmpty || e.value.trim().isEmpty)) {
      throw const AudioSyncFailure(AudioSyncFailureKind.configuration,
          'Spotify routes require a stream ID and a device ID.');
    }
  }
  static const schemaVersion = 1;
  final SnapcastEndpoint endpoint;
  final bool autoConnect;
  final Map<String, String> spotifyRoutes;

  factory AudioSyncConfiguration.fromJson(Map<String, Object?> json) {
    if (json['version'] != schemaVersion) {
      throw const FormatException('Unsupported audio settings version.');
    }
    return AudioSyncConfiguration(
        endpoint: SnapcastEndpoint.fromJson(jsonObject(json['endpoint'])),
        autoConnect: jsonBool(json['autoConnect']),
        spotifyRoutes: jsonObject(json['spotifyRoutes'])
            .map((key, value) => MapEntry(key, jsonString(value))));
  }
  Map<String, Object?> toJson() => {
        'version': schemaVersion,
        'endpoint': endpoint.toJson(),
        'autoConnect': autoConnect,
        'spotifyRoutes': spotifyRoutes
      };
}

abstract interface class AudioSyncSettingsStore {
  Future<AudioSyncConfiguration?> load();
  Future<void> save(AudioSyncConfiguration configuration);
  Future<void> clear();
}

class PreferencesAudioSyncStore implements AudioSyncSettingsStore {
  PreferencesAudioSyncStore({Future<SharedPreferences> Function()? preferences})
      : _preferences = preferences ?? SharedPreferences.getInstance;
  static const preferenceKey = 'audio_sync_configuration';
  final Future<SharedPreferences> Function() _preferences;

  @override
  Future<AudioSyncConfiguration?> load() async {
    try {
      final data = (await _preferences()).getString(preferenceKey);
      return data == null
          ? null
          : AudioSyncConfiguration.fromJson(jsonObject(jsonDecode(data)));
    } on Exception {
      throw const AudioSyncFailure(AudioSyncFailureKind.persistence,
          'Saved audio-server settings could not be read. Reconfigure the server.');
    }
  }

  @override
  Future<void> save(AudioSyncConfiguration configuration) async {
    final saved = await (await _preferences())
        .setString(preferenceKey, jsonEncode(configuration.toJson()));
    if (!saved) {
      throw const AudioSyncFailure(AudioSyncFailureKind.persistence,
          'Audio-server settings could not be saved.');
    }
  }

  @override
  Future<void> clear() async {
    final removed = await (await _preferences()).remove(preferenceKey);
    if (!removed) {
      throw const AudioSyncFailure(AudioSyncFailureKind.persistence,
          'Audio-server settings could not be removed.');
    }
  }
}
