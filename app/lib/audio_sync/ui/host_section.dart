/// This computer's audio services: health, start/stop, autostart, output, logs.
library;

import 'package:flutter/material.dart';
import '../audio_sync.dart';
import '../host/host_controller.dart';
import '../host/host_models.dart';
import 'section_widgets.dart';

class HostSection extends StatefulWidget {
  const HostSection({super.key, required this.host, required this.snapshot});
  final HostController host;

  /// For whether this computer's receiver is connected to the server.
  final SnapcastSnapshot? snapshot;

  @override
  State<HostSection> createState() => _HostSectionState();
}

class _HostSectionState extends State<HostSection> {
  String? _speakers;

  HostController get _host => widget.host;

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                title: Text(title),
                content: Text(body),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(action)),
                ],
              )) ??
      false;

  String _health(ComponentStatus? c) => switch (c?.health) {
        ServiceHealth.running =>
          'Running${c!.pid == null ? '' : ' · pid ${c.pid}'}',
        ServiceHealth.stopped => c!.detail ?? 'Stopped',
        ServiceHealth.disabled => 'Off at login · not loaded',
        ServiceHealth.notInstalled => 'Not installed',
        _ => 'Unknown',
      };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
        listenable: _host,
        builder: (context, _) {
          final status = _host.status;
          final caps = _host.capabilities;
          final busy = _host.busy;
          if (status == null) {
            return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()));
          }
          final server = status.of(HostComponent.server);
          final client = status.of(HostComponent.client);
          final connected = status.clientHostId == null
              ? null
              : widget.snapshot?.receiver(status.clientHostId!)?.connected;
          final speakers =
              status.outputDevices.where((d) => d != blackHoleOutput).toList();
          final chosen = _speakers ??
              (speakers.contains(status.outputDevice)
                  ? status.outputDevice
                  : speakers.firstOrNull);
          return ListView(children: [
            DevicesHeading('This computer',
                detail:
                    'Audio keeps playing when Lyricsflow closes; these controls manage the background services.',
                action: IconButton(
                    tooltip: 'Refresh status',
                    onPressed: busy ? null : _host.refresh,
                    icon: const Icon(Icons.refresh))),
            if (_host.message != null)
              DevicesNotice(_host.message!, error: _host.messageIsError),
            for (final hint in status.missingDependencies)
              DevicesNotice(hint, error: true),
            if (status.needsMigration && caps.migrate) ...[
              const DevicesNotice(
                  'The audio services still run from the standalone audio-sync checkout.'),
              FilledButton.tonalIcon(
                  onPressed: busy
                      ? null
                      : () async {
                          if (await _confirm(
                              'Move services to Lyricsflow?',
                              'Lyricsflow backs up the current service files, writes '
                                  'its own configuration in application data, restarts '
                                  'the services, and checks they come back. If they do '
                                  'not, the previous setup is restored.',
                              'Move')) {
                            await _host.run(_host.manager.migrate,
                                success:
                                    'Services now run from Lyricsflow’s configuration.');
                          }
                        },
                  icon: const Icon(Icons.drive_file_move_outline),
                  label: const Text('Move to Lyricsflow')),
            ],
            const SizedBox(height: 8),
            if (server != null)
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.dns_outlined),
                  title: const Text('Audio server'),
                  subtitle: Text(_health(server), style: devicesMutedText)),
            if (client != null)
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.speaker_outlined),
                  title: const Text('This computer’s speaker'),
                  subtitle: Text(
                      '${_health(client)}'
                      '${connected == null ? '' : connected ? ' · Connected to server' : ' · Not connected to server'}',
                      style: devicesMutedText)),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.tonalIcon(
                  onPressed: busy
                      ? null
                      : () => _host.run(_host.manager.start,
                          success: 'Audio services started.'),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Start')),
              OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () => _host.run(_host.manager.restart,
                          success: 'Audio services restarted.'),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Restart')),
              OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () async {
                          if (await _confirm(
                              'Stop audio?',
                              'Speakers on this computer stop until you start them '
                                  'again or log in next time.',
                              'Stop')) {
                            await _host.run(_host.manager.stop,
                                success: 'Audio services stopped.');
                          }
                        },
                  icon: const Icon(Icons.stop_rounded),
                  label: const Text('Stop')),
            ]),
            if (caps.autostart && status.autostart != null)
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Start at login'),
                  value: status.autostart!,
                  onChanged: busy
                      ? null
                      : (on) =>
                          _host.run(() => _host.manager.setAutostart(on))),
            if (caps.outputMode && status.mode != null) ...[
              const SizedBox(height: 8),
              const Text('What this computer sends',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SegmentedButton<OutputMode>(
                  segments: const [
                    ButtonSegment(
                        value: OutputMode.speakers,
                        label: Text('Spotify / AirPlay'),
                        icon: Icon(Icons.music_note_outlined)),
                    ButtonSegment(
                        value: OutputMode.systemCapture,
                        label: Text('All system audio'),
                        icon: Icon(Icons.surround_sound_outlined)),
                  ],
                  selected: {
                    status.mode!
                  },
                  onSelectionChanged: busy
                      ? null
                      : (value) => _host.run(
                          () => _host.manager
                              .setOutputMode(value.single, speakers: chosen),
                          success: value.single == OutputMode.systemCapture
                              ? 'Capturing system audio. This computer’s speaker is stopped to avoid feedback.'
                              : 'Playing through $chosen.')),
              const SizedBox(height: 8),
              if (status.mode == OutputMode.speakers && speakers.isNotEmpty)
                InputDecorator(
                    decoration: const InputDecoration(
                        labelText: 'Speakers', border: OutlineInputBorder()),
                    child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                            value: chosen,
                            isDense: true,
                            isExpanded: true,
                            items: [
                              for (final d in speakers)
                                DropdownMenuItem(value: d, child: Text(d))
                            ],
                            onChanged: busy
                                ? null
                                : (d) {
                                    setState(() => _speakers = d);
                                    _host.run(() => _host.manager.setOutputMode(
                                        OutputMode.speakers,
                                        speakers: d));
                                  }))),
              const Text(
                  'System capture routes macOS output into BlackHole and stops this computer’s speaker so it cannot feed back into the capture.',
                  style: devicesMutedText),
            ],
            if (caps.logs) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                if (server != null)
                  TextButton.icon(
                      onPressed: () => _host.run(
                          () => _host.manager.openLog(HostComponent.server)),
                      icon: const Icon(Icons.article_outlined),
                      label: const Text('Server log')),
                if (client != null)
                  TextButton.icon(
                      onPressed: () => _host.run(
                          () => _host.manager.openLog(HostComponent.client)),
                      icon: const Icon(Icons.article_outlined),
                      label: const Text('Speaker log')),
              ]),
            ],
            if (status.backupAvailable && caps.migrate)
              TextButton.icon(
                  onPressed: busy
                      ? null
                      : () async {
                          if (await _confirm(
                              'Restore the previous setup?',
                              'Puts back the service files saved before the last move '
                                  'to Lyricsflow and restarts them.',
                              'Restore')) {
                            await _host.run(_host.manager.rollback,
                                success: 'The previous setup was restored.');
                          }
                        },
                  icon: const Icon(Icons.settings_backup_restore),
                  label: const Text('Restore previous setup')),
            const SizedBox(height: 24),
          ]);
        });
  }
}
