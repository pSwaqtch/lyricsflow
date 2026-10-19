/// Selects a playback source using the app's existing restrained controls.
library;

import 'package:flutter/material.dart';
import 'music_client.dart';

class ProviderPicker extends StatelessWidget {
  const ProviderPicker(
      {super.key,
      required this.selected,
      required this.onChanged,
      required this.appleMusicAvailable,
      this.busy = false});

  final MusicSource selected;
  final ValueChanged<MusicSource>? onChanged;
  final bool appleMusicAvailable, busy;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Music source', style: TextStyle(color: Colors.white70)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final source in MusicSource.values)
              ChoiceChip(
                label: Text(source.label),
                selected: selected == source,
                onSelected: busy ||
                        onChanged == null ||
                        (source != MusicSource.spotify && !appleMusicAvailable)
                    ? null
                    : (_) => onChanged!(source),
              ),
          ]),
          const SizedBox(height: 10),
          Text(
              selected == MusicSource.musicApp
                  ? 'Follows the Music app on this device. Start a song there.'
                  : selected == MusicSource.appleMusic
                      ? 'Play Apple Music here. Requires macOS 14+ or iOS 15+.'
                      : 'Follows playback on your active Spotify device.',
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
          if (!appleMusicAvailable)
            const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                    'Apple Music modes require macOS or iOS in this build.',
                    style: TextStyle(color: Colors.white54, fontSize: 12))),
        ],
      );
}
