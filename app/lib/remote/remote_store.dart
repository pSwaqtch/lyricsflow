/// Persists both sides of a pairing: the host a device joined (with its token)
/// and, on the host, who may connect (token hashes only).
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio_sync/json_values.dart';
import 'protocol.dart';

abstract interface class JoinedHostStore {
  Future<PairedHost?> load();
  Future<void> save(PairedHost? host);
}

/// Secure storage first; preferences if it is unavailable, like the other
/// saved logins.
class SecureJoinedHostStore implements JoinedHostStore {
  static const _key = 'joined_host';
  static const _secure = FlutterSecureStorage(
      mOptions: MacOsOptions(usesDataProtectionKeychain: false));

  @override
  Future<PairedHost?> load() async {
    String? data;
    try {
      data = await _secure.read(key: _key);
    } on Exception catch (e) {
      debugPrint('secure storage unavailable, using preferences: $e');
    }
    data ??= (await SharedPreferences.getInstance()).getString(_key);
    if (data == null) return null;
    try {
      return PairedHost.fromJson(jsonObject(jsonDecode(data)));
    } on FormatException {
      return null; // unreadable: the user pairs again
    }
  }

  @override
  Future<void> save(PairedHost? host) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      if (host == null) {
        await _secure.delete(key: _key);
      } else {
        await _secure.write(key: _key, value: jsonEncode(host.toJson()));
      }
      await prefs.remove(_key);
    } on Exception catch (e) {
      debugPrint('secure storage unavailable, using preferences: $e');
      host == null
          ? await prefs.remove(_key)
          : await prefs.setString(_key, jsonEncode(host.toJson()));
    }
  }
}

/// A device allowed to control this host.
class AllowedDevice {
  const AllowedDevice(
      {required this.name, required this.tokenHash, required this.pairedAt});
  factory AllowedDevice.fromJson(Map<String, Object?> json) => AllowedDevice(
      name: jsonString(json['name']),
      tokenHash: jsonString(json['tokenHash']),
      pairedAt: DateTime.parse(jsonString(json['pairedAt'])));
  final String name, tokenHash;
  final DateTime pairedAt;
  Map<String, Object?> toJson() => {
        'name': name,
        'tokenHash': tokenHash,
        'pairedAt': pairedAt.toIso8601String()
      };
}

class HostSettings {
  const HostSettings(
      {required this.id, this.enabled = false, this.devices = const []});
  final String id;
  final bool enabled;
  final List<AllowedDevice> devices;

  static const _key = 'remote_host';

  static Future<HostSettings> load(String Function() newId) async {
    final data = (await SharedPreferences.getInstance()).getString(_key);
    if (data != null) {
      try {
        final json = jsonObject(jsonDecode(data));
        return HostSettings(
            id: jsonString(json['id']),
            enabled: jsonBool(json['enabled']),
            devices: [
              for (final d in jsonList(json['devices']))
                AllowedDevice.fromJson(jsonObject(d))
            ]);
      } on FormatException {
        // Unreadable: start over; devices pair again.
      }
    }
    return HostSettings(id: newId());
  }

  Future<void> save() async =>
      (await SharedPreferences.getInstance()).setString(
          _key,
          jsonEncode({
            'id': id,
            'enabled': enabled,
            'devices': [for (final d in devices) d.toJson()]
          }));

  HostSettings copyWith({bool? enabled, List<AllowedDevice>? devices}) =>
      HostSettings(
          id: id,
          enabled: enabled ?? this.enabled,
          devices: devices ?? this.devices);
}
