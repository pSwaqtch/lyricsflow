/// Lists Spotify Connect outputs and explicit audio-stream receiver bindings.
library;

import 'package:flutter/material.dart';
import '../audio_sync.dart';
import '../../playback/music_client.dart';
import 'devices_controller.dart';
import 'section_widgets.dart';

class SpotifyDevices extends StatelessWidget {
  const SpotifyDevices({super.key, required this.controller});
  final DevicesController controller;

  @override
  Widget build(BuildContext context) {
    final backend = controller.backend;
    final state = backend.spotify.state;
    final streams = backend.session.state.snapshot?.streams
            .where((stream) => stream.isSpotifyReceiver)
            .toList() ??
        const <SnapcastStream>[];
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const DevicesHeading('Spotify devices',
            detail: 'Move playback to a device on your Spotify account.'),
        const Text(
            'Playback transfer requires Spotify Premium. Start Spotify on a device if it is missing here.',
            style: devicesMutedText),
        if (!controller.spotifyConnected) ...[
          const SizedBox(height: 16),
          FilledButton.icon(
              onPressed: controller.busy ||
                      controller.sources.clients[MusicSource.spotify]
                              ?.isConfigured !=
                          true
                  ? null
                  : controller.connectSpotify,
              icon: const Icon(Icons.login),
              label: const Text('Connect Spotify')),
          const SizedBox(height: 8),
          Text(
              controller.sources.clients[MusicSource.spotify]
                      ?.unavailableReason ??
                  'This switches the lyrics source to Spotify.',
              style: devicesMutedText),
        ] else ...[
          if (state.failure != null)
            DevicesNotice(state.failure!.message, error: true),
          if (state.retryAt != null)
            Text(
                'Spotify request limit: retry after ${TimeOfDay.fromDateTime(state.retryAt!).format(context)}.',
                style: devicesMutedText),
          if (state.stale)
            const DevicesNotice(
                'Device information is not current. Refresh to confirm the active output.'),
          if (state.devices.isEmpty && !state.busy)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text(
                    'No devices found. Open Spotify or start your Snapcast Spotify receiver, then refresh.',
                    style: devicesMutedText)),
        ],
        const SizedBox(height: 12),
      ])),
      if (controller.spotifyConnected)
        SliverList.builder(
            itemCount: state.devices.length,
            itemBuilder: (context, index) {
              final device = state.devices[index];
              final active = !state.stale &&
                  device.id != null &&
                  state.playback?.device.id == device.id;
              return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(children: [
                    Icon(
                        device.type.toLowerCase() == 'computer'
                            ? Icons.computer
                            : Icons.speaker_outlined,
                        color: active ? devicesActiveColor : Colors.white54),
                    const SizedBox(width: 14),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text(device.name,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                              active
                                  ? (state.playback!.playing
                                      ? 'Active · Playing'
                                      : 'Active · Paused')
                                  : device.restricted
                                      ? '${device.type} · Control restricted'
                                      : device.type,
                              style: devicesMutedText),
                        ])),
                    const SizedBox(width: 8),
                    TextButton(
                        onPressed: controller.canUseSpotify &&
                                device.canTransfer &&
                                !active
                            ? () => controller.run(
                                () => backend.spotify.transfer(device.id!),
                                success:
                                    'Spotify output confirmed: ${device.name}.')
                            : null,
                        child: Text(active ? 'Active' : 'Use device')),
                  ]));
            }),
      SliverToBoxAdapter(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 16),
        const Divider(color: Colors.white12),
        const DevicesHeading('Room receivers',
            detail:
                'Pair each Spotify source on your audio server with its matching Spotify Connect device.'),
        const Text(
            'Choose the device advertised by that source. Pairing saves the connection; it does not move playback.',
            style: devicesMutedText),
        if (!backend.session.state.isFresh)
          const DevicesNotice(
              'Connect the audio server in Rooms to manage receiver pairing.')
        else if (streams.isEmpty)
          const DevicesNotice(
              'This server has no Spotify receiver source. Configure one in Snapweb.'),
      ])),
      SliverList.builder(
          itemCount: streams.length,
          itemBuilder: (context, index) =>
              _StreamBinding(stream: streams[index], controller: controller)),
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ]);
  }
}

class _StreamBinding extends StatelessWidget {
  const _StreamBinding({required this.stream, required this.controller});
  final SnapcastStream stream;
  final DevicesController controller;

  @override
  Widget build(BuildContext context) {
    final backend = controller.backend;
    final saved = backend.configuration?.spotifyRoutes[stream.id];
    final devices = controller.spotifyConnected
        ? backend.spotify.state.devices.where((d) => d.canTransfer).toList()
        : <PlaybackDevice>[];
    final savedAvailable = devices.any((d) => d.id == saved);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(stream.id,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            InputDecorator(
                decoration: const InputDecoration(
                    labelText: 'Spotify receiver',
                    border: OutlineInputBorder()),
                child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                  value: saved ?? '',
                  isExpanded: true,
                  isDense: true,
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('Not paired')),
                    if (saved != null && !savedAvailable)
                      DropdownMenuItem(
                          value: saved,
                          enabled: false,
                          child: const Text('Saved receiver · Unavailable')),
                    for (final device in devices)
                      DropdownMenuItem(
                          value: device.id,
                          child: Text('${device.name} · ${device.id}',
                              overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: controller.canEditRooms && controller.canUseSpotify
                      ? (value) {
                          if (value == null) return;
                          controller.run(
                              () => backend.bindSpotifyStream(
                                  stream.id, value.isEmpty ? null : value),
                              success: value.isEmpty
                                  ? 'Receiver pairing removed.'
                                  : 'Receiver pairing saved.');
                        }
                      : null,
                ))),
            if (saved != null && !savedAvailable)
              const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                      'Start the saved receiver or select its replacement after refreshing devices.',
                      style: devicesMutedText)),
          ],
        ));
  }
}
