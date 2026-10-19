/// Immutable server-authoritative rooms, receivers, streams, and volume values.
library;

import 'json_values.dart';

class SnapcastVolume {
  const SnapcastVolume({required this.percent, required this.muted});
  static const minimumPercent = 0;
  static const maximumPercent = 100;
  final int percent;
  final bool muted;

  factory SnapcastVolume.fromJson(Map<String, Object?> json) {
    final percent = jsonInt(json['percent']);
    if (percent < minimumPercent || percent > maximumPercent) {
      throw const FormatException('Receiver volume is outside 0–100%.');
    }
    return SnapcastVolume(percent: percent, muted: jsonBool(json['muted']));
  }
  Map<String, Object?> toJson() => {'percent': percent, 'muted': muted};
}

class SnapcastReceiver {
  const SnapcastReceiver(
      {required this.id,
      required this.name,
      required this.hostName,
      required this.connected,
      required this.volume,
      required this.latencyMs});
  final String id, name, hostName;
  final bool connected;
  final SnapcastVolume volume;
  final int latencyMs;
  String get displayName => name.isNotEmpty
      ? name
      : hostName.isNotEmpty
          ? hostName
          : id;

  factory SnapcastReceiver.fromJson(Map<String, Object?> json) {
    final config = jsonObject(json['config']);
    final host = jsonObject(json['host']);
    return SnapcastReceiver(
        id: jsonString(json['id']),
        name: jsonString(config['name'], allowEmpty: true),
        hostName: jsonString(host['name'], allowEmpty: true),
        connected: jsonBool(json['connected']),
        volume: SnapcastVolume.fromJson(jsonObject(config['volume'])),
        latencyMs: jsonInt(config['latency']));
  }
}

class SnapcastGroup {
  SnapcastGroup(
      {required this.id,
      required this.name,
      required this.streamId,
      required this.muted,
      required Iterable<SnapcastReceiver> receivers})
      : receivers = List.unmodifiable(receivers);
  final String id, name, streamId;
  final bool muted;
  final List<SnapcastReceiver> receivers;
  String get displayName => name.isNotEmpty
      ? name
      : receivers.isNotEmpty
          ? receivers.map((r) => r.displayName).join(', ')
          : id;

  factory SnapcastGroup.fromJson(Map<String, Object?> json) => SnapcastGroup(
      id: jsonString(json['id']),
      name: jsonString(json['name'], allowEmpty: true),
      streamId: jsonString(json['stream_id'], allowEmpty: true),
      muted: jsonBool(json['muted']),
      receivers: jsonList(json['clients'])
          .map((value) => SnapcastReceiver.fromJson(jsonObject(value))));
}

enum SnapcastStreamStatus { playing, idle, disabled, unknown }

class SnapcastStream {
  const SnapcastStream(
      {required this.id, required this.status, required this.sourceScheme});
  final String id, sourceScheme;
  final SnapcastStreamStatus status;
  bool get isSpotifyReceiver => sourceScheme == 'librespot';

  factory SnapcastStream.fromJson(Map<String, Object?> json) {
    final status = jsonString(json['status']);
    return SnapcastStream(
        id: jsonString(json['id']),
        status: SnapcastStreamStatus.values.firstWhere((v) => v.name == status,
            orElse: () => SnapcastStreamStatus.unknown),
        // Source URLs can contain credentials; retain only the source type.
        sourceScheme: jsonString(jsonObject(json['uri'])['scheme']));
  }
}

class SnapcastSnapshot {
  SnapcastSnapshot(
      {required this.serverName,
      required this.serverVersion,
      required Iterable<SnapcastGroup> groups,
      required Iterable<SnapcastStream> streams})
      : groups = List.unmodifiable(groups),
        streams = List.unmodifiable(streams);
  final String serverName, serverVersion;
  final List<SnapcastGroup> groups;
  final List<SnapcastStream> streams;
  Iterable<SnapcastReceiver> get receivers => groups.expand((g) => g.receivers);
  SnapcastGroup? group(String id) =>
      groups.where((g) => g.id == id).firstOrNull;
  SnapcastReceiver? receiver(String id) =>
      receivers.where((r) => r.id == id).firstOrNull;
  SnapcastStream? stream(String id) =>
      streams.where((s) => s.id == id).firstOrNull;

  factory SnapcastSnapshot.fromJson(Map<String, Object?> json) {
    final server = jsonObject(json['server']);
    final snapshot = SnapcastSnapshot(
        serverName:
            jsonString(jsonObject(server['host'])['name'], allowEmpty: true),
        serverVersion: jsonString(jsonObject(server['snapserver'])['version']),
        groups: jsonList(json['groups'])
            .map((v) => SnapcastGroup.fromJson(jsonObject(v))),
        streams: jsonList(json['streams'])
            .map((v) => SnapcastStream.fromJson(jsonObject(v))));
    void unique(Iterable<String> ids) {
      final values = ids.toList();
      if (values.toSet().length != values.length) {
        throw const FormatException('Duplicate IDs in server status.');
      }
    }

    unique(snapshot.groups.map((g) => g.id));
    unique(snapshot.receivers.map((r) => r.id));
    unique(snapshot.streams.map((s) => s.id));
    return snapshot;
  }
}
