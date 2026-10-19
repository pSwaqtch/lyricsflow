/// Verifies Apple authorization, source isolation, metadata, capabilities, and errors.
library;

import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/apple_music/apple_music_client.dart';
import 'package:lyricsflow/playback/music_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/lyricsflow/musickit');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late Object? Function(MethodCall) respond;
  final song = <String, Object>{
    'id': '123',
    'uri': '123',
    'title': 'Song',
    'artist': 'Artist',
    'album': 'Album',
    'durationMs': 120000,
    'progressMs': 1000,
    'isPlaying': true,
    'artUrl': 'https://example.com/art.jpg'
  };

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    respond = (_) => null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return respond(call);
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  AppleMusicClient client() =>
      AppleMusicClient(channel: channel, supported: true);

  test('unavailable platforms do not contact a missing native plugin',
      () async {
    final player = AppleMusicClient(channel: channel, supported: false);
    expect(await player.restore(), isFalse);
    expect(player.unavailableReason, contains('macOS'));
    await expectLater(player.login(), throwsA(isA<MusicControlException>()));
    expect(calls, isEmpty);
  });

  test('restore never asks for permission before an explicit connection',
      () async {
    expect(await client().restore(), isFalse);
    expect(calls, isEmpty);
  });

  test('connection is persisted per mode and disconnect clears it', () async {
    respond = (call) =>
        call.method == 'connect' || call.method == 'restore' ? true : null;
    final player = client();
    await player.login();
    expect(await player.restore(), isTrue);
    final follow = MacMusicAppClient(channel: channel, supported: true);
    expect(await follow.restore(), isFalse);
    await player.logout();
    expect(await player.restore(), isFalse);
    expect(
        calls.every((call) => (call.arguments as Map)['mode'] == 'appleMusic'),
        isTrue);
  });

  test('denied authorization is surfaced and is never persisted', () async {
    respond = (_) => false;
    final player = client();
    await expectLater(player.login(), throwsA(isA<MusicAuthException>()));
    expect(await player.restore(), isFalse);
  });

  test('revoked permission and command failures retain useful error messages',
      () async {
    respond = (_) => throw PlatformException(
        code: 'permission_denied', message: 'Access revoked');
    await expectLater(
        client().nowPlaying(),
        throwsA(isA<MusicAuthException>()
            .having((e) => e.message, 'message', 'Access revoked')));
    respond = (_) => throw PlatformException(
        code: 'apple_music_error', message: 'Song unavailable');
    await expectLater(
        client().play(),
        throwsA(isA<MusicControlException>()
            .having((e) => e.message, 'message', 'Song unavailable')));
  });

  test('missing native registration gives a rebuild error', () async {
    messenger.setMockMethodCallHandler(channel, null);
    await expectLater(
        client().play(),
        throwsA(isA<MusicControlException>()
            .having((e) => e.message, 'message', contains('Rebuild'))));
  });

  testWidgets('unresponsive native commands report a bounded timeout',
      (tester) async {
    final response = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (_) => response.future);
    final player = AppleMusicClient(
        channel: channel,
        supported: true,
        commandTimeout: const Duration(seconds: 1));
    final pending = expectLater(
        player.play(),
        throwsA(isA<MusicControlException>()
            .having((e) => e.message, 'message', contains('did not respond'))));
    await tester.pump(const Duration(seconds: 1));
    await pending;
    response.complete(null);
    await tester.pump();
  });

  test('native metadata feeds the same lyric model as Spotify', () async {
    respond = (_) => song;
    final now = await client().nowPlaying();
    expect(now!.id, 'apple:123');
    expect(now.title, 'Song');
    expect(now.artist, 'Artist');
    expect(now.durationMs, 120000);
    expect(now.artUrl, 'https://example.com/art.jpg');
    expect(now.volumePercent, isNull);
    respond = (_) => null;
    expect(await client().nowPlaying(), isNull);
  });

  test('account subscription capability is explicit', () async {
    respond = (_) => {
          'name': 'Apple Music',
          'canControlPlayback': false,
          'planLabel': 'Subscription required'
        };
    final account = await client().profile();
    expect(account!.canControlPlayback, isFalse);
    expect(account.planLabel, 'Subscription required');
    respond = (_) => null;
    await expectLater(client().profile(), throwsFormatException);
  });

  test('blank catalog queries do not issue requests and results are playable',
      () async {
    final player = client();
    expect(await player.search('  '), isEmpty);
    expect(calls, isEmpty);
    respond = (call) =>
        ['search', 'queue', 'recent'].contains(call.method) ? [song] : null;
    final results = await player.search(' Artist ');
    expect(results.single.uri, '123');
    expect((calls.last.arguments as Map)['query'], 'Artist');
    expect((await player.queue()).single.title, 'Song');
    expect((await player.recentlyPlayed(limit: 1)).single.artist, 'Artist');
    await player.playTrack(results.single.uri);
    expect((calls.last.arguments as Map)['uri'], '123');
    await player.skip(1);
    expect((calls.last.arguments as Map)['count'], 1);
  });

  test('transport and local Music app volume target the selected player',
      () async {
    final player = MacMusicAppClient(channel: channel, supported: true);
    await player.play();
    await player.pause();
    await player.next();
    await player.previous();
    await player.seek(-1);
    await player.setVolume(120);
    expect(calls.map((call) => call.method),
        ['play', 'pause', 'next', 'previous', 'seek', 'volume']);
    expect(calls.every((call) => (call.arguments as Map)['mode'] == 'musicApp'),
        isTrue);
    expect((calls[4].arguments as Map)['positionMs'], 0);
    expect((calls[5].arguments as Map)['percent'], 100);
    expect(player, isNot(isA<QueueClient>()));
    expect(client(), isNot(isA<VolumeClient>()));
  });
}
