/// Persists the room this screen listens through and its measured audible delay.
library;

import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'endpoint.dart';
import 'failures.dart';
import 'json_values.dart';
import 'session.dart';
import 'settings_store.dart';

/// Kept apart from the lyric offset preference and Snapcast latency trim:
/// it describes one server's route to one room, not the listener's taste.
class ListeningCalibration {
  ListeningCalibration(
      {this.listeningGroupId, Map<String, int> delays = const {}})
      : delays = Map.unmodifiable(delays);
  static const maximumDelayMs = 2000;
  final String? listeningGroupId;

  /// Keyed by [key] of the source stream and the room.
  final Map<String, int> delays;

  static String key(String streamId, String groupId) => '$streamId\n$groupId';
  int delayFor(String streamId, String groupId) =>
      delays[key(streamId, groupId)] ?? 0;

  ListeningCalibration withListeningGroup(String? groupId) =>
      ListeningCalibration(listeningGroupId: groupId, delays: delays);

  ListeningCalibration withDelay(String streamId, String groupId, int ms) {
    if (ms < 0 || ms > maximumDelayMs) {
      throw const AudioSyncFailure(AudioSyncFailureKind.configuration,
          'Listening delay must be between 0 and 2000 ms.');
    }
    return ListeningCalibration(
        listeningGroupId: listeningGroupId,
        delays: {...delays, key(streamId, groupId): ms});
  }

  factory ListeningCalibration.fromJson(Map<String, Object?> json) =>
      ListeningCalibration(
          listeningGroupId: json['listeningGroupId'] == null
              ? null
              : jsonString(json['listeningGroupId']),
          delays: jsonObject(json['delays'])
              .map((key, value) => MapEntry(key, jsonInt(value))));
  Map<String, Object?> toJson() =>
      {'listeningGroupId': listeningGroupId, 'delays': delays};
}

/// Lyrics shift only while the listening room plays the active Spotify
/// device; any other route keeps normal lyric timing.
int listeningDelayMs(
    {required SnapcastConnectionState server,
    required AudioSyncConfiguration? configuration,
    required ListeningCalibration calibration,
    required String? activeDeviceId}) {
  final groupId = calibration.listeningGroupId;
  if (groupId == null ||
      activeDeviceId == null ||
      configuration == null ||
      !server.isFresh ||
      configuration.endpoint != server.endpoint) {
    return 0;
  }
  final group = server.snapshot?.group(groupId);
  if (group == null ||
      configuration.spotifyRoutes[group.streamId] != activeDeviceId) {
    return 0;
  }
  return calibration.delayFor(group.streamId, groupId);
}

abstract interface class ListeningCalibrationStore {
  Future<ListeningCalibration> load(SnapcastEndpoint endpoint);
  Future<void> save(SnapcastEndpoint endpoint, ListeningCalibration value);
}

class PreferencesCalibrationStore implements ListeningCalibrationStore {
  PreferencesCalibrationStore(
      {Future<SharedPreferences> Function()? preferences})
      : _preferences = preferences ?? SharedPreferences.getInstance;
  static const preferenceKey = 'audio_sync_listening';
  final Future<SharedPreferences> Function() _preferences;

  Future<Map<String, Object?>> _all() async {
    final data = (await _preferences()).getString(preferenceKey);
    return data == null ? {} : jsonObject(jsonDecode(data));
  }

  /// Unreadable calibration falls back to none; lyrics then use normal timing.
  @override
  Future<ListeningCalibration> load(SnapcastEndpoint endpoint) async {
    try {
      final value = (await _all())[endpoint.controlUri.toString()];
      return value == null
          ? ListeningCalibration()
          : ListeningCalibration.fromJson(jsonObject(value));
    } on Exception {
      return ListeningCalibration();
    }
  }

  @override
  Future<void> save(
      SnapcastEndpoint endpoint, ListeningCalibration value) async {
    Map<String, Object?> all;
    try {
      all = await _all();
    } on Exception {
      all = {};
    }
    all[endpoint.controlUri.toString()] = value.toJson();
    if (!await (await _preferences())
        .setString(preferenceKey, jsonEncode(all))) {
      throw const AudioSyncFailure(AudioSyncFailureKind.persistence,
          'Listening calibration could not be saved.');
    }
  }
}
