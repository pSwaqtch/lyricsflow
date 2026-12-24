/// Verifies matching suggestions to the catalog and topping up the queue.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lyricsflow/suggestions/autoplay.dart';
import 'package:lyricsflow/suggestions/matcher.dart';
import 'package:lyricsflow/suggestions/suggestion_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/remote_fakes.dart';

class _Source implements SuggestionSource {
  List<SongRef> songs = const [];
  int asked = 0;
  @override
  Future<List<SongRef>> similar(SongRef seed) async {
    asked++;
    return songs;
  }
}

void main() {
  group('matching', () {
    const wanted = SongRef(title: 'Get Lucky', artist: 'Daft Punk');
    test('accepts another edition of the same song', () {
      final found = matchSong(wanted, [
        track('1', 'Get Lucky (feat. Pharrell Williams & Nile Rodgers)',
            'Daft Punk')
      ]);
      expect(found?.uri, '1');
      expect(
          matchSong(const SongRef(title: 'Tum Hi Ho', artist: 'Arijit Singh'), [
            track(
                '2', 'Tum Hi Ho (From "Aashiqui 2")', 'Mithoon & Arijit Singh')
          ])?.uri,
          '2');
    });
    test('rejects covers, other versions, and wrong lengths', () {
      expect(
          matchSong(wanted, [
            track('1', 'Get Lucky', 'Some Tribute Band'),
            track('2', 'Get Lucky (Live)', 'Daft Punk'),
            track('3', 'Get Lucky - Remix', 'Daft Punk'),
          ]),
          isNull);
      expect(
          matchSong(
              const SongRef(
                  title: 'Get Lucky', artist: 'Daft Punk', durationMs: 369000),
              [track('4', 'Get Lucky', 'Daft Punk', durationMs: 248000)]),
          isNull);
    });
    test('compares titles in other scripts', () {
      expect(
          matchSong(const SongRef(title: 'तुम ही हो', artist: 'अरिजीत सिंह'),
              [track('1', 'केसरिया', 'अरिजीत सिंह')]),
          isNull);
    });
  });

  group('sources', () {
    test('ListenBrainz tries the next recording when one has no data',
        () async {
      final source = ListenBrainzSource(client: MockClient((request) async {
        final id = request.url.queryParameters['recording_mbids'];
        final Object body = id == null
            ? [
                {'recording_mbid': 'one'},
                {'recording_mbid': 'two'}
              ]
            : id == 'one'
                ? <Object>[]
                : [
                    {'recording_name': 'B', 'artist_credit_name': 'C'}
                  ];
        return http.Response(jsonEncode(body), 200);
      }));
      final songs =
          await source.similar(const SongRef(title: 'A', artist: 'X'));
      expect(songs.single.title, 'B');
    });
    test('Last.fm treats an unknown song as empty and a bad key as a failure',
        () async {
      LastFmSource answering(int error) => LastFmSource('k',
          client: MockClient((_) async => http.Response(
              jsonEncode({'error': error, 'message': 'why'}), 200)));
      const seed = SongRef(title: 'A', artist: 'X');
      expect(await answering(6).similar(seed), isEmpty);
      await expectLater(
          answering(10).similar(seed), throwsA(isA<SuggestionFailure>()));
    });
  });

  group('keep playing', () {
    late QueuePlayer player;
    late _Source source;
    late AutoplayController autoplay;
    var now = DateTime(2026);
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      now = DateTime(2026);
      player = QueuePlayer()
        ..now = song('a', title: 'Seed')
        ..onSearch = (q) {
          final title = q.split(' ').first;
          return [track('uri-$title', title, 'Artist')];
        };
      source = _Source()
        ..songs = const [
          SongRef(title: 'One', artist: 'Artist'),
          SongRef(title: 'Seed', artist: 'Artist'),
          SongRef(title: 'Two', artist: 'Artist'),
          SongRef(title: 'One', artist: 'Artist'),
        ];
      autoplay = AutoplayController(
          player: () => player,
          log: (_) {},
          source: (_) => source,
          interval: const Duration(days: 1),
          clock: () => now);
      await autoplay.restore();
    });
    tearDown(() => autoplay.dispose());

    test('does nothing while off, paused, or with enough songs', () async {
      await autoplay.check();
      await autoplay.setEnabled(true);
      player.upNext = [track('1', 'P', 'Q'), track('2', 'R', 'S')];
      await autoplay.check();
      player
        ..upNext = []
        ..now = song('a', playing: false);
      await autoplay.check();
      expect(player.calls, isEmpty);
    });

    test('adds new songs without repeating heard or queued ones', () async {
      await autoplay.setEnabled(true);
      player.upNext = [track('9', 'Two', 'Artist')];
      await autoplay.check();
      expect(player.calls, ['enqueue uri-One']);
      expect(autoplay.problem, isNull);
    });

    test('never suggests a song that was skipped early', () async {
      await autoplay.setEnabled(true);
      source.songs = const [];
      player.now = song('one', title: 'One', progressMs: 5000);
      await autoplay.check();
      player.now = song('b', title: 'Other');
      source.songs = const [
        SongRef(title: 'One', artist: 'Artist'),
        SongRef(title: 'Two', artist: 'Artist')
      ];
      await autoplay.check();
      expect(player.calls, ['enqueue uri-Two']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('autoplay_skipped'), ['one|artist']);
    });

    test('waits before asking again when nothing was found', () async {
      await autoplay.setEnabled(true);
      source.songs = const [];
      await autoplay.check();
      expect(autoplay.problem, contains('Seed'));
      await autoplay.check();
      expect(source.asked, 1);
      now = now.add(const Duration(minutes: 3));
      await autoplay.check();
      expect(source.asked, 2);
    });
  });
}
