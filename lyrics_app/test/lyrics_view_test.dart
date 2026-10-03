import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyrics_app/lyrics.dart';
import 'package:lyrics_app/lyrics_view.dart';
import 'package:lyrics_app/settings.dart';

/// Sweep progress (0..1) of each word in the active line, in order.
List<double> _wordProgress(WidgetTester tester) => tester
    .widgetList(
        find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Word'))
    .map((w) => (w as dynamic).progress as double)
    .toList();

void main() {
  testWidgets('active line keeps updating and sweeps words in order',
      (tester) async {
    final lines = parseLrc('[00:00.00] aaaa bbbb cccc dddd\n[00:04.00] next');
    final words = lines.first.words;
    var pos = 0;
    await tester.pumpWidget(MaterialApp(
      home: LyricsView(lines: lines, index: 0, position: () => pos),
    ));
    await tester.pump(const Duration(milliseconds: 600)); // line fade-in done

    // Midway through each word: earlier words fully swept, this one half,
    // later ones untouched.
    for (var i = 0; i < words.length; i++) {
      pos = (words[i].startMs + words[i].endMs) ~/ 2;
      await tester.pump(const Duration(milliseconds: 16));
      final p = _wordProgress(tester);
      for (var j = 0; j < p.length; j++) {
        final expected = j < i ? 1.0 : (j == i ? 0.5 : 0.0);
        expect(p[j], closeTo(expected, 0.02), reason: 'at word $i, word $j');
      }
    }
  });

  testWidgets('clicking a line seeks to its start time', (tester) async {
    final lines = parseLrc(
        '[00:01.00] first line\n[00:05.50] second line\n[00:09.00] third');
    int? seekedTo;
    await tester.pumpWidget(MaterialApp(
      home: LyricsView(
        lines: lines,
        index: 0,
        position: () => 1000,
        onLineTap: (ms) => seekedTo = ms,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.text('second').first);
    await tester.pump(const Duration(seconds: 1));
    expect(seekedTo, 5500);
  });

  group('highlight styles', () {
    final lines = parseLrc('[00:00.00] aaaa bbbb cccc dddd\n[00:04.00] next');
    final words = lines.first.words;

    Future<void> pumpWith(
            WidgetTester tester, Settings s, int Function() pos) =>
        tester.pumpWidget(AppSettings(
          controller: SettingsController(s),
          child: MaterialApp(
            home: LyricsView(lines: lines, index: 0, position: pos),
          ),
        ));

    testWidgets('discrete words light up whole as each word starts',
        (tester) async {
      var pos = 0;
      await pumpWith(
          tester, const Settings(highlight: HighlightStyle.words), () => pos);
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < words.length; i++) {
        // Midway through word i: it and every earlier word are fully lit,
        // later ones not at all (no partial sweep).
        pos = (words[i].startMs + words[i].endMs) ~/ 2;
        await tester.pump(const Duration(milliseconds: 16));
        final p = _wordProgress(tester);
        for (var j = 0; j < p.length; j++) {
          expect(p[j], j <= i ? 1.0 : 0.0, reason: 'at word $i, word $j');
        }
      }
    });

    testWidgets('line only draws the active line without per-word timing',
        (tester) async {
      await pumpWith(tester, const Settings(highlight: HighlightStyle.line),
          () => words[1].startMs);
      await tester.pump(const Duration(milliseconds: 600));
      expect(_wordProgress(tester), isEmpty);
      expect(find.text('bbbb'), findsOneWidget);
    });

    testWidgets('compact mode hides lines beyond the context range',
        (tester) async {
      final many = parseLrc([
        for (var i = 0; i < 6; i++) '[00:0$i.00] line$i',
      ].join('\n'));
      await tester.pumpWidget(AppSettings(
        controller: SettingsController(const Settings(contextLines: 1)),
        child: MaterialApp(
          home: LyricsView(lines: many, index: 2, position: () => 2000),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 600));
      double opacityOf(String text) => tester
          .widget<AnimatedOpacity>(find
              .ancestor(
                  of: find.text(text), matching: find.byType(AnimatedOpacity))
              .first)
          .opacity;
      expect(opacityOf('line1'), 1); // distance 1
      expect(opacityOf('line3'), 1);
      expect(opacityOf('line4'), 0); // distance 2
      expect(opacityOf('line0'), 0);
    });
  });

  test('estimated line runs until just before the next line', () {
    final lines = parseLrc('[00:00.00] aaaa bbbb cccc dddd\n[00:04.00] next');
    expect(lines.first.endMs, inInclusiveRange(3800, 3900));
    expect(lines.first.words.last.endMs, lines.first.endMs);
  });

  test('before a long instrumental break the line is capped', () {
    final lines = parseLrc('[00:00.00] short line\n[01:00.00] next');
    expect(lines.first.endMs, lessThan(10000));
  });

  test('splits Chinese/Japanese per character, others on spaces', () {
    expect(splitWords('hello  world'), ['hello', 'world']);
    expect(splitWords('你好 世界'), ['你', '好', '世', '界']);
  });
}
