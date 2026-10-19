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
        if (paired) _ListeningOutput(group: group, controller: controller),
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

/// Lyrics follow this room's speakers once its audible delay is calibrated.
class _ListeningOutput extends StatefulWidget {
  const _ListeningOutput({required this.group, required this.controller});
  final SnapcastGroup group;
  final DevicesController controller;

  @override
  State<_ListeningOutput> createState() => _ListeningOutputState();
}

class _ListeningOutputState extends State<_ListeningOutput> {
  double? _dragging;

  AudioSyncBackend get _backend => widget.controller.backend;

  Future<void> _save(Future<void> Function() action) async {
    try {
      await action();
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group, calibration = _backend.calibration;
    final listening = calibration.listeningGroupId == group.id;
    final delay =
        _dragging ?? calibration.delayFor(group.streamId, group.id).toDouble();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('I listen in this room'),
          subtitle: const Text(
              'Lyrics wait for these speakers while Spotify plays here.',
              style: devicesMutedText),
          value: listening,
          onChanged: (on) =>
              _save(() => _backend.selectListeningGroup(on ? group.id : null))),
      if (listening) ...[
        Text('Speaker delay: ${delay.round()} ms', style: devicesMutedText),
        Slider(
            value: delay,
            max: ListeningCalibration.maximumDelayMs.toDouble(),
            divisions: ListeningCalibration.maximumDelayMs ~/ 10,
            label: '${delay.round()} ms',
            onChanged: (v) => setState(() => _dragging = v),
            onChangeEnd: (v) async {
              await _save(
                  () => _backend.setListeningDelay(group.id, v.round()));
              if (mounted) setState(() => _dragging = null);
            }),
        const Text(
            'Increase until a word lights up as you hear it. Measured per '
            'room and source; separate from the lyrics offset in Settings.',
            style: devicesMutedText),
      ],
    ]);
  }
}
