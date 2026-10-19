/// Correlates bounded JSON-RPC requests and invalidates all pending work on connection loss.
library;

import 'dart:async';
import 'dart:convert';
import 'endpoint.dart';
import 'failures.dart';
import 'json_values.dart';
import 'transport.dart';

class SnapcastNotification {
  SnapcastNotification(this.method, Map<String, Object?> params)
      : params = Map.unmodifiable(params);
  final String method;
  final Map<String, Object?> params;
}

abstract interface class SnapcastRpc {
  bool get connected;
  Stream<SnapcastNotification> get notifications;
  Stream<AudioSyncFailure> get disconnections;
  Future<void> connect(SnapcastEndpoint endpoint);
  Future<Map<String, Object?>> request(String method,
      [Map<String, Object?> params = const {}]);
  Future<void> disconnect();
  Future<void> close();
}

class SnapcastRpcClient implements SnapcastRpc {
  SnapcastRpcClient(
      {required AudioSyncLogger log,
      SnapcastTransportFactory? transportFactory,
      this.requestTimeout = const Duration(seconds: 5)})
      : _log = log,
        _open = transportFactory ?? TcpSnapcastTransport.connect {
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError.value(requestTimeout, 'requestTimeout');
    }
  }
  static const maximumPendingRequests = 64;
  final AudioSyncLogger _log;
  final SnapcastTransportFactory _open;
  final Duration requestTimeout;
  final _notifications = StreamController<SnapcastNotification>.broadcast();
  final _disconnections = StreamController<AudioSyncFailure>.broadcast();
  final Map<int, _PendingRequest> _pending = {};
  SnapcastTransport? _transport;
  StreamSubscription<String>? _subscription;
  int _generation = 0, _nextId = 0;
  bool _opening = false, _closed = false;

  @override
  bool get connected => _transport != null;
  @override
  Stream<SnapcastNotification> get notifications => _notifications.stream;
  @override
  Stream<AudioSyncFailure> get disconnections => _disconnections.stream;

  @override
  Future<void> connect(SnapcastEndpoint endpoint) async {
    if (_closed) throw disposedFailure;
    if (_opening) {
      throw const AudioSyncFailure(AudioSyncFailureKind.busy,
          'An audio-server connection is already being opened.');
    }
    _opening = true;
    try {
      await disconnect();
      final generation = _generation;
      final transport = await _open(endpoint);
      if (_closed || generation != _generation) {
        await transport.close();
        throw disconnectedFailure;
      }
      _transport = transport;
      _subscription = transport.messages.listen((message) {
        if (generation == _generation) _receive(message);
      }, onError: (Object error) {
        if (generation != _generation) return;
        _drop(AudioSyncFailure(
            error is FormatException
                ? AudioSyncFailureKind.protocol
                : AudioSyncFailureKind.connection,
            error is FormatException
                ? 'The audio server sent an invalid message.'
                : 'The audio-server connection was interrupted.'));
      }, onDone: () {
        if (generation == _generation) _drop(disconnectedFailure);
      });
      _log('snapcast.connected', {'connection': generation});
    } finally {
      _opening = false;
    }
  }

  @override
  Future<Map<String, Object?>> request(String method,
      [Map<String, Object?> params = const {}]) async {
    if (_closed) throw disposedFailure;
    final transport = _transport;
    if (transport == null) throw disconnectedFailure;
    if (_pending.length >= maximumPendingRequests) {
      throw const AudioSyncFailure(AudioSyncFailureKind.busy,
          'Too many audio-server commands are pending. Try again shortly.');
    }
    final id = ++_nextId;
    final message = jsonEncode({
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      if (params.isNotEmpty) 'params': params
    });
    final pending = _PendingRequest();
    _pending[id] = pending;
    pending.timer = Timer(requestTimeout, () {
      _log('snapcast.timeout',
          {'connection': _generation, 'requestId': id, 'method': method});
      // A timed-out write may already have reached the server. Never replay it.
      _drop(const AudioSyncFailure(AudioSyncFailureKind.timeout,
          'The audio server did not confirm the request. Reconnecting to check its state.'));
    });
    try {
      transport.send(message);
    } on Exception {
      _drop(disconnectedFailure);
    }
    return pending.result.future;
  }

  void _receive(String message) {
    try {
      final json = jsonObject(jsonDecode(message));
      if (json['jsonrpc'] != '2.0') {
        throw const FormatException('Invalid RPC version.');
      }
      if (!json.containsKey('id')) {
        _notifications.add(SnapcastNotification(jsonString(json['method']),
            jsonObject(json['params'] ?? <String, Object?>{})));
        return;
      }
      final id = jsonInt(json['id']);
      final pending = _pending[id];
      if (pending == null) return;
      if (json.containsKey('error') == json.containsKey('result')) {
        throw const FormatException('Expected a result or an error.');
      }
      if (json.containsKey('error')) {
        final error = jsonObject(json['error']);
        final code = jsonInt(error['code']);
        jsonString(error['message']);
        _pending.remove(id);
        pending.timer?.cancel();
        pending.result.completeError(AudioSyncFailure(
            AudioSyncFailureKind.rejected,
            'The audio server rejected the command (RPC $code).',
            rpcCode: code));
        _log('snapcast.rejected',
            {'connection': _generation, 'requestId': id, 'code': code});
      } else {
        final result = jsonObject(json['result']);
        _pending.remove(id);
        pending.timer?.cancel();
        pending.result.complete(result);
      }
    } on FormatException {
      _drop(const AudioSyncFailure(AudioSyncFailureKind.protocol,
          'The audio server returned a malformed response.'));
    }
  }

  void _drop(AudioSyncFailure failure) {
    if (_transport == null) return;
    _generation++;
    final transport = _transport!;
    final subscription = _subscription;
    _transport = null;
    _subscription = null;
    _failPending(failure);
    _log('snapcast.disconnected',
        {'connection': _generation, 'reason': failure.kind.name});
    _disconnections.add(failure);
    unawaited(_release(subscription, transport));
  }

  void _failPending(AudioSyncFailure failure) {
    for (final pending in _pending.values) {
      pending.timer?.cancel();
      pending.result.completeError(failure);
    }
    _pending.clear();
  }

  Future<void> _release(StreamSubscription<String>? subscription,
      SnapcastTransport? transport) async {
    try {
      await transport?.close();
      await subscription?.cancel();
    } on Exception {
      _log('snapcast.close_failed', {'connection': _generation});
    }
  }

  @override
  Future<void> disconnect() async {
    _generation++;
    final transport = _transport;
    final subscription = _subscription;
    _transport = null;
    _subscription = null;
    _failPending(disconnectedFailure);
    await _release(subscription, transport);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await disconnect();
    await _notifications.close();
    await _disconnections.close();
  }
}

class _PendingRequest {
  final result = Completer<Map<String, Object?>>();
  Timer? timer;
}
