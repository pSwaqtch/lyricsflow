/// Finds a suggested song in the music service's catalog, or decides that no
/// result is certain enough.
library;

import '../playback/models.dart';
import 'suggestion_source.dart';

final _brackets = RegExp(r'[(\[][^)\]]*[)\]]');
final _suffix = RegExp(r'\s[-–—]\s.*$');
final _featuring = RegExp(r'\b(feat|ft|featuring|with)\b.*$');
final _symbols = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);
final _artistSplit = RegExp(
    r'\s*(?:,|&|;|/|\bfeat\b\.?|\bft\b\.?|\bfeaturing\b|\band\b|\bx\b|\bwith\b)\s*');

/// Words that make a recording a different version of the song.
final _version = RegExp(
    r'\b(live|remix|mix|acoustic|karaoke|instrumental|cover|tribute|lofi|'
    r'lo-fi|slowed|reverb|sped|nightcore|unplugged|reprise|demo|edit)\b');

String _plain(String s) => s.toLowerCase().replaceAll(_symbols, ' ').trim();

String _title(String s) {
  final lower = s.toLowerCase();
  final short = _plain(lower
      .replaceAll(_brackets, ' ')
      .replaceAll(_suffix, '')
      .replaceAll(_featuring, ''));
  return short.isEmpty ? _plain(lower) : short;
}

Set<String> _artists(String s) => {
      for (final a in s.toLowerCase().split(_artistSplit))
        if (_plain(a).isNotEmpty) _plain(a)
    };

Set<String> _versions(String s) =>
    {for (final m in _version.allMatches(s.toLowerCase())) m[1]!};

/// One key per song whatever its edition, to spot repeats.
String songKey(String title, String artist) =>
    '${_title(title)}|${(_artists(artist).toList()..sort()).firstOrNull ?? ''}';

const _durationToleranceMs = 7000;

/// The first result with the same title, a shared artist, the same kind of
/// version, and, when known, a similar length.
TrackSummary? matchSong(SongRef wanted, List<TrackSummary> results) {
  final title = _title(wanted.title), artists = _artists(wanted.artist);
  final versions = _versions(wanted.title);
  for (final r in results) {
    if (_title(r.title) != title) continue;
    if (_artists(r.artist).intersection(artists).isEmpty &&
        _plain(r.artist) != _plain(wanted.artist)) {
      continue;
    }
    final found = _versions(r.title);
    if (found.length != versions.length || !found.containsAll(versions)) {
      continue;
    }
    final length = wanted.durationMs;
    if (length != null &&
        r.durationMs > 0 &&
        (r.durationMs - length).abs() > _durationToleranceMs) {
      continue;
    }
    return r;
  }
  return null;
}
