/// Controls the player of another Lyricsflow device as if it were local.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../audio_sync/json_values.dart';
import '../playback/models.dart';
import '../playback/music_client.dart';
import 'discovery.dart';
import 'protocol.dart';
import 'remote_store.dart';

class RemoteClient
    implements
        MusicClient,
        QueueClient,
        SearchClient,
        QueueEditClient,
        LibraryClient,
        VolumeClient {
  RemoteClient(
      {required JoinedHostStore store,
      required this.discovery,
      http.Client? client,
      this.timeout = const Duration(seconds: 5),
      this.searchInterval = const Duration(seconds: 15)})
      : _store = store,
        _http = client ?? http.Client();

  final JoinedHostStore _store;
  final HostDiscovery discovery;
  final http.Client _http;
  final Duration timeout, searchInterval;

  /// Catalog requests go on to Apple's servers, so they get longer.
  static const _slowTimeout = Duration(seconds: 30);

  PairedHost? _host;
  PairedHost? get host => _host;
  int _outputDelayMs = 0;
  DateTime _searchedAt = DateTime(0);

  /// How far the host's speakers lag behind its player.
  int get outputDelayMs => _outputDelayMs;

  /// Why the host can't be reached right now; null while it answers.
  final problem = ValueNotifier<String?>(null);

  @override
  MusicSource get source => MusicSource.remote;
  @override
  bool get isConfigured => true;
  @override
  String? get unavailableReason => null;

  // --- joining ---

  /// Swaps the code shown on the host for a lasting token.
  Future<void> pair(
      {required String address,
      int port = remotePort,
      required String code,
      required String deviceName}) async {
    final uri = Uri(scheme: 'http', host: address, port: port, path: pairPath);
    final http.Response response;
    try {
      response = await _http
          .post(uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'code': code.trim(), 'name': deviceName}))
          .timeout(timeout);
    } on Exception {
      throw const MusicControlException(
          'No answer from that device. Check that it is awake, sharing, '
          'and on the same network.');
    }
    final json = _decode(response);
    if (response.statusCode != 200) {
      throw MusicControlException(
          json['error'] as String? ?? 'Pairing failed.');
    }
    try {
      _host = PairedHost(
          id: jsonString(json['id']),
          name: jsonString(json['name']),
          address: address,
          port: port,
          token: jsonString(json['token']));
    } on FormatException {
      throw _unreadable;
    }
    await _store.save(_host);
    problem.value = null;
  }

  @override
  Future<bool> restore() async => (_host ??= await _store.load()) != null;

  @override
  Future<void> login({bool chooseAccount = false}) async {
    if (!await restore()) {
      throw const MusicAuthException('Choose a device to join first.');
    }
  }

  @override
  Future<void> logout() async {
    _host = null;
    _outputDelayMs = 0;
    problem.value = null;
    await _store.save(null);
  }

  // --- calls ---

  static const _unreadable = MusicControlException(
      'The other device sent a reply this version can’t read. '
      'Update Lyricsflow on both.');

  static Map<String, Object?> _decode(http.Response response) {
    try {
      return jsonObject(jsonDecode(utf8.decode(response.bodyBytes)));
    } on FormatException {
      throw _unreadable;
    }
  }

  Future<Object?> _call(String method,
      {Map<String, Object?> args = const {}, Duration? timeout}) async {
    final host = _host;
    if (host == null) throw const MusicAuthException('Join a device first.');
    final http.Response response;
    try {
      response = await _http
          .post(host.uri(callPath),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer ${host.token}'
              },
              body: jsonEncode({...args, 'method': method}))
          .timeout(timeout ?? this.timeout);
    } on Exception catch (e) {
      if (e is TimeoutException ||
          e is SocketException ||
          e is http.ClientException) {
        problem.value = 'Can’t reach ${host.name}. It may be asleep or on '
            'another network. Reconnecting…';
        unawaited(_relocate(host));
        throw MusicControlException('Can’t reach ${host.name}.');
      }
      rethrow;
    }
    problem.value = null;
    if (response.statusCode == 401) {
      throw MusicAuthException(
          '${host.name} no longer knows this device. Pair it again.');
    }
    final json = _decode(response);
    if (response.statusCode != 200) {
      throw MusicControlException(
          json['error'] as String? ?? 'The other device refused.');
    }
    return json['result'];
  }

  /// Routers hand out new addresses; look the same host up again by its ID.
  Future<void> _relocate(PairedHost host) async {
    final now = DateTime.now();
    if (now.difference(_searchedAt) < searchInterval) return;
    _searchedAt = now;
    final found = await findHost(discovery, host.id);
    if (found == null || _host?.token != host.token) return;
    if (found.address == host.address && found.port == host.port) return;
    _host = host.at(found.address, found.port);
    await _store.save(_host);
  }

  T _read<T>(T Function() parse) {
    try {
      return parse();
    } on FormatException {
      throw _unreadable;
    }
  }

  List<TrackSummary> _tracks(Object? value) =>
      [for (final t in jsonList(value)) trackFromJson(jsonObject(t))];

  String? _art(String? url) =>
      url == null || !url.startsWith('/') ? url : _host?.uri(url).toString();

  @override
  Future<NowPlaying?> nowPlaying() async {
    final watch = Stopwatch()..start();
    final result = await _call('state');
    final snapshot = _read(() => HostSnapshot.fromJson(jsonObject(result),
        art: _art, transitMs: watch.elapsedMilliseconds ~/ 2));
    _outputDelayMs = snapshot.outputDelayMs;
    return snapshot.now;
  }

  @override
  Future<MusicAccount?> profile() async {
    final result = await _call('profile');
    return MusicAccount(
        name: _host?.name ?? 'Other device',
        planLabel: 'Joined device',
        canControlPlayback:
            _read(() => jsonBool(jsonObject(result)['canControl'])));
  }

  /// Has the host send its sound to other speakers, or explains why it can't.
  Future<void> startSpeakers() async {
    final result =
        await _call('speakers', args: {'on': true}, timeout: _slowTimeout);
    final state = _read(() => jsonObject(result));
    if (state['phase'] != 'on') {
      throw MusicControlException(state['message'] as String? ??
          'The other device is still starting its speakers. Try again.');
    }
  }

  @override
  Future<void> play() => _call('play');
  @override
  Future<void> pause() => _call('pause');
  @override
  Future<void> next() => _call('next');
  @override
  Future<void> previous() => _call('previous');
  @override
  Future<void> seek(int positionMs) =>
      _call('seek', args: {'positionMs': positionMs});
  @override
  Future<void> setVolume(int percent) =>
      _call('volume', args: {'percent': percent});

  @override
  Future<List<TrackSummary>> search(String query) async {
    final result =
        await _call('search', args: {'query': query}, timeout: _slowTimeout);
    return _read(() => _tracks(result));
  }

  @override
  Future<void> playTrack(String trackUri, {String? contextUri}) =>
      _call('playTrack',
          args: {'uri': trackUri, 'contextUri': contextUri},
          timeout: _slowTimeout);

  /// Both lists arrive together, so the pair of calls the panel makes is one.
  Future<Map<String, Object?>>? _lists;
  Future<Map<String, Object?>> _queueLists() => _lists ??= _call('queue')
      .then((r) => _read(() => jsonObject(r)))
      .whenComplete(() => _lists = null);

  @override
  Future<List<TrackSummary>> queue() async {
    final lists = await _queueLists();
    return _read(() => _tracks(lists['upNext']));
  }

  @override
  Future<List<TrackSummary>> recentlyPlayed({int limit = 15}) async {
    final lists = await _queueLists();
    return _read(() => _tracks(lists['recent'])).take(limit).toList();
  }

  @override
  Future<void> skip(int count) => _call('skip', args: {'count': count});
  @override
  Future<void> enqueue(String trackUri, {bool next = false}) => _call('enqueue',
      args: {'uri': trackUri, 'next': next}, timeout: _slowTimeout);
  @override
  Future<void> dequeue(String queueId) =>
      _call('dequeue', args: {'queueId': queueId});
  @override
  Future<void> move(String queueId, {String? before}) =>
      _call('move', args: {'queueId': queueId, 'before': before});

  @override
  Future<List<MusicCollection>> collections() async {
    final result = await _call('collections', timeout: _slowTimeout);
    return _read(() =>
        [for (final c in jsonList(result)) collectionFromJson(jsonObject(c))]);
  }

  @override
  Future<void> playCollection(String id) =>
      _call('playCollection', args: {'id': id}, timeout: _slowTimeout);
}
