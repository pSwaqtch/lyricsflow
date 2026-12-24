/// Answers the Mac's menu bar item (`StatusMenu.swift`). It works while the
/// window is closed, when nothing else refreshes the song.
library;

import 'playback/models.dart';
import 'playback/music_client.dart';
import 'together/together_controller.dart';

class StatusMenuHandler {
  const StatusMenuHandler({required this.player, required this.together});

  /// The connected player, if any.
  final MusicClient? Function() player;
  final TogetherController? together;

  Future<Object?> handle(String method) async {
    final player = this.player();
    switch (method) {
      case 'state':
        NowPlaying? now;
        try {
          now = await player?.nowPlaying();
        } on Exception {
          // The menu still offers everything else.
        }
        return {
          'connected': player != null,
          'playing': now?.isPlaying ?? false,
          'song': now == null ? null : '${now.title} – ${now.artist}',
          'speakersPhase': together?.phase.name,
          'speakersNote': _speakersNote,
        };
      case 'playPause':
        final playing = (await player?.nowPlaying())?.isPlaying ?? false;
        await (playing ? player?.pause() : player?.play());
      case 'next':
        await player?.next();
      case 'previous':
        await player?.previous();
      case 'toggleSpeakers':
        await together?.control(!together!.active);
    }
    return null;
  }

  String? get _speakersNote {
    final together = this.together;
    if (together == null) return null;
    if (!together.active) return together.message;
    return together.speakers.isEmpty
        ? 'No other speaker connected'
        : together.speakers.join(', ');
  }
}
