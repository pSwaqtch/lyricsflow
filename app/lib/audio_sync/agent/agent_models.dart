/// Typed view of a paired lyricsflowd agent and what it reports.
library;

import 'dart:convert';

import '../failures.dart';
import '../json_values.dart';

enum ServiceState { running, backoff, stopped }

class AgentService {
  const AgentService(
      {required this.name,
      required this.state,
      required this.restarts,
      this.lastError});
  final String name;
  final ServiceState state;
  final int restarts;
  final String? lastError;

  factory AgentService.fromJson(Map<String, Object?> json) => AgentService(
      name: jsonString(json['name']),
      state: ServiceState.values.byName(jsonString(json['state'])),
      restarts: jsonInt(json['restarts']),
      lastError: json['lastError'] as String?);
}

class AgentStatus {
  const AgentStatus(
      {required this.role,
      required this.host,
      required this.os,
      required this.services});
  final String role, host, os;
  final List<AgentService> services;

  bool get isHub => role == 'hub';

  factory AgentStatus.fromJson(Map<String, Object?> json) => AgentStatus(
          role: jsonString(json['role']),
          host: jsonString(json['host']),
          os: jsonString(json['os']),
          services: [
            for (final s in jsonList(json['services']))
              AgentService.fromJson(jsonObject(s))
          ]);
}

class AgentOutputs {
  const AgentOutputs({required this.current, required this.available});
  final String current;
  final List<String> available;

  factory AgentOutputs.fromJson(Map<String, Object?> json) => AgentOutputs(
      current: jsonString(json['current'], allowEmpty: true),
      available: [for (final n in jsonList(json['available'])) jsonString(n)]);
}

/// One device the user paired: where its agent listens and the token for it.
class PairedAgent {
  const PairedAgent(
      {required this.name, required this.url, required this.token});
  final String name, token;
  final Uri url;

  /// The URL is unique per device, so it doubles as the identity.
  String get id => url.toString();

  static const _prefix = 'lf1:';

  /// Reads the code printed by `lyricsflowd pair`.
  factory PairedAgent.fromCode(String code) {
    const bad = AudioSyncFailure(AudioSyncFailureKind.configuration,
        'That is not a pairing code. Run “lyricsflowd pair” on the device and paste its output.');
    final text = code.trim();
    if (!text.startsWith(_prefix)) throw bad;
    try {
      final json = jsonObject(jsonDecode(utf8.decode(base64Url
          .decode(base64Url.normalize(text.substring(_prefix.length))))));
      return PairedAgent._checked(
          name: jsonString(json['n']),
          url: jsonString(json['u']),
          token: jsonString(json['t']));
    } on FormatException {
      throw bad;
    }
  }

  factory PairedAgent._checked(
      {required String name, required String url, required String token}) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.path.isNotEmpty && uri.path != '/') {
      throw const FormatException('Bad agent address.');
    }
    return PairedAgent(
        name: name,
        url: Uri(scheme: uri.scheme, host: uri.host, port: uri.port),
        token: token);
  }

  factory PairedAgent.fromJson(Map<String, Object?> json) =>
      PairedAgent._checked(
          name: jsonString(json['name']),
          url: jsonString(json['url']),
          token: jsonString(json['token']));

  Map<String, Object?> toJson() =>
      {'name': name, 'url': url.toString(), 'token': token};
}
