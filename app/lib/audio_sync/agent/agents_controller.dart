/// State of every paired device: reachability, services, and output.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../failures.dart';
import 'agent_client.dart';
import 'agent_models.dart';
import 'agent_store.dart';

class AgentEntry {
  AgentEntry(this.agent);
  final PairedAgent agent;
  AgentStatus? status;
  AgentOutputs? outputs;

  /// Set when the last refresh failed; the old [status] is kept but stale.
  String? error;
  bool busy = false;

  bool get online => error == null && status != null;
}

class AgentsController extends ChangeNotifier {
  AgentsController(
      {required AgentStore store,
      AgentClient Function(PairedAgent)? clientFor,
      this.pollEvery = const Duration(seconds: 5)})
      : _store = store,
        _clientFor = clientFor ?? AgentClient.new;

  final AgentStore _store;
  final AgentClient Function(PairedAgent) _clientFor;
  final Duration pollEvery;

  final List<AgentEntry> entries = [];
  String? message;
  bool messageIsError = false;
  Timer? _timer;
  bool _disposed = false;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _say(String? text, {bool error = false}) {
    message = text;
    messageIsError = error;
  }

  Future<void> load() async {
    entries
      ..clear()
      ..addAll((await _store.load()).map(AgentEntry.new));
    _changed();
    await refresh();
  }

  /// Polls while a screen shows the devices; call [stopPolling] when it closes.
  void startPolling() {
    _timer ??= Timer.periodic(pollEvery, (_) => refresh());
  }

  void stopPolling() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> refresh() => Future.wait(entries.map(_refreshOne));

  Future<void> _refreshOne(AgentEntry entry) async {
    final client = _clientFor(entry.agent);
    try {
      entry.status = await client.status();
      entry.error = null;
      try {
        entry.outputs = await client.outputs();
      } on AudioSyncFailure {
        // Output is optional; the device still counts as online.
      }
    } on AudioSyncFailure catch (e) {
      entry.error = e.message;
    } finally {
      client.close();
    }
    _changed();
  }

  Future<void> pair(String code) async {
    try {
      final agent = PairedAgent.fromCode(code);
      if (entries.any((e) => e.agent.id == agent.id)) {
        _say('${agent.name} is already paired.', error: true);
        _changed();
        return;
      }
      final entry = AgentEntry(agent);
      entries.add(entry);
      await _store.save([for (final e in entries) e.agent]);
      _say('Paired ${agent.name}.');
      _changed();
      await _refreshOne(entry);
    } on AudioSyncFailure catch (e) {
      _say(e.message, error: true);
      _changed();
    }
  }

  Future<void> remove(AgentEntry entry) async {
    entries.remove(entry);
    await _store.save([for (final e in entries) e.agent]);
    _say('Removed ${entry.agent.name}.');
    _changed();
  }

  Future<void> _act(AgentEntry entry, Future<void> Function(AgentClient) body,
      String done) async {
    if (entry.busy) return;
    entry.busy = true;
    _changed();
    final client = _clientFor(entry.agent);
    try {
      await body(client);
      _say(done);
    } on AudioSyncFailure catch (e) {
      _say(e.message, error: true);
    } finally {
      client.close();
      entry.busy = false;
    }
    await _refreshOne(entry);
  }

  Future<void> act(AgentEntry entry, String service, ServiceAction action) => _act(
      entry,
      (c) => c.service(service, action),
      '${action.name == 'stop' ? 'Stopped' : action.name == 'start' ? 'Started' : 'Restarted'} $service on ${entry.agent.name}.');

  Future<void> setOutput(AgentEntry entry, String name) => _act(entry,
      (c) => c.setOutput(name), '${entry.agent.name} now plays on $name.');

  @override
  void dispose() {
    _disposed = true;
    stopPolling();
    super.dispose();
  }
}
