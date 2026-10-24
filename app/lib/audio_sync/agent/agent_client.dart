/// HTTP client for one lyricsflowd agent.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../failures.dart';
import '../json_values.dart';
import 'agent_models.dart';

enum ServiceAction { start, stop, restart }

class AgentClient {
  AgentClient(this.agent,
      {http.Client? client, this.timeout = const Duration(seconds: 5)})
      : _client = client ?? http.Client();

  final PairedAgent agent;
  final Duration timeout;
  final http.Client _client;

  Future<Map<String, Object?>> _call(String method, String path,
      [Object? body]) async {
    final request = http.Request(method, agent.url.replace(path: path))
      ..headers['Authorization'] = 'Bearer ${agent.token}';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(
          await _client.send(request).timeout(timeout));
    } on TimeoutException {
      throw AudioSyncFailure(AudioSyncFailureKind.timeout,
          '${agent.name} did not answer in time.');
    } on SocketException {
      throw _unreachable();
    } on http.ClientException {
      throw _unreachable();
    }
    Map<String, Object?> json;
    try {
      json = jsonObject(jsonDecode(response.body));
    } on FormatException {
      throw AudioSyncFailure(AudioSyncFailureKind.protocol,
          '${agent.name} sent a reply Lyricsflow could not read.');
    }
    if (response.statusCode == 401) {
      throw AudioSyncFailure(AudioSyncFailureKind.rejected,
          '${agent.name} refused the token. Pair it again.');
    }
    if (response.statusCode >= 400) {
      throw AudioSyncFailure(
          response.statusCode == 501
              ? AudioSyncFailureKind.configuration
              : AudioSyncFailureKind.rejected,
          (json['error'] as String?) ??
              'Request failed (${response.statusCode}).');
    }
    return json;
  }

  AudioSyncFailure _unreachable() => AudioSyncFailure(
      AudioSyncFailureKind.connection,
      'Can’t reach ${agent.name}. Is it on, with Tailscale connected?');

  /// Models validate their JSON; a bad shape is a protocol failure, not a crash.
  T _read<T>(T Function() parse) {
    try {
      return parse();
    } on FormatException {
      throw AudioSyncFailure(AudioSyncFailureKind.protocol,
          '${agent.name} sent a reply Lyricsflow could not read.');
    } on ArgumentError {
      throw AudioSyncFailure(AudioSyncFailureKind.protocol,
          '${agent.name} sent a reply Lyricsflow could not read.');
    }
  }

  Future<AgentStatus> status() async {
    final json = await _call('GET', '/v1/status');
    return _read(() => AgentStatus.fromJson(json));
  }

  Future<void> service(String name, ServiceAction action) =>
      _call('POST', '/v1/services/$name/${action.name}');

  /// Null when this device cannot switch its output.
  Future<AgentOutputs?> outputs() async {
    try {
      final json = await _call('GET', '/v1/outputs');
      return _read<AgentOutputs>(() => AgentOutputs.fromJson(json));
    } on AudioSyncFailure catch (e) {
      if (e.kind == AudioSyncFailureKind.configuration) return null;
      rethrow;
    }
  }

  Future<AgentOutputs> setOutput(String name) async =>
      AgentOutputs.fromJson(await _call('POST', '/v1/output', {'name': name}));

  void close() => _client.close();
}
