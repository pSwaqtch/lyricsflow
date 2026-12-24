/// Shares this device's player with paired devices on the local network.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../audio_sync/json_values.dart';
import '../lyrics.dart';
import '../playback/models.dart';
import '../playback/music_client.dart';
import 'discovery.dart';
import 'protocol.dart';
import 'remote_store.dart';
import 'system_volume.dart';
import 'web_page.dart';

/// A refused request: the HTTP status and what to tell the user.
class _Refused implements Exception {
  const _Refused(this.status, this.message);
  final int status;
  final String message;
}

class HostService extends ChangeNotifier {
  HostService({
    required MusicClient? Function() player,
    required int Function() outputDelayMs,
    required HostDiscovery discovery,
    required void Function(String) log,
    this.port = remotePort,
    this.systemVolume,
    this.onActive,
    this.speakers,
    Future<List<LyricsOption>> Function(NowPlaying)? fetchLyrics,
    String? name,
    DateTime Function()? clock,
    Random? random,
  })  : _player = player,
        _outputDelayMs = outputDelayMs,
        _discovery = discovery,
        _log = log,
        _fetchLyrics = fetchLyrics ??
            ((now) => fetchLyricsOptions(
                title: now.title,
                artist: now.artist,
                album: now.album,
                durationMs: now.durationMs)),
        name = name ?? Platform.localHostname.replaceAll('.local', ''),
        _clock = clock ?? DateTime.now,
        _random = random ?? Random.secure();

  /// The connected local player, or null when there is nothing to share.
  final MusicClient? Function() _player;
  final int Function() _outputDelayMs;
  final HostDiscovery _discovery;
  final void Function(String) _log;
  final Future<List<LyricsOption>> Function(NowPlaying) _fetchLyrics;
  final SystemVolume? systemVolume;

  /// Told when sharing starts and stops, to keep the app responsive meanwhile.
  final void Function(bool active)? onActive;

  /// Turns playing on several speakers on or off (null leaves it), and
  /// reports how it is going.
  final Future<Map<String, Object?>> Function(bool? on)? speakers;
  final String name;
  final int port;
  final DateTime Function() _clock;
  final Random _random;

  static const codeLifetime = Duration(minutes: 2);
  static const maxAttempts = 5;
  static const _maxBody = 16 * 1024;

  /// Several remotes polling at once share one read of the player.
  static const _snapshotAge = Duration(milliseconds: 400);

  HostSettings? _settings;
  HttpServer? _server;
  List<String> _addresses = const [];
  String? _error, _code;
  DateTime _codeExpires = DateTime(0);
  int _attempts = 0;
  Timer? _codeTimer;
  bool _disposed = false;

  Future<HostSnapshot>? _snapshot;
  DateTime _snapshotAt = DateTime(0);
  int _artRevision = 0;
  String? _artSource;
  Uint8List? _artBytes;
  String? _artType, _lyricsFor;
  Future<List<LyricsOption>>? _lyrics;

  bool get running => _server != null;
  bool get enabled => _settings?.enabled ?? false;
  String? get error => _error;
  List<AllowedDevice> get devices => _settings?.devices ?? const [];

  /// Where the web page can be opened, one per network.
  List<String> get webAddresses =>
      [for (final a in _addresses) 'http://$a:${_server?.port ?? port}'];

  /// The code to type on the joining device, while it is valid.
  String? get pairingCode =>
      _code != null && _clock().isBefore(_codeExpires) ? _code : null;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  // --- lifecycle ---

  String _newSecret(int bytes) => [
        for (var i = 0; i < bytes; i++)
          _random.nextInt(256).toRadixString(16).padLeft(2, '0')
      ].join();

  Future<void> restore() async {
    _settings = await HostSettings.load(() => _newSecret(8));
    if (enabled) await _start();
    _changed();
  }

  Future<void> setEnabled(bool value) async {
    final settings = _settings ??= await HostSettings.load(() => _newSecret(8));
    _settings = settings.copyWith(enabled: value);
    await _settings!.save();
    value ? await _start() : await _stop();
    _changed();
  }

  Future<void> _start() async {
    if (_server != null) return;
    _error = null;
    try {
      final server =
          _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
      server.listen((request) => unawaited(_handle(request)));
    } on SocketException catch (e) {
      _log('host: cannot listen on $port: $e');
      _error = 'Could not start sharing. Port $port is already in use.';
      return;
    }
    onActive?.call(true);
    try {
      _addresses = [
        for (final i
            in await NetworkInterface.list(type: InternetAddressType.IPv4))
          for (final a in i.addresses) a.address
      ];
      await _discovery.announce(
          id: _settings!.id, name: name, port: _server!.port);
    } on Exception catch (e) {
      // Joining by address still works.
      _log('host: not announced: $e');
      _error = 'Other devices can’t find this one automatically. '
          'Join by typing its address.';
    }
  }

  Future<void> _stop() async {
    cancelPairing();
    final server = _server;
    _server = null;
    _addresses = const [];
    if (server == null) return;
    onActive?.call(false);
    await server.close(force: true);
    try {
      await _discovery.stopAnnouncing();
    } on Exception catch (e) {
      _log('host: could not stop announcing: $e');
    }
  }

  // --- pairing ---

  void startPairing() {
    if (!running) return;
    _code = _random.nextInt(1000000).toString().padLeft(6, '0');
    _codeExpires = _clock().add(codeLifetime);
    _attempts = 0;
    _codeTimer?.cancel();
    _codeTimer = Timer(codeLifetime, cancelPairing);
    _changed();
  }

  void cancelPairing() {
    _codeTimer?.cancel();
    _codeTimer = null;
    if (_code == null) return;
    _code = null;
    _changed();
  }

  Future<void> remove(AllowedDevice device) async {
    _settings = _settings!.copyWith(
        devices:
            devices.where((d) => d.tokenHash != device.tokenHash).toList());
    await _settings!.save();
    _changed();
  }

  static String _hash(String token) =>
      sha256.convert(utf8.encode(token)).toString();

  Future<Map<String, Object?>> _pair(Map<String, Object?> body) async {
    final code = pairingCode;
    if (code == null) {
      throw const _Refused(403,
          'No pairing code is active. Choose “Pair a device” on the host.');
    }
    if (body['code'] != code) {
      // Few enough tries that guessing a six-digit code is hopeless.
      if (++_attempts >= maxAttempts) cancelPairing();
      throw const _Refused(403, 'That code is not right. Check it and retry.');
    }
    cancelPairing();
    final raw = body['name'];
    final label = raw is String && raw.trim().isNotEmpty
        ? raw.trim().substring(0, min(40, raw.trim().length))
        : 'Device';
    final token = _newSecret(32);
    _settings = _settings!.copyWith(devices: [
      ...devices,
      AllowedDevice(name: label, tokenHash: _hash(token), pairedAt: _clock())
    ]);
    await _settings!.save();
    _changed();
    return {'id': _settings!.id, 'name': name, 'token': token};
  }

  bool _authorized(HttpRequest request) {
    final header = request.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (!header.startsWith('Bearer ')) return false;
    final hash = _hash(header.substring(7));
    return devices.any((d) => d.tokenHash == hash);
  }

  // --- requests ---

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Cache-Control', 'no-store');
    try {
      final path = request.uri.path;
      if (request.method == 'GET' && path == '/') {
        response.headers
          ..contentType = ContentType.html
          ..set('Content-Security-Policy', webPagePolicy);
        response.write(webPage);
      } else if (request.method == 'GET' && path == helloPath) {
        _json(response, {'id': _settings!.id, 'name': name});
      } else if (request.method == 'GET' && path.startsWith(artPath)) {
        _art(request);
      } else if (request.method == 'POST' && path == pairPath) {
        _json(response, await _pair(await _body(request)));
      } else if (request.method == 'POST' && path == callPath) {
        if (!_authorized(request)) {
          throw const _Refused(401, 'This device is not paired.');
        }
        final body = await _body(request);
        _json(response,
            {'result': await _call(jsonString(body['method']), body)});
      } else {
        throw const _Refused(404, 'Not found.');
      }
    } on _Refused catch (e) {
      response.statusCode = e.status;
      _json(response, {'error': e.message});
    } on FormatException {
      response.statusCode = 400;
      _json(response, {'error': 'The request was not understood.'});
    } on MusicControlException catch (e) {
      response.statusCode = 409;
      _json(response, {'error': e.message});
    } on MusicAuthException catch (e) {
      // Not a 401: the pairing is fine, the host's own music login is not.
      response.statusCode = 409;
      _json(response, {'error': e.message});
    } catch (e) {
      _log('host: ${request.uri.path} failed: $e');
      response.statusCode = 500;
      _json(response, {'error': 'The host could not do that.'});
    } finally {
      await response.close().catchError((Object _) => null);
    }
  }

  void _json(HttpResponse response, Object body) {
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
  }

  Future<Map<String, Object?>> _body(HttpRequest request) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request.timeout(const Duration(seconds: 10),
        onTimeout: (sink) => sink.close())) {
      bytes.add(chunk);
      if (bytes.length > _maxBody) {
        throw const _Refused(413, 'The request is too large.');
      }
    }
    return jsonObject(jsonDecode(utf8.decode(bytes.takeBytes())));
  }

  MusicClient get _connected =>
      _player() ??
      (throw const MusicControlException(
          'Connect a music source on the host first.'));

  /// The connected player as [T], or an explanation that it can't do this.
  T _as<T>(String what) {
    final player = _connected;
    if (player is T) return player as T;
    throw MusicControlException('$what needs the host to use '
        '“${MusicSource.appleMusic.label}”.');
  }

  Future<Object?> _call(String method, Map<String, Object?> args) async {
    switch (method) {
      case 'state':
        return (await snapshot()).toJson(art: _shareArt);
      case 'lyrics':
        return _lyricsJson();
      case 'profile':
        final p = await _connected.profile();
        return {'canControl': p?.canControlPlayback ?? true};
      case 'search':
        final tracks = await _as<SearchClient>('Search')
            .search(jsonString(args['query'], allowEmpty: true));
        return [for (final t in tracks) trackToJson(t)];
      case 'queue':
        final player = _connected;
        if (player is! QueueClient) {
          return {'upNext': const <Object>[], 'recent': const <Object>[]};
        }
        final lists = await Future.wait([
          (player as QueueClient).queue(),
          (player as QueueClient).recentlyPlayed()
        ]);
        return {
          'upNext': [for (final t in lists[0]) trackToJson(t)],
          'recent': [for (final t in lists[1]) trackToJson(t)],
        };
      case 'collections':
        return [
          for (final c in await _as<LibraryClient>('Browsing').collections())
            collectionToJson(c)
        ];
      case 'speakers':
        final control = speakers ??
            (throw const MusicControlException(
                'This host can’t play on several speakers.'));
        return control(args['on'] == null ? null : jsonBool(args['on']));
    }
    await _command(method, args);
    _snapshot = null; // the next read must see the effect
    return null;
  }

  Future<void> _command(String method, Map<String, Object?> args) async {
    switch (method) {
      case 'play':
        await _connected.play();
      case 'pause':
        await _connected.pause();
      case 'next':
        await _connected.next();
      case 'previous':
        await _connected.previous();
      case 'seek':
        await _connected.seek(max(0, jsonInt(args['positionMs'])));
      case 'volume':
        final percent = jsonInt(args['percent']).clamp(0, 100);
        final player = _connected;
        if (player is VolumeClient) {
          await (player as VolumeClient).setVolume(percent);
        } else if (systemVolume != null) {
          await systemVolume!.write(percent);
        } else {
          throw const MusicControlException(
              'The host can’t change its volume.');
        }
      case 'playTrack':
        final player = _connected;
        final uri = jsonString(args['uri']);
        final context = args['contextUri'] as String?;
        player is QueueClient
            ? await (player as QueueClient).playTrack(uri, contextUri: context)
            : await _as<SearchClient>('Choosing a song').playTrack(uri);
      case 'skip':
        await _as<QueueClient>('The queue').skip(jsonInt(args['count']));
      case 'enqueue':
        await _as<QueueEditClient>('Changing the queue')
            .enqueue(jsonString(args['uri']), next: args['next'] == true);
      case 'dequeue':
        await _as<QueueEditClient>('Changing the queue')
            .dequeue(jsonString(args['queueId']));
      case 'move':
        await _as<QueueEditClient>('Changing the queue').move(
            jsonString(args['queueId']),
            before: args['before'] as String?);
      case 'playCollection':
        await _as<LibraryClient>('Browsing')
            .playCollection(jsonString(args['id']));
      default:
        throw const _Refused(404, 'The host is too old for that.');
    }
  }

  // --- shared state ---

  Future<HostSnapshot> snapshot() {
    final cached = _snapshot;
    if (cached != null && _clock().difference(_snapshotAt) < _snapshotAge) {
      return cached;
    }
    _snapshotAt = _clock();
    final fresh = _snapshot = _read();
    // A failure is reported once, not cached for the next caller.
    fresh.then((_) {}, onError: (Object _) {
      if (identical(_snapshot, fresh)) _snapshot = null;
    });
    return fresh;
  }

  Future<HostSnapshot> _read() async {
    var now = await _connected.nowPlaying();
    if (now != null && now.volumePercent == null && systemVolume != null) {
      now = now.withVolume(await systemVolume!.read());
    }
    return HostSnapshot(now: now, outputDelayMs: _outputDelayMs());
  }

  /// Covers embedded in the Music app's data are large; hand out a short link
  /// instead of sending them with every poll.
  String? _shareArt(String? source) {
    if (source == null || !source.startsWith('data:')) return source;
    if (source != _artSource) {
      final data = Uri.parse(source).data;
      if (data == null || !data.mimeType.startsWith('image/')) return null;
      _artSource = source;
      _artBytes = data.contentAsBytes();
      _artType = data.mimeType;
      _artRevision = _random.nextInt(1 << 32);
    }
    return '$artPath$_artRevision';
  }

  void _art(HttpRequest request) {
    if (_artBytes == null || request.uri.path != '$artPath$_artRevision') {
      throw const _Refused(404, 'Not found.');
    }
    request.response.headers.contentType = ContentType.parse(_artType!);
    request.response.add(_artBytes!);
  }

  /// Lyrics for the web page; joined apps load their own.
  Future<Object?> _lyricsJson() async {
    final now = (await snapshot()).now;
    if (now == null) return {'id': null, 'lines': const <Object>[]};
    if (_lyricsFor != now.id) {
      _lyricsFor = now.id;
      _lyrics = _fetchLyrics(now);
    }
    final options = await _lyrics!;
    return {
      'id': now.id,
      'lines': [
        for (final l in options.firstOrNull?.lines ?? const <LyricLine>[])
          {'ms': l.ms, 'text': l.text}
      ]
    };
  }

  @override
  void dispose() {
    unawaited(_stop());
    _disposed = true;
    super.dispose();
  }
}
