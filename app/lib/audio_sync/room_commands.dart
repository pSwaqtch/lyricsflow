/// Applies absolute room settings serially and confirms writes against a fresh snapshot.
library;

import 'package:flutter/foundation.dart';
import 'failures.dart';
import 'models.dart';
import 'session.dart';

class SnapcastRoomCommands extends ChangeNotifier {
  SnapcastRoomCommands(
      {required SnapcastSession session, required AudioSyncLogger log})
      : _session = session,
        _log = log;
  final SnapcastSession _session;
  final AudioSyncLogger _log;
  String? _pending;
  AudioSyncFailure? _failure;
  bool _disposed = false;
  String? get pendingCommand => _pending;
  AudioSyncFailure? get failure => _failure;
  bool get busy => _pending != null;

  Future<SnapcastSnapshot> setVolume(String receiverId, int percent) {
    if (percent < SnapcastVolume.minimumPercent ||
        percent > SnapcastVolume.maximumPercent) {
      return Future.error(const AudioSyncFailure(
          AudioSyncFailureKind.configuration,
          'Receiver volume must be between 0 and 100%.'));
    }
    return _write('Client.SetVolume', (snapshot) {
      final receiver = _receiver(snapshot, receiverId);
      return {
        'id': receiver.id,
        'volume': {'percent': percent, 'muted': receiver.volume.muted}
      };
    }, (s) => s.receiver(receiverId)?.volume.percent == percent);
  }

  Future<SnapcastSnapshot> setMuted(String receiverId, bool muted) =>
      _write('Client.SetVolume', (snapshot) {
        final receiver = _receiver(snapshot, receiverId);
        return {
          'id': receiver.id,
          'volume': {'percent': receiver.volume.percent, 'muted': muted}
        };
      }, (s) => s.receiver(receiverId)?.volume.muted == muted);

  Future<SnapcastSnapshot> setLatency(String receiverId, int milliseconds) =>
      _write(
          'Client.SetLatency',
          (snapshot) => {
                'id': _receiver(snapshot, receiverId).id,
                'latency': milliseconds
              },
          (s) => s.receiver(receiverId)?.latencyMs == milliseconds);

  Future<SnapcastSnapshot> setGroupMuted(String groupId, bool muted) => _write(
      'Group.SetMute',
      (snapshot) => {'id': _group(snapshot, groupId).id, 'mute': muted},
      (s) => s.group(groupId)?.muted == muted);

  Future<SnapcastSnapshot> setGroupStream(String groupId, String streamId,
          {String? expectedStreamId}) =>
      _write('Group.SetStream', (snapshot) {
        final group = _group(snapshot, groupId);
        if (expectedStreamId != null &&
            group.streamId != expectedStreamId &&
            group.streamId != streamId) {
          throw const AudioSyncFailure(AudioSyncFailureKind.unconfirmed,
              'The room stream was changed elsewhere. Refresh before routing again.');
        }
        if (snapshot.stream(streamId) == null) {
          throw const AudioSyncFailure(AudioSyncFailureKind.configuration,
              'The selected stream is no longer available. Refresh the room list.');
        }
        return {'id': group.id, 'stream_id': streamId};
      }, (s) => s.group(groupId)?.streamId == streamId);

  SnapcastReceiver _receiver(SnapcastSnapshot snapshot, String id) {
    final receiver = snapshot.receiver(id);
    if (receiver == null || !receiver.connected) {
      throw const AudioSyncFailure(AudioSyncFailureKind.disconnected,
          'The selected receiver is offline or no longer available.');
    }
    return receiver;
  }

  SnapcastGroup _group(SnapcastSnapshot snapshot, String id) {
    final group = snapshot.group(id);
    if (group == null) {
      throw const AudioSyncFailure(AudioSyncFailureKind.configuration,
          'The selected room is no longer available. Refresh the room list.');
    }
    return group;
  }

  Future<SnapcastSnapshot> _write(
      String method,
      Map<String, Object?> Function(SnapcastSnapshot) parameters,
      bool Function(SnapcastSnapshot) confirmed) async {
    if (_disposed) throw disposedFailure;
    if (busy) {
      throw const AudioSyncFailure(AudioSyncFailureKind.busy,
          'Wait for the pending room change to finish.');
    }
    if (!_session.state.isFresh) throw disconnectedFailure;
    final revision = _session.revision;
    _pending = method;
    _failure = null;
    notifyListeners();
    try {
      final before = await _session.refresh(fresh: true);
      if (_disposed || revision != _session.revision) throw disconnectedFailure;
      final params = parameters(before);
      if (confirmed(before)) return before;
      await _session.call(method, params);
      final after = await _session.refresh(fresh: true);
      if (_disposed || revision != _session.revision || !confirmed(after)) {
        throw const AudioSyncFailure(AudioSyncFailureKind.unconfirmed,
            'The room changed before the command could be confirmed. Check its current state before retrying.');
      }
      _log('snapcast.command_confirmed',
          {'connection': revision, 'method': method});
      return after;
    } on Exception catch (error) {
      final failure = error is AudioSyncFailure
          ? error
          : const AudioSyncFailure(AudioSyncFailureKind.unconfirmed,
              'The room change could not be confirmed. Refresh before retrying.');
      _failure = failure;
      _log('snapcast.command_failed', {
        'connection': revision,
        'method': method,
        'reason': failure.kind.name
      });
      throw failure;
    } finally {
      _pending = null;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
