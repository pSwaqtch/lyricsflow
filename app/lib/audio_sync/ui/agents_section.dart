/// Paired devices: reachability, service control, and output switching.
library;

import 'package:flutter/material.dart';
import '../agent/agent_client.dart';
import '../agent/agent_models.dart';
import '../agent/agents_controller.dart';
import 'section_widgets.dart';

String _serviceLabel(String name) => switch (name) {
      'client' => 'Speaker',
      'feed' => 'Apple Music AirPlay',
      'snapserver' => 'Audio server',
      _ => name,
    };

String _stateLabel(AgentService s) => switch (s.state) {
      ServiceState.running => 'Running',
      ServiceState.backoff =>
        'Retrying${s.lastError == null ? '' : ' · ${s.lastError}'}',
      ServiceState.stopped => 'Stopped',
    };

class AgentsSection extends StatelessWidget {
  const AgentsSection({super.key, required this.controller});
  final AgentsController controller;

  Future<void> _add(BuildContext context) async {
    final code = await showDialog<String>(
        context: context, builder: (_) => const _PairDialog());
    if (code != null) await controller.pair(code);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: controller,
      builder: (context, _) => ListView(children: [
            DevicesHeading('My devices',
                detail:
                    'Every computer running the Lyricsflow agent. Restart its services or change where it plays.',
                action: FilledButton.tonalIcon(
                    onPressed: () => _add(context),
                    icon: const Icon(Icons.add),
                    label: const Text('Add device'))),
            if (controller.message != null)
              DevicesNotice(controller.message!,
                  error: controller.messageIsError),
            if (controller.entries.isEmpty)
              const Text(
                  'No devices yet. On each computer run “lyricsflowd pair”, then paste the code here.',
                  style: devicesMutedText),
            for (final entry in controller.entries)
              _AgentCard(
                  key: ValueKey(entry.agent.id),
                  entry: entry,
                  controller: controller),
            const SizedBox(height: 24),
          ]));
}

class _AgentCard extends StatelessWidget {
  const _AgentCard({super.key, required this.entry, required this.controller});
  final AgentEntry entry;
  final AgentsController controller;

  @override
  Widget build(BuildContext context) {
    final status = entry.status;
    final outputs = entry.outputs;
    return Card(
        color: Colors.white10,
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
            padding: const EdgeInsets.all(12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                      status?.isHub == true
                          ? Icons.dns_outlined
                          : Icons.computer_outlined,
                      color: entry.online
                          ? devicesActiveColor
                          : devicesErrorColor),
                  title: Text(entry.agent.name),
                  subtitle: Text(
                      entry.error ??
                          '${status!.isHub ? 'Audio server' : 'Speaker'} · ${status.os}',
                      style: devicesMutedText.copyWith(
                          color: entry.online ? null : devicesErrorColor)),
                  trailing: PopupMenuButton<String>(
                      tooltip: 'More',
                      onSelected: (_) => controller.remove(entry),
                      itemBuilder: (_) => const [
                            PopupMenuItem(
                                value: 'remove', child: Text('Remove'))
                          ])),
              if (status != null)
                for (final service in status.services)
                  ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(_serviceLabel(service.name)),
                      subtitle:
                          Text(_stateLabel(service), style: devicesMutedText),
                      trailing: Wrap(children: [
                        IconButton(
                            tooltip: service.state == ServiceState.stopped
                                ? 'Start'
                                : 'Stop',
                            onPressed: entry.busy || !entry.online
                                ? null
                                : () => controller.act(
                                    entry,
                                    service.name,
                                    service.state == ServiceState.stopped
                                        ? ServiceAction.start
                                        : ServiceAction.stop),
                            icon: Icon(service.state == ServiceState.stopped
                                ? Icons.play_arrow_rounded
                                : Icons.stop_rounded)),
                        IconButton(
                            tooltip: 'Restart',
                            onPressed: entry.busy || !entry.online
                                ? null
                                : () => controller.act(
                                    entry, service.name, ServiceAction.restart),
                            icon: const Icon(Icons.refresh)),
                      ])),
              if (outputs != null && entry.online) ...[
                const SizedBox(height: 8),
                InputDecorator(
                    decoration: const InputDecoration(
                        labelText: 'Plays on', border: OutlineInputBorder()),
                    child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                            value: outputs.available.contains(outputs.current)
                                ? outputs.current
                                : null,
                            isDense: true,
                            isExpanded: true,
                            items: [
                              for (final d in outputs.available)
                                DropdownMenuItem(value: d, child: Text(d))
                            ],
                            onChanged: entry.busy
                                ? null
                                : (d) {
                                    if (d != null) {
                                      controller.setOutput(entry, d);
                                    }
                                  }))),
              ],
            ])));
  }
}

class _PairDialog extends StatefulWidget {
  const _PairDialog();
  @override
  State<_PairDialog> createState() => _PairDialogState();
}

class _PairDialogState extends State<_PairDialog> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Add a device'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text(
              'On that computer run “lyricsflowd pair” and paste the code it prints.',
              style: devicesMutedText),
          const SizedBox(height: 12),
          TextField(
              controller: _code,
              autofocus: true,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                  labelText: 'Pairing code', border: OutlineInputBorder())),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, _code.text),
              child: const Text('Pair')),
        ],
      );
}
