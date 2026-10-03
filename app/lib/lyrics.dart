import 'dart:convert';
import 'dart:math';

import 'package:characters/characters.dart';
import 'package:http/http.dart' as http;

class LyricWord {
  const LyricWord(this.text, this.startMs, this.endMs);
  final String text;
  final int startMs, endMs;
}

class LyricLine {
  const LyricLine(this.ms, this.text, {this.endMs = 0, this.words = const []});
  final int ms;
  final String text;

  /// When this line's singing ends (estimated unless word stamps exist).
  final int endMs;

  /// Per-word timing for the karaoke sweep. Empty for instrumental gaps.
  final List<LyricWord> words;
}

const _headers = {'User-Agent': 'lyricsflow (https://github.com/pSwaqtch/lyricsflow)'};

Future<Object?> _getJson(Uri uri) async {
  try {
    final res = await http.get(uri, headers: _headers);
    if (res.statusCode == 200) return jsonDecode(utf8.decode(res.bodyBytes));
  } catch (_) {}
  return null;
}

/// One synced-lyrics version available for a track on lrclib.net.
class LyricsOption {
  LyricsOption(Map<String, dynamic> json)
      : id = json['id'] as int? ?? 0,
        trackName = decodeHtmlEntities(json['trackName'] as String? ?? ''),
        artistName = decodeHtmlEntities(json['artistName'] as String? ?? ''),
        albumName = decodeHtmlEntities(json['albumName'] as String? ?? ''),
        durationSec = (json['duration'] as num?)?.toDouble(),
        _lrc = json['syncedLyrics'] as String;

  final int id;
  final String trackName, artistName, albumName;
  final double? durationSec;
  final String _lrc;

  late final List<LyricLine> lines = parseLrc(_lrc);
  late final String script = scriptName(_lrc);
  int get lineCount => lines.where((l) => l.text.isNotEmpty).length;

  List<LyricLine>? _timed;
  WordTiming? _timedWith;

  /// [lines] with word timing estimated using [timing] (cached per timing).
  List<LyricLine> linesFor(WordTiming timing) {
    if (timing == WordTiming.standard) return lines;
    if (_timedWith != timing) {
      _timed = parseLrc(_lrc, timing: timing);
      _timedWith = timing;
    }
    return _timed!;
  }
}

final _entity = RegExp(r'&(#\d+|#x[0-9a-fA-F]+|amp|lt|gt|quot|apos);');
const _named = {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'"};

/// Some lrclib uploads carry HTML-escaped names ("O&#039;Meri"); unescape.
String decodeHtmlEntities(String s) => s.replaceAllMapped(_entity, (m) {
      final e = m[1]!;
      if (e.startsWith('#x')) {
        return String.fromCharCode(int.parse(e.substring(2), radix: 16));
      }
      if (e.startsWith('#')) {
        return String.fromCharCode(int.parse(e.substring(1)));
      }
      return _named[e]!;
    });

/// All distinct synced-lyrics versions for a track, best first
/// (see [rankLyrics]). Empty when lrclib has none.
Future<List<LyricsOption>> fetchLyricsOptions({
  required String title,
  required String artist,
  required String album,
  required int durationMs,
  bool preferNativeScript = true,
}) async {
  // lrclib often holds several uploads of one song (original script,
  // romanized, other edits), so collect them all and choose.
  final responses = await Future.wait([
    _getJson(Uri.https('lrclib.net', '/api/get', {
      'track_name': title,
      'artist_name': artist,
      'album_name': album,
      'duration': '${(durationMs / 1000).round()}',
    })),
    _getJson(Uri.https('lrclib.net', '/api/search',
        {'track_name': title, 'artist_name': artist})),
    _getJson(Uri.https('lrclib.net', '/api/search', {'q': '$title $artist'})),
  ]);

  final candidates = <Map<String, dynamic>>[
    for (final r in responses)
      if (r is Map<String, dynamic>)
        r
      else if (r is List)
        ...r.whereType<Map<String, dynamic>>(),
  ];
  return [
    for (final c in rankLyrics(candidates, durationMs / 1000,
        preferNativeScript: preferNativeScript))
      LyricsOption(c),
  ];
}

final _scripts = <String, RegExp>{
  for (final s in [
    'Latin',
    'Devanagari',
    'Arabic',
    'Han',
    'Hangul',
    'Cyrillic',
    'Gurmukhi',
    'Gujarati',
    'Bengali',
    'Tamil',
    'Telugu',
    'Kannada',
    'Malayalam',
    'Thai',
    'Hebrew',
    'Greek',
  ])
    s: RegExp('\\p{Script=$s}', unicode: true),
};
final _kana =
    RegExp(r'[\p{Script=Hiragana}\p{Script=Katakana}]', unicode: true);

/// Human name of the dominant writing system in [text], e.g. "Devanagari".
String scriptName(String text) {
  if (_kana.hasMatch(text)) return 'Japanese';
  var best = 'Latin';
  var bestCount = 0;
  _scripts.forEach((name, re) {
    final n = re.allMatches(text).length;
    if (n > bestCount) {
      best = name;
      bestCount = n;
    }
  });
  return best == 'Han' ? 'Chinese' : best;
}

final _letter = RegExp(r'\p{L}', unicode: true);
final _latinLetter = RegExp(r'\p{Script=Latin}', unicode: true);

/// Share of letters in [text] that are not Latin (0 = fully romanized).
double nativeScriptShare(String text) {
  final letters = _letter.allMatches(text).length;
  if (letters == 0) return 0;
  return 1 - _latinLetter.allMatches(text).length / letters;
}

/// The best synced-lyrics candidate (first of [rankLyrics]), or null.
Map<String, dynamic>? pickBestLyrics(
        List<Map<String, dynamic>> candidates, double durationSec,
        {bool preferNativeScript = true}) =>
    rankLyrics(candidates, durationSec, preferNativeScript: preferNativeScript)
        .firstOrNull;

/// Synced candidates, best first: duration within 3s of the track, then (if
/// [preferNativeScript]) the song's own script over romanized text, then the
/// closest duration; ties keep lrclib's order. Uploads with identical lyrics
/// text are collapsed into one.
List<Map<String, dynamic>> rankLyrics(
    List<Map<String, dynamic>> candidates, double durationSec,
    {bool preferNativeScript = true}) {
  final seen = <String>{};
  final synced = [
    for (final c in candidates)
      if (c['syncedLyrics'] is String &&
          (c['syncedLyrics'] as String).trim().isNotEmpty)
        c,
  ];
  if (synced.isEmpty) return const [];

  double diff(Map<String, dynamic> c) {
    final d = c['duration'];
    return d is num ? (d - durationSec).abs() : 999;
  }

  bool native(Map<String, dynamic> c) =>
      preferNativeScript &&
      nativeScriptShare(c['syncedLyrics'] as String) > 0.5;

  final ranked = [
    for (var i = 0; i < synced.length; i++) (i, synced[i]),
  ]..sort((a, b) {
      final fitA = diff(a.$2) <= 3, fitB = diff(b.$2) <= 3;
      if (fitA != fitB) return fitA ? -1 : 1;
      final natA = native(a.$2), natB = native(b.$2);
      if (natA != natB) return natA ? -1 : 1;
      final byDiff = diff(a.$2).compareTo(diff(b.$2));
      return byDiff != 0 ? byDiff : a.$1.compareTo(b.$1);
    });
  return [
    for (final (_, c) in ranked)
      if (seen
          .add((c['syncedLyrics'] as String).replaceAll(_space, ' ').trim()))
        c,
  ];
}

final _stamp = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\]');
final _wordStamp = RegExp(r'<(\d+):(\d+(?:\.\d+)?)>');
final _space = RegExp(r'\s+');

int _ms(Match m) =>
    ((int.parse(m[1]!) * 60 + double.parse(m[2]!)) * 1000).round();

/// Parses LRC text. Supports several timestamps on one line
/// ("[00:12.00][00:45.00] text") and enhanced LRC word stamps
/// ("[00:12.00] <00:12.00> word <00:12.40> word"). Without word stamps,
/// word timing is estimated from word length using [timing].
List<LyricLine> parseLrc(String? lrc,
    {WordTiming timing = WordTiming.standard}) {
  if (lrc == null) return const [];
  final raw = <(int, String)>[];
  for (final line in const LineSplitter().convert(lrc)) {
    final stamps = _stamp.allMatches(line).toList();
    if (stamps.isEmpty || stamps.first.start != 0) continue;
    final body = line.substring(stamps.last.end);
    for (final m in stamps) {
      raw.add((_ms(m), body));
    }
  }
  raw.sort((a, b) => a.$1.compareTo(b.$1));

  return [
    for (var i = 0; i < raw.length; i++)
      _buildLine(raw[i].$1, raw[i].$2,
          i + 1 < raw.length ? raw[i + 1].$1 : null, timing),
  ];
}

LyricLine _buildLine(int start, String body, int? next, WordTiming timing) {
  final text = body.replaceAll(_wordStamp, ' ').replaceAll(_space, ' ').trim();
  if (text.isEmpty) {
    return LyricLine(start, '', endMs: next ?? start + 3000);
  }

  final stamps = _wordStamp.allMatches(body).toList();
  if (stamps.isNotEmpty) {
    final words = <LyricWord>[];
    for (var i = 0; i < stamps.length; i++) {
      final hasNext = i + 1 < stamps.length;
      final seg = body
          .substring(stamps[i].end, hasNext ? stamps[i + 1].start : body.length)
          .trim();
      if (seg.isEmpty) continue; // a trailing stamp just marks the end
      final s = _ms(stamps[i]);
      final e = hasNext ? _ms(stamps[i + 1]) : min(next ?? s + 800, s + 1500);
      words.addAll(_spread(seg, s, max(e, s + 100), timing));
    }
    if (words.isNotEmpty) {
      return LyricLine(start, text, endMs: words.last.endMs, words: words);
    }
  }

  // Singers keep going until just before the next line, so fill the gap.
  // Only cap it before a long instrumental break, at a slow singing pace
  // (~450ms per visible letter) so held notes still fit.
  final slowest = 1000 + _letters(text) * 450;
  final gap = next == null ? slowest : next - start - _tailMs;
  final int end = start + max(300, min(slowest, gap));
  return LyricLine(start, text,
      endMs: end, words: _spread(text, start, end, timing));
}

/// Breath left before the next line starts.
const _tailMs = 150;

// Scripts written without spaces between words: split per character.
final _noSpaceScript = RegExp(r'[぀-ヿ㐀-䶿一-鿿]');

/// Breaks a line into words: on whitespace, and per character for
/// Chinese/Japanese, which don't use spaces.
List<String> splitWords(String text) => [
      for (final token in text.split(_space))
        if (token.isEmpty)
          ...[]
        else if (_noSpaceScript.hasMatch(token))
          ...token.characters
        else
          token,
    ];

/// Visible letters (grapheme clusters), so combining marks such as Devanagari
/// vowel signs don't count as extra letters.
int _letters(String s) => s.replaceAll(_space, '').characters.length;

final _nonLetter = RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true);
final _latinVowels = RegExp(r'[aeiouyà-ÿ]+', caseSensitive: false);
final _onlyLatin = RegExp(r'^[\p{Script=Latin}\p{M}\p{N}]+$', unicode: true);

/// Rough sung syllables in a word: vowel groups for Latin script, visible
/// letters (≈ aksharas / kana / hanzi) otherwise. Punctuation is ignored.
int syllables(String word) {
  final core = word.replaceAll(_nonLetter, '');
  if (core.isEmpty) return 0;
  if (_onlyLatin.hasMatch(core)) {
    return max(1, _latinVowels.allMatches(core).length);
  }
  return core.characters.length;
}

/// Word-timing weights, in "syllable" units. User-tunable in Settings.
class WordTiming {
  const WordTiming({
    this.commaPause = 1.2,
    this.stopPause = 2.0,
    this.lastWordHold = 1.0,
  });

  static const standard = WordTiming();

  /// Silent gap after , ; : – —
  final double commaPause;

  /// Silent gap after . ! ? …
  final double stopPause;

  /// Extra weight on the last word: singers tend to hold the end of a line.
  final double lastWordHold;

  @override
  bool operator ==(Object other) =>
      other is WordTiming &&
      other.commaPause == commaPause &&
      other.stopPause == stopPause &&
      other.lastWordHold == lastWordHold;

  @override
  int get hashCode => Object.hash(commaPause, stopPause, lastWordHold);
}

const _wordBase = 0.6; // every word gets at least a short beat

final _stopEnd = RegExp(r'[.!?…।]+["”’)\]]*$');
final _commaEnd = RegExp(r'[,;:،、，–—-]+["”’)\]]*$');

double _pauseAfter(String word, WordTiming t) => _stopEnd.hasMatch(word)
    ? t.stopPause
    : _commaEnd.hasMatch(word)
        ? t.commaPause
        : 0;

/// Splits [text] into words and shares [start]..[end] between them by sung
/// syllables, leaving silent gaps after commas / full stops and holding the
/// last word a little longer.
List<LyricWord> _spread(String text, int start, int end, WordTiming timing) {
  final tokens = splitWords(text);
  if (tokens.isEmpty) return const [];
  final last = tokens.length - 1;
  final weights = [
    for (var i = 0; i < tokens.length; i++)
      _wordBase + syllables(tokens[i]) + (i == last ? timing.lastWordHold : 0),
  ];
  final pauses = [
    for (var i = 0; i < tokens.length; i++)
      i == last ? 0.0 : _pauseAfter(tokens[i], timing),
  ];
  final total = weights.fold<double>(0, (s, w) => s + w) +
      pauses.fold<double>(0, (s, p) => s + p);

  final span = end - start;
  int at(double acc) => start + (span * acc / total).round();
  final words = <LyricWord>[];
  var acc = 0.0;
  for (var i = 0; i < tokens.length; i++) {
    final s = at(acc);
    acc += weights[i];
    words.add(LyricWord(tokens[i], s, at(acc)));
    acc += pauses[i];
  }
  return words;
}
