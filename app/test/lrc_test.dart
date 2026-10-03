import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/lyrics.dart';

void main() {
  test('parses timestamps, sorts, and expands repeated stamps', () {
    final lines = parseLrc('[00:10.50] second\n'
        '[00:02.00][01:00.00] first and last\n'
        '[00:20.00]\n'
        '[ar: some metadata]\n'
        'no stamp');
    expect(lines.map((l) => l.ms), [2000, 10500, 20000, 60000]);
    expect(lines.first.text, 'first and last');
    expect(lines[2].text, '');
  });

  test('estimates word timing within the line, never past the next line', () {
    final lines = parseLrc('[00:01.00] alpha beta gamma\n[00:02.00] next');
    final words = lines.first.words;
    expect(words.map((w) => w.text), ['alpha', 'beta', 'gamma']);
    expect(words.first.startMs, 1000);
    expect(lines.first.endMs, lessThanOrEqualTo(2000));
    for (var i = 1; i < words.length; i++) {
      expect(words[i].startMs, words[i - 1].endMs);
    }
  });

  group('word timing', () {
    List<LyricWord> words(String text) =>
        parseLrc('[00:00.00] $text\n[00:10.00] next').first.words;
    int len(LyricWord w) => w.endMs - w.startMs;

    test('longer words (more syllables) get more time', () {
      final w = words('a beautiful day go');
      expect(len(w[1]), greaterThan(len(w[0]) * 2)); // beautiful vs a
    });

    test('pause after a comma, longer after a full stop', () {
      final w = words('one, two. three four');
      final commaGap = w[1].startMs - w[0].endMs;
      final stopGap = w[2].startMs - w[1].endMs;
      expect(commaGap, greaterThan(0));
      expect(stopGap, greaterThan(commaGap));
      expect(w[3].startMs, w[2].endMs); // no punctuation, no gap
    });

    test('last word is held longer than an equal earlier word', () {
      final w = words('go go go');
      expect(len(w.last), greaterThan(len(w.first)));
    });

    test('syllables: Latin vowel groups, other scripts by letters', () {
      expect(syllables('strength'), 1);
      expect(syllables('beautiful,'), 3);
      expect(syllables('नमस्ते'), greaterThanOrEqualTo(3));
      expect(syllables('...'), 0);
    });
  });

  test('uses enhanced LRC word stamps when present', () {
    final lines =
        parseLrc('[00:05.00] <00:05.00> one <00:05.50> two <00:06.20>');
    final words = lines.single.words;
    expect(lines.single.text, 'one two');
    expect([for (final w in words) (w.startMs, w.endMs)],
        [(5000, 5500), (5500, 6200)]);
  });

  test('empty line is an instrumental gap until the next line', () {
    final lines = parseLrc('[00:10.00]\n[00:18.00] back');
    expect(lines.first.words, isEmpty);
    expect(lines.first.endMs, 18000);
  });

  group('pickBestLyrics', () {
    Map<String, dynamic> c(int id, double dur, String text) =>
        {'id': id, 'duration': dur, 'syncedLyrics': '[00:01.00] $text'};
    const roman = 'namaste duniya';
    const deva = 'नमस्ते दुनिया';

    test('prefers native script over romanized at the same duration', () {
      final best = pickBestLyrics(
          [c(1, 283, roman), c(2, 283, roman), c(3, 283, deva)], 283);
      expect(best!['id'], 3);
    });

    test('a wrong-length native version loses to a matching romanized one',
        () {
      final best = pickBestLyrics([c(1, 283, roman), c(2, 160, deva)], 283);
      expect(best!['id'], 1);
    });

    test('english songs keep lrclib order', () {
      final best = pickBestLyrics(
          [c(1, 200, 'hello there'), c(2, 200, 'hello again')], 200);
      expect(best!['id'], 1);
    });

    test('ignores candidates without synced lyrics', () {
      expect(
          pickBestLyrics([
            {'id': 1, 'duration': 200.0, 'syncedLyrics': null},
          ], 200),
          isNull);
    });

    test('rankLyrics collapses identical uploads, keeps distinct ones', () {
      final ranked = rankLyrics([
        c(1, 283, roman),
        c(2, 283, roman), // same text as 1
        c(3, 283, deva),
        c(4, 283, 'namaste duniya again'),
      ], 283);
      expect(ranked.map((r) => r['id']), [3, 1, 4]);
    });

    test('scriptName', () {
      expect(scriptName(roman), 'Latin');
      expect(scriptName(deva), 'Devanagari');
      expect(scriptName('こんにちは 世界'), 'Japanese');
      expect(scriptName('你好世界'), 'Chinese');
    });

    test('script share', () {
      expect(nativeScriptShare(roman), 0);
      expect(nativeScriptShare(deva), greaterThan(0.9));
    });
  });

  test('decodeHtmlEntities', () {
    expect(decodeHtmlEntities('O&#039;Neil &amp; Co &quot;x&quot; &#x41;'),
        'O\'Neil & Co "x" A');
    expect(decodeHtmlEntities('plain'), 'plain');
  });

  test('null input gives no lines', () {
    expect(parseLrc(null), isEmpty);
  });
}
