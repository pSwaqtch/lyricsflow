/// Describes whether a room is routed to the observed Spotify device without assuming audibility.
library;

import '../playback/device_controller.dart';
import 'session.dart';
import 'settings_store.dart';

enum PlaybackRouteStatus {
  serverDisconnected,
  roomMissing,
  streamUnavailable,
  unboundStream,
  spotifyUnknown,
  differentDevice,
  matched,
}

class GroupPlaybackRoute {
  const GroupPlaybackRoute(
      {required this.groupId,
      required this.status,
      this.streamId,
      this.expectedDeviceId,
      this.activeDeviceId,
      this.playing = false,
      this.groupMuted = false,
      this.connectedReceivers = 0});
  final String groupId;
  final PlaybackRouteStatus status;
  final String? streamId, expectedDeviceId, activeDeviceId;
  final bool playing, groupMuted;
  final int connectedReceivers;
  bool get matchesSpotify => status == PlaybackRouteStatus.matched;

  factory GroupPlaybackRoute.resolve(
      {required String groupId,
      required SnapcastConnectionState server,
      required PlaybackDevicesState spotify,
      required AudioSyncConfiguration? configuration}) {
    if (!server.isFresh || configuration?.endpoint != server.endpoint) {
      return GroupPlaybackRoute(
          groupId: groupId, status: PlaybackRouteStatus.serverDisconnected);
    }
    final group = server.snapshot?.group(groupId);
    if (group == null) {
      return GroupPlaybackRoute(
          groupId: groupId, status: PlaybackRouteStatus.roomMissing);
    }
    if (server.snapshot?.stream(group.streamId)?.isSpotifyReceiver != true) {
      return GroupPlaybackRoute(
          groupId: groupId,
          streamId: group.streamId,
          status: PlaybackRouteStatus.streamUnavailable);
    }
    final expected = configuration?.spotifyRoutes[group.streamId];
    final active = spotify.playback?.device.id;
    final status = expected == null
        ? PlaybackRouteStatus.unboundStream
        : spotify.stale || active == null
            ? PlaybackRouteStatus.spotifyUnknown
            : active == expected
                ? PlaybackRouteStatus.matched
                : PlaybackRouteStatus.differentDevice;
    return GroupPlaybackRoute(
        groupId: groupId,
        status: status,
        streamId: group.streamId,
        expectedDeviceId: expected,
        activeDeviceId: active,
        playing:
            status == PlaybackRouteStatus.matched && spotify.playback!.playing,
        groupMuted: group.muted,
        connectedReceivers: group.receivers.where((r) => r.connected).length);
  }
}

enum RoomTransferStage { spotify, room, confirmation }

class RoomTransferFailure implements Exception {
  const RoomTransferFailure(
      {required this.stage,
      required this.spotifyConfirmed,
      required this.roomConfirmed,
      required this.cause});
  final RoomTransferStage stage;
  final bool spotifyConfirmed, roomConfirmed;
  final Exception cause;
  @override
  String toString() =>
      '${spotifyConfirmed ? 'Spotify moved to the receiver. ' : ''}'
      '${roomConfirmed ? 'The room stream changed. ' : ''}'
      'Routing was not fully confirmed: $cause';
}
