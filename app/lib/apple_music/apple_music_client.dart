/// Adapts native Apple players to Lyricsflow's playback and capability contracts.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:lyricsflow_musickit/lyricsflow_musickit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../playback/models.dart';
import '../playback/music_client.dart';

const _commandTimeout = Duration(seconds: 30);
const _authorizationTimeout = Duration(minutes: 3);

class NativeMusicClient implements MusicClient {
  NativeMusicClient(
      {required this.source,
      MethodChannel? channel,
      bool? supported,
      Duration commandTimeout = _commandTimeout})
      : _channel = channel ?? musicKitChannel,
        _timeout = commandTimeout,
        isConfigured = supported ?? (Platform.isMacOS || Platform.isIOS);

  final MethodChannel _channel;
  final Duration _timeout;
  @override
  final MusicSource source;
  @override
  final bool isConfigured;
  String get _connectionKey => 'connected_${source.name}';
  @override
  String? get unavailableReason => isConfigured
      ? null
      : 'Apple Music is available on macOS and iOS in this build.';

  Future<T?> invoke<T>(String method,
      [Map<String, Object> arguments = const {}]) async {
    if (!isConfigured) throw MusicControlException(unavailableReason!);
    try {
      return await _channel.invokeMethod<T>(method, {
        'mode': source.name,
        ...arguments,
      }).timeout(method == 'connect' ? _authorizationTimeout : _timeout);
    } on TimeoutException {
      throw const MusicControlException(
          'Apple Music did not respond in time. Check the player and try again.');
    } on PlatformException catch (error) {
      if (error.code == 'permission_denied') {
        throw MusicAuthException(
            error.message ?? 'Apple Music authorization was denied.');
      }
      throw MusicControlException(
          error.message ?? 'Apple Music could not complete the request.');
    } on MissingPluginException {
      throw const MusicControlException(
          'The native Apple Music plugin is missing. Rebuild Lyricsflow.');
    }
  }

  @override
  Future<bool> restore() async {
    if (!isConfigured) return false;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_connectionKey) != true) return false;
    return await invoke<bool>('restore') ?? false;
  }

  @override
  Future<void> login({bool chooseAccount = false}) async {
    if (await invoke<bool>('connect') != true) {
      throw const MusicAuthException(
          'Apple Music authorization was not granted.');
    }
    await (await SharedPreferences.getInstance()).setBool(_connectionKey, true);
  }

  @override
  Future<void> logout() async {
    await (await SharedPreferences.getInstance()).remove(_connectionKey);
    await invoke<void>('disconnect');
  }

  @override
  Future<MusicAccount?> profile() async {
    final value = await invoke<Map<Object?, Object?>>('profile');
    if (value == null) {
      throw const FormatException('Missing Apple Music account response.');
    }
    return MusicAccount(
        name: value['name'] as String? ?? 'Apple Music',
        planLabel: value['planLabel'] as String?,
        canControlPlayback: value['canControlPlayback'] as bool? ?? false);
  }

  @override
  Future<NowPlaying?> nowPlaying() async {
    final data = await invoke<Map<Object?, Object?>>('nowPlaying');
    if (data == null) return null;
    return NowPlaying(
        id: 'apple:${data['id'] as String}',
        title: data['title'] as String,
        artist: data['artist'] as String,
        album: data['album'] as String? ?? '',
        durationMs: (data['durationMs'] as num).round(),
        progressMs: (data['progressMs'] as num).round(),
        isPlaying: data['isPlaying'] as bool,
        volumePercent: (data['volumePercent'] as num?)?.round(),
        artUrl: data['artUrl'] as String?,
        coverUrl: data['coverUrl'] as String?);
  }

  @override
  Future<void> play() => invoke<void>('play');
  @override
  Future<void> pause() => invoke<void>('pause');
  @override
  Future<void> next() => invoke<void>('next');
  @override
  Future<void> previous() => invoke<void>('previous');
  @override
  Future<void> seek(int positionMs) =>
      invoke<void>('seek', {'positionMs': positionMs < 0 ? 0 : positionMs});
}

class AppleMusicClient extends NativeMusicClient
    implements QueueClient, SearchClient, QueueEditClient, LibraryClient {
  AppleMusicClient({super.channel, super.supported, super.commandTimeout})
      : super(source: MusicSource.appleMusic);

  Future<List<TrackSummary>> _tracks(String method,
      [Map<String, Object> arguments = const {}]) async {
    final data = await invoke<List<Object?>>(method, arguments) ?? const [];
    return data.map((entry) {
      final song = Map<String, Object?>.from(entry as Map);
      return TrackSummary(
          uri: song['uri'] as String,
          title: song['title'] as String,
          artist: song['artist'] as String,
          durationMs: (song['durationMs'] as num).round(),
          imageUrl: song['artUrl'] as String?,
          queueId: song['queueId'] as String?);
    }).toList(growable: false);
  }

  @override
  Future<List<TrackSummary>> search(String query) {
    final term = query.trim();
    if (term.isEmpty) return Future.value(const []);
    return _tracks('search', {'query': term});
  }

  @override
  Future<List<TrackSummary>> queue() => _tracks('queue');
  @override
  Future<List<TrackSummary>> recentlyPlayed({int limit = 15}) async =>
      (await _tracks('recent')).take(limit).toList(growable: false);
  @override
  Future<void> skip(int count) => invoke<void>('skip', {'count': count});
  @override
  Future<void> playTrack(String trackUri, {String? contextUri}) =>
      invoke<void>('playTrack', {'uri': trackUri});

  @override
  Future<void> enqueue(String trackUri, {bool next = false}) =>
      invoke<void>('enqueue', {'uri': trackUri, 'next': next});
  @override
  Future<void> dequeue(String queueId) =>
      invoke<void>('dequeue', {'queueId': queueId});
  @override
  Future<void> move(String queueId, {String? before}) => invoke<void>(
      'move', {'queueId': queueId, if (before != null) 'before': before});

  @override
  Future<List<MusicCollection>> collections() async {
    final data = await invoke<List<Object?>>('collections') ?? const [];
    return [
      for (final entry in data.cast<Map<Object?, Object?>>())
        MusicCollection(
            id: entry['id'] as String,
            title: entry['title'] as String,
            section: entry['section'] as String,
            subtitle: entry['subtitle'] as String?,
            imageUrl: entry['artUrl'] as String?)
    ];
  }

  @override
  Future<void> playCollection(String id) =>
      invoke<void>('playCollection', {'id': id});
}

class MacMusicAppClient extends NativeMusicClient implements VolumeClient {
  MacMusicAppClient({super.channel, super.supported})
      : super(source: MusicSource.musicApp);

  @override
  Future<void> setVolume(int percent) =>
      invoke<void>('volume', {'percent': percent.clamp(0, 100)});
}

MusicClient createMusicAppClient() => Platform.isMacOS
    ? MacMusicAppClient()
    : NativeMusicClient(source: MusicSource.musicApp);
