/// Persists paired agents. Tokens live in the OS secure store.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../json_values.dart';
import 'agent_models.dart';

abstract interface class AgentStore {
  Future<List<PairedAgent>> load();
  Future<void> save(List<PairedAgent> agents);
}

/// Like the Spotify [TokenStore]: secure storage first, preferences if the
/// secure store is unavailable so pairing keeps working.
class SecureAgentStore implements AgentStore {
  SecureAgentStore({FlutterSecureStorage? secure})
      : _secure = secure ??
            const FlutterSecureStorage(
                mOptions: MacOsOptions(usesDataProtectionKeychain: false));
  final FlutterSecureStorage _secure;
  static const _key = 'paired_agents';

  @override
  Future<List<PairedAgent>> load() async {
    String? data;
    try {
      data = await _secure.read(key: _key);
    } on Exception catch (e) {
      debugPrint('secure storage unavailable, using preferences: $e');
      data = (await SharedPreferences.getInstance()).getString(_key);
    }
    if (data == null) return [];
    try {
      return [
        for (final a in jsonList(jsonDecode(data)))
          PairedAgent.fromJson(jsonObject(a))
      ];
    } on FormatException {
      return []; // unreadable: the user pairs again
    }
  }

  @override
  Future<void> save(List<PairedAgent> agents) async {
    final data = jsonEncode([for (final a in agents) a.toJson()]);
    try {
      await _secure.write(key: _key, value: data);
    } on Exception catch (e) {
      debugPrint('secure storage unavailable, using preferences: $e');
      await (await SharedPreferences.getInstance()).setString(_key, data);
    }
  }
}
