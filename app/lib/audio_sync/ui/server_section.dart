/// Presents connection health and explicit audio-server management actions.
library;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../audio_sync.dart';
import 'devices_controller.dart';
import 'section_widgets.dart';
import 'server_form.dart';

class ServerSection extends StatelessWidget {
  const ServerSection({super.key, required this.controller});
  final DevicesController controller;

  Future<void> _edit(BuildContext context) => showDialog<void>(
      context: context, builder: (_) => ServerForm(controller: controller));

  @override
  Widget build(BuildContext context) {
    final backend = controller.backend;
    final configuration = backend.configuration;
    final state = backend.session.state;
    final connecting = state.phase == SnapcastConnectionPhase.connecting ||
        state.phase == SnapcastConnectionPhase.reconnecting;
    final status = switch (state.phase) {
      SnapcastConnectionPhase.ready => 'Connected',
      SnapcastConnectionPhase.connecting => 'Connecting…',
      SnapcastConnectionPhase.reconnecting => 'Reconnecting…',
      _ => 'Disconnected',
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      DevicesHeading('Audio server',
          detail: configuration?.endpoint.controlUri.authority ??
              'Connect once to see your rooms and speakers.',
          action: IconButton(
              tooltip: configuration == null ? 'Add server' : 'Edit server',
              onPressed: controller.busy ? null : () => _edit(context),
              icon: Icon(
                  configuration == null ? Icons.add : Icons.edit_outlined))),
      if (configuration == null) ...[
        const Text(
            'The server and speakers keep running when you close Lyricsflow.',
            style: devicesMutedText),
        const SizedBox(height: 12),
        FilledButton.icon(
            onPressed: controller.busy ? null : () => _edit(context),
            icon: const Icon(Icons.dns_outlined),
            label: const Text('Connect audio server')),
      ] else ...[
        Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(status,
                  style: TextStyle(
                      color:
                          state.isFresh ? devicesActiveColor : Colors.white60)),
              if (state.isFresh || connecting)
                TextButton(
                    onPressed: controller.busy
                        ? null
                        : () => controller.run(backend.disconnect),
                    child: const Text('Disconnect'))
              else
                FilledButton(
                    onPressed: controller.busy
                        ? null
                        : () => controller.run(backend.connect),
                    child: const Text('Reconnect')),
              TextButton.icon(
                  onPressed: controller.busy
                      ? null
                      : () => controller.run(() async {
                            if (!await launchUrl(configuration.endpoint.webUri,
                                mode: LaunchMode.externalApplication)) {
                              throw const AudioSyncFailure(
                                  AudioSyncFailureKind.connection,
                                  'Could not open Snapweb. Check the saved web address.');
                            }
                          }),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Open Snapweb')),
              TextButton(
                  onPressed: controller.busy
                      ? null
                      : () => controller.run(backend.forgetServer),
                  child: const Text('Forget server')),
            ]),
        Text(
            configuration.autoConnect
                ? 'Reconnects when Lyricsflow opens.'
                : 'Automatic connection is off.',
            style: devicesMutedText),
      ],
      if (state.failure != null)
        DevicesNotice(state.failure!.message, error: true),
      if (!state.isFresh && state.snapshot != null)
        const DevicesNotice(
            'Showing the last known rooms. Controls return when the server reconnects.'),
      const SizedBox(height: 16),
      const Divider(color: Colors.white12),
    ]);
  }
}
