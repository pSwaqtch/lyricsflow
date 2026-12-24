// Prints similar songs from each service side by side, to compare by ear.
//   dart run tool/suggestions_trial.dart songs.txt
// songs.txt holds one "Artist - Title" per line. Set LASTFM_API_KEY to include
// Last.fm; ListenBrainz needs no key.
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:lyricsflow/suggestions/suggestion_source.dart';

const _shown = 8;

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    print('usage: dart run tool/suggestions_trial.dart songs.txt');
    exitCode = 64;
    return;
  }
  final key = Platform.environment['LASTFM_API_KEY'];
  final sources = <String, SuggestionSource>{
    'ListenBrainz': ListenBrainzSource(),
    if (key != null && key.isNotEmpty) 'Last.fm': LastFmSource(key),
  };
  for (final line in File(args.single).readAsLinesSync()) {
    final at = line.indexOf(' - ');
    if (at < 0) continue;
    final seed = SongRef(
        artist: line.substring(0, at).trim(),
        title: line.substring(at + 3).trim());
    print('\n=== $seed');
    for (final entry in sources.entries) {
      try {
        final songs = await entry.value.similar(seed);
        print('${entry.key} (${songs.length})');
        for (final song in songs.take(_shown)) {
          print('  $song');
        }
      } on SuggestionFailure catch (e) {
        print('${entry.key}: $e');
      }
    }
  }
  exit(0);
}
