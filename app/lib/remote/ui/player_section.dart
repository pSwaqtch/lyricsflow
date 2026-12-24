/// Devices → This player: sharing controls, keeping the queue going, and
/// playing on more speakers.
library;

import 'package:flutter/material.dart';

import '../../audio_sync/ui/section_widgets.dart';
import '../../suggestions/autoplay.dart';
import '../../together/speaker_here.dart';
import '../../together/together_controller.dart';
import '../host_service.dart';

class PlayerSection extends StatelessWidget {
  const PlayerSection(
      {super.key,
      required this.autoplay,
      this.host,
      this.together,
      this.speaker});
  final AutoplayController autoplay;

  /// Null where this device can't share its player or drive more speakers.
  final HostService? host;
  final TogetherController? together;

  /// Null where this device can't play another one's sound.
  final SpeakerHere? speaker;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([autoplay, host, together, speaker]),
      builder: (context, _) =>
          ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            if (speaker case final speaker? when speaker.available)
              ..._playHere(speaker),
            if (host case final host?) ..._sharing(host),
            if (together case final together?) ..._speakers(together),
            _KeepPlaying(autoplay: autoplay),
          ]));

  List<Widget> _playHere(SpeakerHere speaker) => [
        DevicesHeading('Play on this iPhone too',
            detail: 'Plays in sync with the device you joined. Set how loud '
                'with this iPhone’s own volume buttons.',
            action: Switch(
                value: speaker.on,
                onChanged: speaker.busy ? null : speaker.setOn)),
        if (speaker.error != null) DevicesNotice(speaker.error!, error: true),
        if (speaker.busy || (speaker.on && !speaker.connected))
          const DevicesNotice('Connecting…'),
        const Divider(color: Colors.white12),
      ];

  List<Widget> _sharing(HostService host) {
    final code = host.pairingCode;
    return [
      DevicesHeading('Control from other devices',
          detail: 'Paired phones and computers on this network can see the '
              'song and lyrics, and control playback.',
          action: Switch(value: host.enabled, onChanged: host.setEnabled)),
      if (host.error != null) DevicesNotice(host.error!, error: true),
      if (host.running) ...[
        if (code != null) ...[
          SelectableText('${code.substring(0, 3)} ${code.substring(3)}',
              semanticsLabel: 'Pairing code ${code.split('').join(' ')}',
              style: const TextStyle(
                  fontSize: 36, fontWeight: FontWeight.w700, letterSpacing: 4)),
          const Text('Type this on the other device within two minutes.',
              style: devicesMutedText),
          Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                  onPressed: host.cancelPairing, child: const Text('Cancel'))),
        ] else
          Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                  onPressed: host.startPairing,
                  child: const Text('Pair a device'))),
        const SizedBox(height: 10),
        const Text('Without the app, open this in a browser:',
            style: devicesMutedText),
        for (final address in host.webAddresses) SelectableText(address),
      ],
      for (final device in host.devices)
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(device.name),
            subtitle: Text('Paired ${_date(device.pairedAt)}',
                style: devicesMutedText),
            trailing: TextButton(
                onPressed: () => host.remove(device),
                child: const Text('Remove'))),
      const Divider(color: Colors.white12),
    ];
  }

  List<Widget> _speakers(TogetherController together) => [
        DevicesHeading('Play on several speakers',
            detail: 'Plays everything on this Mac in sync with other devices, '
                'at CD-like quality. Turn it off for the best quality on this '
                'Mac alone.',
            action: Switch(
                value:
                    together.active || together.phase == TogetherPhase.starting,
                onChanged: together.busy
                    ? null
                    : (on) => on ? together.start() : together.stop())),
        if (together.phase == TogetherPhase.starting)
          const DevicesNotice('Starting. macOS may ask to allow audio '
              'recording.'),
        if (together.message != null)
          DevicesNotice(together.message!, error: true),
        if (together.active) ...[
          Text(
              together.speakers.isEmpty
                  ? 'Add a speaker: open the Snapcast app on it and connect to '
                      '${together.addresses.join(' or ')}.'
                  : 'Also playing on ${together.speakers.join(', ')}.',
              style: devicesMutedText),
          const SizedBox(height: 10),
          Text('Lyrics delay: ${together.delayMs} ms', style: devicesMutedText),
          Slider(
              value: together.delayMs.toDouble(),
              max: TogetherController.maximumDelayMs.toDouble(),
              divisions: TogetherController.maximumDelayMs ~/ 20,
              label: '${together.delayMs} ms',
              onChanged: (v) => together.setDelay(v.round())),
          const Text('Raise this if the lyrics run ahead of the sound.',
              style: devicesMutedText),
        ],
        const Divider(color: Colors.white12),
      ];
}

String _date(DateTime d) => d.toIso8601String().substring(0, 10);

class _KeepPlaying extends StatefulWidget {
  const _KeepPlaying({required this.autoplay});
  final AutoplayController autoplay;

  @override
  State<_KeepPlaying> createState() => _KeepPlayingState();
}

class _KeepPlayingState extends State<_KeepPlaying> {
  late final _key = TextEditingController(text: widget.autoplay.lastFmKey);

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final autoplay = widget.autoplay;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      DevicesHeading('Keep playing',
          detail: 'Adds similar songs when the queue runs low. Works with the '
              'Lyricsflow player for Apple Music. The current song’s title '
              'and artist are sent to ${autoplay.sourceName}.',
          action:
              Switch(value: autoplay.enabled, onChanged: autoplay.setEnabled)),
      if (autoplay.problem != null)
        DevicesNotice(autoplay.problem!, error: true),
      TextField(
          controller: _key,
          autocorrect: false,
          onSubmitted: autoplay.setLastFmKey,
          decoration: InputDecoration(
              labelText: 'Last.fm API key (optional)',
              helperText: 'Suggestions come from ${autoplay.sourceName}.',
              suffixIcon: IconButton(
                  tooltip: 'Save key',
                  icon: const Icon(Icons.check),
                  onPressed: () => autoplay.setLastFmKey(_key.text)))),
    ]);
  }
}
