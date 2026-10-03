import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/lyrics.dart';
import 'package:lyricsflow/settings.dart';
import 'package:lyricsflow/spotify.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Settings model', () {
    test('defaults match the app\'s original behaviour', () {
      const s = Settings();
      expect(s.highlight, HighlightStyle.flow);
      expect(s.offsetMs, 100);
      expect(s.dimLevel, 0.32);
      expect(s.fontWeight, 800);
      expect(s.autoHide, const Duration(milliseconds: 3500));
      expect(s.rightTabs, RightTab.values.toSet());
      expect(s.wordTiming, WordTiming.standard);
      expect(s.hoverOpensPanels && s.swipeOpensPanels, isTrue);
    });

    test('JSON round trip keeps every value', () {
      final s = const Settings().copyWith(
        highlight: HighlightStyle.words,
        glow: false,
        alignment: LyricsAlignment.left,
        textScale: 1.3,
        contextLines: 3,
        offsetMs: -250,
        commaPause: 0.5,
        fonts: {'Devanagari': 'Noto Sans Devanagari'},
        fontWeight: 600,
        background: BackgroundMode.solid,
        backgroundColor: 0xFF102A43,
        controlLook: ControlLook.solid,
        panelTrigger: PanelTrigger.swipe,
        rightTabs: {RightTab.lyrics},
        startFullScreen: false,
        keyboardShortcuts: false,
      );
      final back = Settings.fromJson(
          jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(back.toJson(), s.toJson());
      expect(back.fontFor('Devanagari'), 'Noto Sans Devanagari');
      expect(back.fontFor('Latin'), isNull);
      expect(back.hoverOpensPanels, isFalse);
    });

    test('missing, unknown and wrongly typed keys fall back to defaults', () {
      final s = Settings.fromJson({
        'highlight': 'sparkles', // unknown enum value
        'glow': 'yes', // wrong type
        'textScale': 2, // int where a double is stored
        'fontWeight': 5000, // out of range
        'someFutureSetting': true,
      });
      expect(s.highlight, HighlightStyle.flow);
      expect(s.glow, isTrue);
      expect(s.textScale, 2.0);
      expect(s.fontWeight, 900);
      expect(s.offsetMs, 100);
    });
  });

  group('SettingsController', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('load without a save keeps defaults', () async {
      final c = SettingsController();
      await c.load();
      expect(c.value.toJson(), const Settings().toJson());
    });

    test('update applies at once and persists', () async {
      final c = SettingsController();
      var notified = 0;
      c.addListener(() => notified++);
      c.update((s) => s.copyWith(offsetMs: 400, grain: false));
      expect(c.value.offsetMs, 400);
      expect(notified, 1);
      await c.flush();

      final fresh = SettingsController();
      await fresh.load();
      expect(fresh.value.offsetMs, 400);
      expect(fresh.value.grain, isFalse);
    });

    test('a corrupt save is ignored', () async {
      SharedPreferences.setMockInitialValues(
          {SettingsController.storageKey: '{not json'});
      final c = SettingsController();
      await c.load();
      expect(c.value.offsetMs, 100);
    });

    test('reset restores and saves the defaults', () async {
      final c = SettingsController();
      c.update((s) => s.copyWith(textScale: 1.5));
      await c.reset();
      expect(c.value.textScale, 1.0);
      final fresh = SettingsController();
      await fresh.load();
      expect(fresh.value.textScale, 1.0);
    });
  });

  group('word timing settings', () {
    List<LyricWord> words(String text, WordTiming t) =>
        parseLrc('[00:00.00] $text\n[00:10.00] next', timing: t).first.words;

    test('no comma pause removes the gap after a comma', () {
      final w = words('one, two three', const WordTiming(commaPause: 0));
      expect(w[1].startMs, w[0].endMs);
    });

    test('bigger last-word hold gives the last word more time', () {
      int last(WordTiming t) {
        final w = words('aa bb cc', t);
        return w.last.endMs - w.last.startMs;
      }

      expect(last(const WordTiming(lastWordHold: 3)),
          greaterThan(last(const WordTiming(lastWordHold: 0))));
    });

    test('LyricsOption re-times per setting and caches', () {
      final o = LyricsOption({
        'id': 1,
        'syncedLyrics': '[00:00.00] one, two\n[00:05.00] next',
      });
      expect(identical(o.linesFor(WordTiming.standard), o.lines), isTrue);
      const t = WordTiming(commaPause: 0);
      final a = o.linesFor(t);
      expect(identical(o.linesFor(t), a), isTrue);
      expect(a.first.words[1].startMs, a.first.words[0].endMs);
    });
  });

  group('SpotifyProfile', () {
    test('parses a full /me response', () {
      final p = SpotifyProfile.fromJson({
        'id': 'abc',
        'display_name': 'Sam',
        'email': 'sam@example.com',
        'country': 'IN',
        'product': 'free',
        'followers': {'total': 12},
        'external_urls': {'spotify': 'https://open.spotify.com/user/abc'},
        'images': [
          {'url': 'https://i.scdn.co/big.jpg'},
          {'url': 'https://i.scdn.co/small.jpg'},
        ],
      });
      expect(p.name, 'Sam');
      expect(p.planLabel, 'Free');
      expect(p.canControlPlayback, isFalse);
      expect(p.followers, 12);
      expect(p.imageUrl, 'https://i.scdn.co/big.jpg');
    });

    test('tolerates the reduced Development Mode response', () {
      final p = SpotifyProfile.fromJson({'id': 'abc', 'images': []});
      expect(p.name, 'abc');
      expect(p.email, isNull);
      expect(p.planLabel, isNull);
      // Unknown plan: don't grey controls out, let Spotify decide.
      expect(p.canControlPlayback, isTrue);
    });
  });
}
