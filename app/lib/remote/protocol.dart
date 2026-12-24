/// The control protocol between a device that plays music (the host) and the
/// devices that joined it: one authenticated JSON call per action.
library;

import '../audio_sync/json_values.dart';
import '../playback/models.dart';

const remotePort = 7490;
const remoteServiceType = '_lyricsflow._tcp';
const helloPath = '/r1/hello', pairPath = '/r1/pair', callPath = '/r1/call';
const artPath = '/r1/art/';

/// A host this device paired with.
class PairedHost {
  const PairedHost(
      {required this.id,
      required this.name,
      required this.address,
      required this.port,
      required this.token});

  factory PairedHost.fromJson(Map<String, Object?> json) => PairedHost(
      id: jsonString(json['id']),
      name: jsonString(json['name']),
      address: jsonString(json['address']),
      port: jsonInt(json['port']),
      token: jsonString(json['token']));

  final String id, name, address, token;
  final int port;

  Uri uri(String path) =>
      Uri(scheme: 'http', host: address, port: port, path: path);
  PairedHost at(String address, int port) => PairedHost(
      id: id, name: name, address: address, port: port, token: token);
  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'address': address,
        'port': port,
        'token': token
      };
}

/// What the host reports: its current song and how far its speakers lag.
class HostSnapshot {
  const HostSnapshot({required this.now, required this.outputDelayMs});
  final NowPlaying? now;
  final int outputDelayMs;

  /// The position is read when encoding, so a cached snapshot stays correct.
  Map<String, Object?> toJson({required String? Function(String?) art}) {
    final now = this.now;
    return {
      'outputDelayMs': outputDelayMs,
      'now': now == null
          ? null
          : {
              'id': now.id,
              'title': now.title,
              'artist': now.artist,
              'album': now.album,
              'durationMs': now.durationMs,
              'progressMs': now.positionMs,
              'isPlaying': now.isPlaying,
              'volumePercent': now.volumePercent,
              'artUrl': art(now.artUrl),
              'coverUrl': art(now.coverUrl),
            },
    };
  }

  factory HostSnapshot.fromJson(Map<String, Object?> json,
      {required String? Function(String?) art, int transitMs = 0}) {
    final data = json['now'];
    NowPlaying? now;
    if (data != null) {
      final song = jsonObject(data);
      final playing = jsonBool(song['isPlaying']);
      now = NowPlaying(
          id: jsonString(song['id']),
          title: jsonString(song['title'], allowEmpty: true),
          artist: jsonString(song['artist'], allowEmpty: true),
          album: jsonString(song['album'], allowEmpty: true),
          durationMs: jsonInt(song['durationMs']),
          progressMs: jsonInt(song['progressMs']) + (playing ? transitMs : 0),
          isPlaying: playing,
          volumePercent: song['volumePercent'] as int?,
          artUrl: art(song['artUrl'] as String?),
          coverUrl: art(song['coverUrl'] as String?));
    }
    return HostSnapshot(
        now: now, outputDelayMs: jsonInt(json['outputDelayMs']));
  }
}

Map<String, Object?> trackToJson(TrackSummary t) => {
      'uri': t.uri,
      'title': t.title,
      'artist': t.artist,
      'durationMs': t.durationMs,
      'imageUrl': t.imageUrl,
      'contextUri': t.contextUri,
      'queueId': t.queueId,
    };

TrackSummary trackFromJson(Map<String, Object?> json) => TrackSummary(
    uri: jsonString(json['uri'], allowEmpty: true),
    title: jsonString(json['title'], allowEmpty: true),
    artist: jsonString(json['artist'], allowEmpty: true),
    durationMs: jsonInt(json['durationMs']),
    imageUrl: json['imageUrl'] as String?,
    contextUri: json['contextUri'] as String?,
    queueId: json['queueId'] as String?);

Map<String, Object?> collectionToJson(MusicCollection c) => {
      'id': c.id,
      'title': c.title,
      'section': c.section,
      'subtitle': c.subtitle,
      'imageUrl': c.imageUrl,
    };

MusicCollection collectionFromJson(Map<String, Object?> json) =>
    MusicCollection(
        id: jsonString(json['id']),
        title: jsonString(json['title'], allowEmpty: true),
        section: jsonString(json['section'], allowEmpty: true),
        subtitle: json['subtitle'] as String?,
        imageUrl: json['imageUrl'] as String?);
