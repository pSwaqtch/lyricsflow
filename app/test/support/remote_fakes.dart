/// Shared fakes for joining, hosting, and queue tests.
library;

import 'dart:async';

import 'package:lyricsflow/playback/models.dart';
import 'package:lyricsflow/playback/music_client.dart';
import 'package:lyricsflow/remote/discovery.dart';
import 'package:lyricsflow/remote/protocol.dart';
import 'package:lyricsflow/remote/remote_store.dart';

class MemoryHostStore implements JoinedHostStore {
  PairedHost? value;
  @override
  Future<PairedHost?> load() async => value;
  @override
  Future<void> save(PairedHost? host) async => value = host;
}

class NoDiscovery implements HostDiscovery {
  List<FoundHost> found = const [];
  @override
  Future<void> announce(
      {required String id, required String name, required int port}) async {}
  @override
  Future<void> stopAnnouncing() async {}
  @override
  Stream<List<FoundHost>> hosts() => Stream.value(found);
}

/// Follows a player without a queue, search, or volume, like the Music app.
class BasicPlayer implements MusicClient {
  NowPlaying? now;
  int reads = 0;
  final calls = <String>[];
  @override
  MusicSource get source => MusicSource.musicApp;
  @override
  bool get isConfigured => true;
  @override
  String? get unavailableReason => null;
  @override
  Future<bool> restore() async => true;
  @override
  Future<void> login({bool chooseAccount = false}) async {}
  @override
  Future<void> logout() async {}
  @override
  Future<MusicAccount?> profile() async => const MusicAccount(name: 'Test');
  @override
  Future<NowPlaying?> nowPlaying() async {
    reads++;
    return now;
  }

  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> next() async => calls.add('next');
  @override
  Future<void> previous() async => calls.add('previous');
  @override
  Future<void> seek(int positionMs) async => calls.add('seek $positionMs');
}

class QueuePlayer extends BasicPlayer
    implements QueueClient, SearchClient, QueueEditClient, LibraryClient {
  List<TrackSummary> upNext = [];
  List<TrackSummary> Function(String query) onSearch = (_) => const [];
  @override
  MusicSource get source => MusicSource.appleMusic;
  @override
  Future<List<TrackSummary>> queue() async => upNext;
  @override
  Future<List<TrackSummary>> recentlyPlayed({int limit = 15}) async => const [];
  @override
  Future<void> skip(int count) async => calls.add('skip $count');
  @override
  Future<void> playTrack(String trackUri, {String? contextUri}) async =>
      calls.add('playTrack $trackUri');
  @override
  Future<List<TrackSummary>> search(String query) async => onSearch(query);
  @override
  Future<void> enqueue(String trackUri, {bool next = false}) async =>
      calls.add('enqueue $trackUri${next ? ' next' : ''}');
  @override
  Future<void> dequeue(String queueId) async => calls.add('dequeue $queueId');
  @override
  Future<void> move(String queueId, {String? before}) async =>
      calls.add('move $queueId before $before');
  @override
  Future<List<MusicCollection>> collections() async => const [
        MusicCollection(id: 'p1', title: 'Evening', section: 'Your playlists')
      ];
  @override
  Future<void> playCollection(String id) async =>
      calls.add('playCollection $id');
}

NowPlaying song(String id,
        {String title = 'Song',
        String artist = 'Artist',
        int durationMs = 200000,
        int progressMs = 60000,
        bool playing = true,
        String? art}) =>
    NowPlaying(
        id: id,
        title: title,
        artist: artist,
        album: 'Album',
        durationMs: durationMs,
        progressMs: progressMs,
        isPlaying: playing,
        artUrl: art,
        elapsedMilliseconds: () => 0);

TrackSummary track(String uri, String title, String artist,
        {int durationMs = 200000, String? queueId}) =>
    TrackSummary(
        uri: uri,
        title: title,
        artist: artist,
        durationMs: durationMs,
        queueId: queueId);
