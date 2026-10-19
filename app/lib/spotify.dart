/// Owns Spotify's PKCE session and authorized playback capabilities.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'token_store.dart';
import 'playback/models.dart';
import 'playback/music_client.dart';
import 'playback/spotify_device_api.dart';

export 'playback/models.dart' show NowPlaying, TrackSummary;

/// Pass with: flutter run --dart-define=SPOTIFY_CLIENT_ID=xxxx
const clientId = String.fromEnvironment('SPOTIFY_CLIENT_ID');
const _port = 8888;

/// Desktop: the browser redirects to a loopback server run by the app.
const redirectUri = 'http://127.0.0.1:$_port/callback';

/// Mobile: the browser hands the redirect straight back to the app (Android
/// intent filter / iOS ASWebAuthenticationSession). A loopback server is
/// unreliable there: the app sits in the background behind the browser, so
/// it may be paused or have no network when Spotify redirects.
/// Both redirect URIs must be registered in the Spotify dashboard.
const appRedirectUri = '$_appScheme://callback';
const _appScheme = 'lyricsflow';
final _appLinkLogin = Platform.isAndroid || Platform.isIOS;
const _scopes = 'user-read-currently-playing user-read-playback-state '
    'user-modify-playback-state user-read-recently-played '
    'user-library-read user-library-modify '
    'user-read-email user-read-private';
const _scopesKey = 'spotify_scopes';
const _tokenRequestTimeout = Duration(seconds: 10);
const _tokenExpiryMarginSeconds = 60;

class SpotifyAuthException extends MusicAuthException {
  SpotifyAuthException(super.message);
  @override
  String toString() => 'SpotifyAuthException: $message';
}

/// A login replaced by a newer one (or by logging out) before it finished.
class LoginCancelledException extends MusicLoginCancelledException {
  @override
  String toString() => 'login cancelled';
}

/// A playback command (play/pause/skip/seek) that Spotify refused.
class SpotifyControlException extends MusicControlException {
  SpotifyControlException(super.message);
  @override
  String toString() => message;
}

/// The signed-in user (`GET /v1/me`). Every field is optional: Development
/// Mode apps may get fewer fields since Spotify's Feb 2026 Web API changes,
/// and the UI hides whatever is missing.
class SpotifyProfile implements MusicAccount {
  SpotifyProfile.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String?,
        displayName = j['display_name'] as String?,
        email = j['email'] as String?,
        country = j['country'] as String?,
        product = j['product'] as String?,
        followers = (j['followers'] as Map?)?['total'] as int?,
        profileUrl = (j['external_urls'] as Map?)?['spotify'] as String?,
        imageUrl = _largestImage(j['images']);

  final String? id, displayName;
  @override
  final String? email, country, profileUrl, imageUrl;

  /// "premium", "free" or "open"; null if Spotify didn't say.
  final String? product;
  @override
  final int? followers;

  @override
  String get name => displayName ?? id ?? 'Spotify user';

  /// Playback control (play/pause/seek/volume/skip) needs Premium. Unknown
  /// plan counts as allowed: Spotify itself reports the error then.
  @override
  bool get canControlPlayback => product == null || product == 'premium';

  @override
  String? get planLabel => switch (product) {
        'premium' => 'Premium',
        null => null,
        _ => 'Free',
      };

  static String? _largestImage(Object? images) {
    if (images is! List || images.isEmpty) return null;
    final first = images.first;
    return first is Map ? first['url'] as String? : null;
  }
}

/// Spotify Web API client using Authorization Code + PKCE with a loopback
/// redirect, so no client secret is needed.
class SpotifyClient
    implements
        MusicClient,
        QueueClient,
        FavoritesClient,
        VolumeClient,
        CancelableConnection {
  @override
  MusicSource get source => MusicSource.spotify;
  @override
  bool get isConfigured => clientId.isNotEmpty;
  @override
  String? get unavailableReason => isConfigured
      ? null
      : 'Set SPOTIFY_CLIENT_ID in .env.local or pass --dart-define=SPOTIFY_CLIENT_ID=<id>.';
  SpotifyClient({TokenStore? tokens}) : _tokens = tokens ?? TokenStore();

  /// Refresh token persistence (OS secure store).
  final TokenStore _tokens;
  int _accountRevision = 0;
  Future<String>? _refreshingToken;
  Future<void>? _tokenWrite;

  /// Shares the existing PKCE session; device management never owns credentials.
  late final devices = SpotifyDeviceApi(
      accessToken: _token, sessionRevision: () => _accountRevision);
  String? _access, _refresh;
  DateTime _expiry = DateTime(0);

  /// Restores the saved login. Returns false (forcing a fresh login) when none
  /// is saved or it was granted for an older set of scopes.
  @override
  Future<bool> restore() async {
    final revision = _accountRevision;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_scopesKey) != _scopes) return false;
    final refresh = await _tokens.read();
    if (revision != _accountRevision) throw LoginCancelledException();
    _refresh = refresh;
    return _refresh != null;
  }

  @override
  Future<void> logout() async {
    _accountRevision++;
    _access = _refresh = null;
    _refreshingToken = null;
    _expiry = DateTime(0);
    await _cancelLogin();
    try {
      // Finish an already-started secure-store write before deleting the session.
      await _tokenWrite;
    } finally {
      await _tokens.delete();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_scopesKey);
    }
  }

  /// Loopback server of a login still waiting for the browser.
  HttpServer? _loginServer;

  /// Abandons a pending login (frees the port; its [login] call throws).
  Future<void> _cancelLogin() async {
    final s = _loginServer;
    _loginServer = null;
    await s?.close(force: true);
  }

  @override
  bool get canCancelLogin => !_appLinkLogin;

  @override
  Future<void> cancelLogin() => _cancelLogin();

  /// Runs the PKCE login in the browser. [chooseAccount] makes Spotify ask
  /// which account to use instead of silently reusing the browser session
  /// (for "switch account" / after logging out). Starting a new login
  /// cancels one that is still waiting.
  @override
  Future<void> login({bool chooseAccount = false}) async {
    _accountRevision++;
    _access = _refresh = null;
    _refreshingToken = null;
    await _cancelLogin();
    await _tokenWrite;
    final verifier = _randomString(64);
    final challenge =
        base64UrlEncode(sha256.convert(utf8.encode(verifier)).bytes)
            .replaceAll('=', '');
    final state = _randomString(16);
    Uri authorizeUrl(String redirect) =>
        Uri.https('accounts.spotify.com', '/authorize', {
          'client_id': clientId,
          'response_type': 'code',
          'redirect_uri': redirect,
          'code_challenge_method': 'S256',
          'code_challenge': challenge,
          'state': state,
          'scope': _scopes,
          if (chooseAccount) 'show_dialog': 'true',
        });

    if (_appLinkLogin) {
      final String callback;
      try {
        callback = await FlutterWebAuth2.authenticate(
          url: authorizeUrl(appRedirectUri).toString(),
          callbackUrlScheme: _appScheme,
        );
      } on PlatformException catch (e) {
        // The user closed the login tab.
        if (e.code == 'CANCELED') throw LoginCancelledException();
        rethrow;
      }
      // Back in the foreground here, so the token request has network.
      return _finishLogin(
          Uri.parse(callback).queryParameters, state, verifier, appRedirectUri);
    }

    final HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
    } on SocketException catch (e) {
      throw SpotifyAuthException('could not open local port $_port for the '
          'login (${e.osError?.message ?? e.message})');
    }
    _loginServer = server;
    try {
      await launchUrl(authorizeUrl(redirectUri),
          mode: LaunchMode.externalApplication);

      await for (final req in server) {
        if (req.uri.path != '/callback') {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          continue;
        }
        final q = req.uri.queryParameters;
        final ok = q['code'] != null && q['state'] == state;
        req.response.headers.contentType = ContentType.html;
        req.response.write(
            '<body style="background:#000;color:#fff;font-family:sans-serif">'
            '${ok ? 'Connected. You can close this tab.' : 'Login failed.'}</body>');
        await req.response.close();
        await _finishLogin(q, state, verifier, redirectUri);
        return;
      }
      // The server was closed before the browser came back.
      throw LoginCancelledException();
    } finally {
      if (identical(_loginServer, server)) _loginServer = null;
      await server.close(force: true);
    }
  }

  /// Checks the redirect's query ([state] must match) and swaps the code for
  /// tokens. Network errors are retried briefly: the phone may be switching
  /// networks just as the browser hands back, and the code stays valid as
  /// long as the request never reached Spotify.
  Future<void> _finishLogin(Map<String, String> query, String state,
      String verifier, String redirect) async {
    final code = query['code'];
    if (code == null || query['state'] != state) {
      throw SpotifyAuthException(query['error'] ?? 'state mismatch');
    }
    for (var attempt = 1;; attempt++) {
      try {
        await _tokenRequest({
          'grant_type': 'authorization_code',
          'code': code,
          'redirect_uri': redirect,
          'code_verifier': verifier,
        });
        break;
      } on Exception catch (e) {
        final network = e is SocketException || e is http.ClientException;
        if (!network || attempt == 3) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt));
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_scopesKey, _scopes);
  }

  /// The signed-in user's profile.
  @override
  Future<SpotifyProfile?> profile() async {
    final j = await _getJson('/v1/me');
    return j == null ? null : SpotifyProfile.fromJson(j);
  }

  Future<void> _tokenRequest(Map<String, String> body) async {
    final revision = _accountRevision;
    final res = await http.post(
      Uri.https('accounts.spotify.com', '/api/token'),
      body: {...body, 'client_id': clientId},
    ).timeout(_tokenRequestTimeout);
    if (revision != _accountRevision) throw LoginCancelledException();
    if (res.statusCode != 200) {
      throw SpotifyAuthException(
          'Spotify token request failed (HTTP ${res.statusCode}).');
    }
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    final access = j['access_token'] as String;
    final expiry = DateTime.now().add(Duration(
        seconds: (j['expires_in'] as int) - _tokenExpiryMarginSeconds));
    final refresh = j['refresh_token'] as String?;
    if (refresh != null) {
      final write = _tokens.write(refresh);
      _tokenWrite = write;
      try {
        await write;
      } finally {
        if (identical(_tokenWrite, write)) _tokenWrite = null;
      }
    }
    if (revision != _accountRevision) throw LoginCancelledException();
    _access = access;
    _expiry = expiry;
    if (refresh != null) _refresh = refresh;
  }

  Future<String> _token() async {
    if (_access != null && DateTime.now().isBefore(_expiry)) return _access!;
    if (_refresh == null) throw SpotifyAuthException('not logged in');
    if (_refreshingToken != null) return _refreshingToken!;
    final revision = _accountRevision;
    final operation = (() async {
      await _tokenRequest(
          {'grant_type': 'refresh_token', 'refresh_token': _refresh!});
      if (revision != _accountRevision) throw LoginCancelledException();
      return _access!;
    })();
    _refreshingToken = operation;
    try {
      return await operation;
    } finally {
      if (identical(_refreshingToken, operation)) _refreshingToken = null;
    }
  }

  /// Returns the current track, or null when nothing (or a non-track) is playing.
  @override
  Future<NowPlaying?> nowPlaying() async {
    final sent = Stopwatch()..start();
    // /me/player = currently-playing plus the device (for volume).
    final res = await http.get(
      Uri.https('api.spotify.com', '/v1/me/player'),
      headers: {'Authorization': 'Bearer ${await _token()}'},
    );
    if (res.statusCode == 204) return null;
    if (res.statusCode == 401) {
      _access = null; // force a refresh next poll
      return null;
    }
    if (res.statusCode != 200) {
      throw HttpException('player ${res.statusCode}');
    }

    final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final item = j['item'] as Map<String, dynamic>?;
    if (item == null || j['currently_playing_type'] != 'track') return null;
    final artists = (item['artists'] as List).cast<Map<String, dynamic>>();
    final album = item['album'] as Map<String, dynamic>?;
    final images = (album?['images'] as List?)?.cast<Map<String, dynamic>>();
    final device = j['device'] as Map<String, dynamic>?;

    return NowPlaying(
      volumePercent: device?['supports_volume'] == false
          ? null
          : device?['volume_percent'] as int?,
      id: item['id'] as String? ?? item['uri'] as String,
      title: item['name'] as String,
      artist: artists.isEmpty ? '' : artists.first['name'] as String,
      album: album?['name'] as String? ?? '',
      // Spotify lists images largest first; a mid-size one is plenty once blurred.
      artUrl: images == null || images.isEmpty
          ? null
          : images[images.length > 1 ? 1 : 0]['url'] as String,
      coverUrl: images == null || images.isEmpty
          ? null
          : images.first['url'] as String,
      durationMs: item['duration_ms'] as int,
      // Assume the server sampled progress halfway through the round trip.
      progressMs:
          (j['progress_ms'] as int? ?? 0) + sent.elapsedMilliseconds ~/ 2,
      isPlaying: j['is_playing'] as bool? ?? false,
      deviceId: device?['id'] as String?,
    );
  }

  // --- playback control (Spotify Premium only) ---

  @override
  Future<void> play() => _command('PUT', '/v1/me/player/play');
  @override
  Future<void> pause() => _command('PUT', '/v1/me/player/pause');
  @override
  Future<void> next() => _command('POST', '/v1/me/player/next');
  @override
  Future<void> previous() => _command('POST', '/v1/me/player/previous');
  @override
  Future<void> seek(int positionMs) => _command(
      'PUT', '/v1/me/player/seek', {'position_ms': '${max(0, positionMs)}'});
  @override
  Future<void> setVolume(int percent) => _command('PUT', '/v1/me/player/volume',
      {'volume_percent': '${percent.clamp(0, 100)}'});

  // --- Liked Songs ---

  // Spotify's Feb 2026 API change replaced /me/tracks{,/contains} with the
  // unified /me/library endpoints, which take Spotify URIs, not bare ids.
  static String _trackUri(String id) =>
      id.startsWith('spotify:') ? id : 'spotify:track:$id';

  /// Whether [trackId] is in the user's Liked Songs (null if unknown).
  @override
  Future<bool?> isLiked(String trackId) async {
    final res = await http.get(
      Uri.https('api.spotify.com', '/v1/me/library/contains',
          {'uris': _trackUri(trackId)}),
      headers: {'Authorization': 'Bearer ${await _token()}'},
    );
    if (res.statusCode != 200) {
      throw HttpException('library/contains ${res.statusCode}: ${res.body}');
    }
    final list = jsonDecode(res.body);
    return list is List && list.isNotEmpty ? list.first == true : null;
  }

  /// Adds [trackId] to Liked Songs, or removes it when [liked] is false.
  @override
  Future<void> setLiked(String trackId, bool liked) => _command(
      liked ? 'PUT' : 'DELETE', '/v1/me/library', {'uris': _trackUri(trackId)});

  // --- queue & history ---

  /// Tracks queued to play next (Spotify returns up to ~20).
  @override
  Future<List<TrackSummary>> queue() async {
    final j = await _getJson('/v1/me/player/queue');
    return [
      for (final t in (j?['queue'] as List? ?? const []))
        if (t is Map<String, dynamic> && t['type'] == 'track')
          TrackSummary.fromJson(t),
    ];
  }

  /// Recently played tracks, most recent first.
  @override
  Future<List<TrackSummary>> recentlyPlayed({int limit = 15}) async {
    final j =
        await _getJson('/v1/me/player/recently-played', {'limit': '$limit'});
    return [
      for (final it in (j?['items'] as List? ?? const []))
        if (it is Map<String, dynamic> && it['track'] is Map<String, dynamic>)
          TrackSummary.fromJson(
            it['track'] as Map<String, dynamic>,
            contextUri: _playableContext(it['context']),
          ),
    ];
  }

  /// Only albums and playlists accept "start at this track" offsets.
  static String? _playableContext(Object? ctx) {
    if (ctx is! Map) return null;
    final type = ctx['type'];
    return type == 'album' || type == 'playlist' ? ctx['uri'] as String? : null;
  }

  /// Plays [trackUri], inside [contextUri] (album/playlist) when given so
  /// playback carries on through it.
  @override
  Future<void> playTrack(String trackUri, {String? contextUri}) =>
      _command('PUT', '/v1/me/player/play', null, {
        if (contextUri != null) ...{
          'context_uri': contextUri,
          'offset': {'uri': trackUri},
        } else
          'uris': [trackUri],
      });

  /// Skips forward [count] tracks: the API can't jump into the middle of the
  /// queue, so this is how a queued song is reached without losing the rest.
  @override
  Future<void> skip(int count) async {
    for (var i = 0; i < count; i++) {
      await next();
    }
  }

  Future<Map<String, dynamic>?> _getJson(String path,
      [Map<String, String>? query]) async {
    final res = await http.get(Uri.https('api.spotify.com', path, query),
        headers: {'Authorization': 'Bearer ${await _token()}'});
    if (res.statusCode != 200) return null;
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  }

  Future<void> _command(String method, String path,
      [Map<String, String>? query, Map<String, Object>? body]) async {
    final req = http.Request(method, Uri.https('api.spotify.com', path, query))
      ..headers['Authorization'] = 'Bearer ${await _token()}';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final res = await http.Response.fromStream(await req.send());
    if (res.statusCode >= 200 && res.statusCode < 300) return;

    String? reason;
    try {
      final err = (jsonDecode(res.body) as Map)['error'] as Map?;
      reason = err?['reason'] as String? ?? err?['message'] as String?;
    } catch (_) {}
    throw SpotifyControlException(switch (res.statusCode) {
      403 when reason == 'PREMIUM_REQUIRED' =>
        'Playback control needs Spotify Premium.',
      403 => 'Spotify refused that (${reason ?? 'forbidden'}).',
      404 => 'No active Spotify device. Start playing in Spotify first.',
      401 => 'Spotify login expired. Reconnect.',
      _ =>
        'Spotify error ${res.statusCode}${reason == null ? '' : ': $reason'}',
    });
  }
}

String _randomString(int length) {
  const chars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  final rnd = Random.secure();
  return List.generate(length, (_) => chars[rnd.nextInt(chars.length)]).join();
}
