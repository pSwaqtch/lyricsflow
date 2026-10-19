/// Shows authoritative room routing and confirms Spotify-to-room transfers.
library;

import 'package:flutter/material.dart';
import '../audio_sync.dart';
import 'devices_controller.dart';
import 'section_widgets.dart';

class RoomControls extends StatelessWidget {
  const RoomControls(
      {super.key,
      required this.group,
      required this.controller,
      required this.onPairReceiver});
  final SnapcastGroup group;
  final DevicesController controller;
  final VoidCallback onPairReceiver;

  @override
  Widget build(BuildContext context) {
    final backend = controller.backend;
    final streams =
        backend.session.state.snapshot?.streams ?? const <SnapcastStream>[];
    final selected = streams.where((s) => s.id == group.streamId).firstOrNull;
    final route = backend.routeForGroup(group.id);
    final online = group.receivers.where((r) => r.connected).length;
    final paired =
        backend.configuration?.spotifyRoutes.containsKey(group.streamId) ==
            true;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      DevicesHeading(group.displayName,
          detail:
              '$online of ${group.receivers.length} speakers online${group.muted ? ' · Room muted' : ''}',
          action: IconButton(
              tooltip: group.muted ? 'Unmute room' : 'Mute room',
              onPressed: controller.canEditRooms
                  ? () => controller.run(() async {
                        await backend.rooms
                            .setGroupMuted(group.id, !group.muted);
                      })
                  : null,
              icon: Icon(group.muted
                  ? Icons.volume_off_outlined
                  : Icons.volume_up_outlined))),
      InputDecorator(
          decoration: const InputDecoration(
              labelText: 'Room source', border: OutlineInputBorder()),
          child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
            value: selected?.id,
            isExpanded: true,
            isDense: true,
            hint: const Text('Choose a stream'),
            items: [
              for (final stream in streams)
                DropdownMenuItem(
                    value: stream.id,
                    child: Text('${stream.id} · ${stream.status.name}',
                        overflow: TextOverflow.ellipsis))
            ],
            onChanged: controller.canEditRooms
                ? (value) async {
                    if (value == null) return;
                    await controller.run(() async {
                      await backend.rooms.setGroupStream(group.id, value);
                    });
                  }
                : null,
          ))),
      if (selected == null)
        DevicesNotice('The previous source “${group.streamId}” is unavailable.',
            error: true),
      if (selected?.isSpotifyReceiver == true) ...[
        const SizedBox(height: 10),
        Text(_routeLabel(route, controller.spotifyConnected),
            style: devicesMutedText),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (!paired)
            TextButton.icon(
                onPressed: onPairReceiver,
                icon: const Icon(Icons.link),
                label: const Text('Pair Spotify receiver'))
          else
            FilledButton.tonalIcon(
                onPressed: controller.canEditRooms &&
                        controller.canUseSpotify &&
                        online > 0
                    ? () => controller.run(
                        () => backend.transferToRoom(
                            groupId: group.id,
                            streamId: group.streamId,
                            resume: true),
                        success:
                            'Spotify routing confirmed for ${group.displayName}.${group.muted ? ' The room is still muted.' : ''}')
                    : null,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Play Spotify here')),
        ]),
      ],
      if (group.receivers.isEmpty)
        const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('No speakers in this room. Manage groups in Snapweb.',
                style: devicesMutedText)),
    ]);
  }

  String _routeLabel(GroupPlaybackRoute route, bool spotifyConnected) {
    if (!spotifyConnected) {
      return 'Connect Spotify in the Spotify devices tab to route music here.';
    }
    return switch (route.status) {
      PlaybackRouteStatus.matched => route.playing
          ? 'Spotify is routed here${group.muted ? ' · Room muted' : ''}.'
          : 'Spotify is routed here · Paused.',
      PlaybackRouteStatus.differentDevice =>
        'Spotify is playing on another device.',
      PlaybackRouteStatus.unboundStream =>
        'Pair this source with its Spotify Connect receiver.',
      PlaybackRouteStatus.spotifyUnknown =>
        'Spotify playback has not been confirmed. Refresh devices.',
      PlaybackRouteStatus.serverDisconnected => 'Waiting for the audio server.',
      _ => 'Room routing is unavailable.',
    };
  }
}
