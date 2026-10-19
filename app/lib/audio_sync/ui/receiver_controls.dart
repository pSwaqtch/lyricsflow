/// Controls one receiver with a local slider preview and confirmed absolute writes.
library;

import 'package:flutter/material.dart';
import '../audio_sync.dart';
import 'devices_controller.dart';
import 'section_widgets.dart';

class ReceiverControls extends StatefulWidget {
  const ReceiverControls(
      {super.key, required this.receiver, required this.controller});
  final SnapcastReceiver receiver;
  final DevicesController controller;

  @override
  State<ReceiverControls> createState() => _ReceiverControlsState();
}

class _ReceiverControlsState extends State<ReceiverControls> {
  double? _volume;

  Future<void> _setVolume(double volume) async {
    await widget.controller.run(() async {
      await widget.controller.backend.rooms
          .setVolume(widget.receiver.id, volume.round());
    });
    if (mounted) setState(() => _volume = null);
  }

  @override
  Widget build(BuildContext context) {
    final receiver = widget.receiver;
    final canEdit = widget.controller.canEditRooms && receiver.connected;
    final volume = _volume ?? receiver.volume.percent.toDouble();
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.speaker_outlined,
                  size: 20,
                  color: receiver.connected ? Colors.white70 : Colors.white30),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(receiver.displayName,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                        receiver.connected
                            ? (receiver.volume.muted ? 'Muted' : 'Online')
                            : 'Offline',
                        style: devicesMutedText),
                  ])),
              IconButton(
                  tooltip:
                      '${receiver.volume.muted ? 'Unmute' : 'Mute'} ${receiver.displayName}',
                  onPressed: canEdit
                      ? () => widget.controller.run(() async {
                            await widget.controller.backend.rooms
                                .setMuted(receiver.id, !receiver.volume.muted);
                          })
                      : null,
                  icon: Icon(receiver.volume.muted
                      ? Icons.volume_off_outlined
                      : Icons.volume_up_outlined)),
              IconButton(
                  tooltip: 'Speaker timing · ${receiver.latencyMs} ms',
                  onPressed: canEdit
                      ? () => showDialog<void>(
                          context: context,
                          builder: (_) => _LatencyDialog(
                              receiver: receiver,
                              controller: widget.controller))
                      : null,
                  icon: const Icon(Icons.tune)),
            ]),
            Row(children: [
              Expanded(
                  child: Slider(
                      value: volume,
                      min: SnapcastVolume.minimumPercent.toDouble(),
                      max: SnapcastVolume.maximumPercent.toDouble(),
                      divisions: SnapcastVolume.maximumPercent -
                          SnapcastVolume.minimumPercent,
                      label: '${volume.round()}%',
                      semanticFormatterCallback: (value) =>
                          '${receiver.displayName} volume ${value.round()} percent',
                      onChanged: canEdit
                          ? (value) => setState(() => _volume = value)
                          : null,
                      onChangeEnd: canEdit ? _setVolume : null)),
              SizedBox(
                  width: 48,
                  child: Text('${volume.round()}%',
                      textAlign: TextAlign.end, style: devicesMutedText)),
            ]),
          ],
        ));
  }
}

class _LatencyDialog extends StatefulWidget {
  const _LatencyDialog({required this.receiver, required this.controller});
  final SnapcastReceiver receiver;
  final DevicesController controller;
  @override
  State<_LatencyDialog> createState() => _LatencyDialogState();
}

class _LatencyDialogState extends State<_LatencyDialog> {
  late final _value =
      TextEditingController(text: '${widget.receiver.latencyMs}');
  String? _error;

  Future<void> _save() async {
    final milliseconds = int.tryParse(_value.text.trim());
    if (milliseconds == null) {
      setState(() => _error = 'Enter a whole number of milliseconds.');
      return;
    }
    final saved = await widget.controller.run(() async {
      await widget.controller.backend.rooms
          .setLatency(widget.receiver.id, milliseconds);
    });
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = widget.controller.message);
    }
  }

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => AlertDialog(
            title: const Text('Speaker timing'),
            content: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(widget.receiver.displayName,
                          style: devicesMutedText),
                      const SizedBox(height: 16),
                      TextField(
                          controller: _value,
                          autofocus: true,
                          enabled: widget.controller.canEditRooms,
                          keyboardType: const TextInputType.numberWithOptions(
                              signed: true),
                          decoration: InputDecoration(
                              labelText: 'Latency trim',
                              suffixText: 'ms',
                              border: const OutlineInputBorder(),
                              errorText: _error,
                              errorMaxLines: 4),
                          onSubmitted: (_) {
                            if (widget.controller.canEditRooms) _save();
                          }),
                      const SizedBox(height: 12),
                      const Text(
                          'Adjusts this speaker’s audio timing. Lyric timing is unchanged.',
                          style: devicesMutedText),
                    ]))),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel')),
              FilledButton(
                  onPressed: widget.controller.canEditRooms ? _save : null,
                  child: const Text('Apply')),
            ],
          ));
}
