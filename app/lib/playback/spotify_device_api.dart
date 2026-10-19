/// Uses the existing Spotify authorization for bounded device API requests without token logging.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'devices.dart';
import 'music_client.dart';

class SpotifyDeviceApi implements PlaybackDeviceClient {
  SpotifyDeviceApi(
      {required Future<String> Function() accessToken,
      required int Function() sessionRevision,
      http.Client Function()? httpClient,
      this.requestTimeout = const Duration(seconds: 10)})
      : _accessToken = accessToken,
        _revision = sessionRevision,
        _httpClient = httpClient ?? http.Client.new {
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError.value(requestTimeout, 'requestTimeout');
    }
  }
  final Future<String> Function() _accessToken;
  final int Function() _revision;
  final http.Client Function() _httpClient;
  final Duration requestTimeout;
  @override
  int get sessionRevision => _revision();

  @override
  Future<List<PlaybackDevice>> devices() async {
    final response = await _request('GET', '/v1/me/player/devices');
    try {
      final json = _object(jsonDecode(utf8.decode(response.bodyBytes)));
      final devices = json['devices'];
      if (devices is! List) throw const FormatException('Missing device list.');
      return List.unmodifiable(
          devices.map((value) => PlaybackDevice.fromJson(_object(value))));
    } on FormatException {
      throw _invalidResponse;
    }
  }

  @override
  Future<DevicePlayback?> currentPlayback() async {
    final response = await _request('GET', '/v1/me/player');
    if (response.statusCode == HttpStatus.noContent) return null;
    try {
      final json = _object(jsonDecode(utf8.decode(response.bodyBytes)));
      if (json['is_playing'] is! bool) {
        throw const FormatException('Missing playback state.');
      }
      return DevicePlayback(
          device: PlaybackDevice.fromJson(_object(json['device'])),
          playing: json['is_playing'] as bool);
    } on FormatException {
      throw _invalidResponse;
    }
  }

  @override
  Future<void> transferPlayback(String deviceId, {bool resume = false}) async {
    if (deviceId.trim().isEmpty) {
      throw const PlaybackDeviceFailure(DeviceFailureKind.unavailable,
          'Select a Spotify device before transferring playback.');
    }
    await _request('PUT', '/v1/me/player', body: {
      'device_ids': [deviceId],
      'play': resume
    });
  }

  Future<http.Response> _request(String method, String path,
      {Map<String, Object?>? body}) async {
    final revision = sessionRevision;
    final client = _httpClient();
    Future<http.Response> send() async {
      final token = await _accessToken();
      _checkSession(revision);
      final request = http.Request(method, Uri.https('api.spotify.com', path))
        ..headers['Authorization'] = 'Bearer $token';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final response =
          await http.Response.fromStream(await client.send(request));
      _checkSession(revision);
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.noContent) {
        throw _responseFailure(response);
      }
      return response;
    }

    try {
      return await send().timeout(requestTimeout);
    } on TimeoutException {
      throw const PlaybackDeviceFailure(DeviceFailureKind.timeout,
          'Spotify did not confirm the request. Refresh the active device before retrying.');
    } on MusicAuthException {
      throw const PlaybackDeviceFailure(DeviceFailureKind.authentication,
          'Connect Spotify again to manage playback devices.');
    } on MusicLoginCancelledException {
      throw const PlaybackDeviceFailure(DeviceFailureKind.sessionChanged,
          'The Spotify account changed. Refresh its devices.');
    } on SocketException {
      throw const PlaybackDeviceFailure(DeviceFailureKind.network,
          'Spotify is unreachable. Check the network and refresh devices.');
    } on http.ClientException {
      throw const PlaybackDeviceFailure(DeviceFailureKind.network,
          'The Spotify connection was interrupted. Refresh devices before retrying.');
    } finally {
      client.close();
    }
  }

  void _checkSession(int revision) {
    if (revision != sessionRevision) {
      throw const PlaybackDeviceFailure(DeviceFailureKind.sessionChanged,
          'The Spotify account changed. Refresh its devices.');
    }
  }

  PlaybackDeviceFailure _responseFailure(http.Response response) {
    final status = response.statusCode;
    if (status == HttpStatus.unauthorized) {
      return const PlaybackDeviceFailure(DeviceFailureKind.authentication,
          'Spotify login expired. Reconnect Spotify.');
    }
    if (status == HttpStatus.forbidden) {
      // Different Spotify deployments use reason or message for this response.
      final premium = response.body.toUpperCase().contains('PREMIUM');
      return PlaybackDeviceFailure(
          premium ? DeviceFailureKind.premium : DeviceFailureKind.restricted,
          premium
              ? 'Transferring playback requires Spotify Premium.'
              : 'Spotify refused the transfer. Check account access and device restrictions.');
    }
    if (status == HttpStatus.notFound) {
      return const PlaybackDeviceFailure(DeviceFailureKind.unavailable,
          'The Spotify device is unavailable. Start its receiver and refresh devices.');
    }
    if (status == HttpStatus.tooManyRequests) {
      final seconds = int.tryParse(response.headers['retry-after'] ?? '');
      return PlaybackDeviceFailure(DeviceFailureKind.rateLimited,
          'Spotify is limiting requests. Wait before refreshing or transferring again.',
          retryAfter: seconds == null || seconds < 0
              ? null
              : Duration(seconds: seconds));
    }
    return PlaybackDeviceFailure(DeviceFailureKind.network,
        'Spotify returned HTTP $status. Refresh the active device before retrying.');
  }

  static Map<String, Object?> _object(Object? value) {
    if (value is! Map<String, Object?>) {
      throw const FormatException('Expected an object.');
    }
    return value;
  }

  static const _invalidResponse = PlaybackDeviceFailure(
      DeviceFailureKind.invalidResponse,
      'Spotify returned invalid device information. Refresh devices.');
}
