/// Identifies a Snapcast control server and its independently configured web UI.
library;

import 'failures.dart';
import 'json_values.dart';

class SnapcastEndpoint {
  static const defaultControlPort = 1705;
  static const defaultWebPort = 1780;
  static const maximumPort = 65535;

  factory SnapcastEndpoint(
      {required String host,
      int controlPort = defaultControlPort,
      Uri? webUri}) {
    final value = host.trim();
    final parsed = Uri.tryParse('tcp://$value');
    if (value.isEmpty ||
        parsed == null ||
        parsed.host.isEmpty ||
        parsed.hasPort ||
        parsed.userInfo.isNotEmpty ||
        parsed.path.isNotEmpty ||
        parsed.hasQuery ||
        parsed.hasFragment ||
        RegExp(r'\s').hasMatch(value) ||
        controlPort < 1 ||
        controlPort > maximumPort) {
      throw const AudioSyncFailure(AudioSyncFailureKind.configuration,
          'Enter a hostname or IP address and a valid control port.');
    }
    final web =
        webUri ?? Uri(scheme: 'http', host: parsed.host, port: defaultWebPort);
    if (!['http', 'https'].contains(web.scheme) ||
        web.host.isEmpty ||
        web.userInfo.isNotEmpty ||
        web.hasQuery ||
        web.hasFragment ||
        web.port < 1 ||
        web.port > maximumPort) {
      throw const AudioSyncFailure(AudioSyncFailureKind.configuration,
          'Snapweb requires an HTTP or HTTPS address without credentials.');
    }
    return SnapcastEndpoint._(parsed.host, controlPort, web);
  }

  const SnapcastEndpoint._(this.host, this.controlPort, this.webUri);
  final String host;
  final int controlPort;
  final Uri webUri;

  factory SnapcastEndpoint.parse(String address, {Uri? webUri}) {
    final text = address.trim();
    final uri = Uri.tryParse(text.contains('://') ? text : 'tcp://$text');
    if (uri == null ||
        uri.scheme != 'tcp' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.path.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const AudioSyncFailure(AudioSyncFailureKind.configuration,
          'Use a hostname or IP address, optionally followed by :1705.');
    }
    return SnapcastEndpoint(
        host: uri.host.contains(':') ? '[${uri.host}]' : uri.host,
        controlPort: uri.hasPort ? uri.port : defaultControlPort,
        webUri: webUri);
  }

  factory SnapcastEndpoint.fromJson(Map<String, Object?> json) =>
      SnapcastEndpoint.parse(jsonString(json['control']),
          webUri: Uri.parse(jsonString(json['web'])));

  Uri get controlUri => Uri(scheme: 'tcp', host: host, port: controlPort);
  Map<String, Object?> toJson() =>
      {'control': controlUri.toString(), 'web': webUri.toString()};

  @override
  bool operator ==(Object other) =>
      other is SnapcastEndpoint &&
      other.controlUri == controlUri &&
      other.webUri == webUri;
  @override
  int get hashCode => Object.hash(controlUri, webUri);
}
