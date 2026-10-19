/// Typed failures and structured diagnostics for the room-control backend.
library;

enum AudioSyncFailureKind {
  configuration,
  disconnected,
  connection,
  timeout,
  protocol,
  rejected,
  busy,
  unconfirmed,
  persistence,
  disposed,
}

class AudioSyncFailure implements Exception {
  const AudioSyncFailure(this.kind, this.message, {this.rpcCode});
  final AudioSyncFailureKind kind;
  final String message;
  final int? rpcCode;
  @override
  String toString() => message;
}

typedef AudioSyncLogger = void Function(
    String event, Map<String, Object?> fields);

const disconnectedFailure = AudioSyncFailure(
    AudioSyncFailureKind.disconnected, 'The audio server is disconnected.');

const disposedFailure = AudioSyncFailure(
    AudioSyncFailureKind.disposed, 'The audio connection has been closed.');
