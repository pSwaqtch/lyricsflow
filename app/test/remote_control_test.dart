/// Runs a real host on loopback and controls it with the real client.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lyricsflow/playback/music_client.dart';
import 'package:lyricsflow/remote/discovery.dart';
import 'package:lyricsflow/remote/host_service.dart';
import 'package:lyricsflow/remote/protocol.dart';
import 'package:lyricsflow/remote/remote_client.dart';
import 'package:lyricsflow/remote/ui/join_host.dart';
import 'package:lyricsflow/together/speaker_here.dart';
import 'package:lyricsflow_musickit/lyricsflow_musickit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/remote_fakes.dart';

void main() {
  late HostService host;
  late RemoteClient remote;
  late MemoryHostStore store;
  late NoDiscovery discovery;
  MusicClient? player;
  var delay = 0;
  final speakerCalls = <bool?>[];
  Map<String, Object?> speakerState = {'phase': 'on'};
  var now = DateTime(2026);

  int port() => Uri.parse(host.webAddresses.first).port;
  Uri at(String path) => Uri.parse('http://127.0.0.1:${port()}$path');

  Future<void> join() async {
    host.startPairing();
    await remote.pair(
        address: '127.0.0.1',
        port: port(),
        code: host.pairingCode!,
        deviceName: 'Phone');
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    player = QueuePlayer()..now = song('a');
    delay = 0;
    now = DateTime(2026);
    discovery = NoDiscovery();
    host = HostService(
        player: () => player,
        outputDelayMs: () => delay,
        discovery: discovery,
        log: (_) {},
        port: 0,
        name: 'Mac',
        clock: () => now,
        speakers: (on) async {
          speakerCalls.add(on);
          return speakerState;
        },
        fetchLyrics: (_) async => const []);
    await host.setEnabled(true);
    store = MemoryHostStore();
    remote = RemoteClient(
        store: store,
        discovery: discovery,
        timeout: const Duration(seconds: 2));
  });
  tearDown(() => host.dispose());

  test('a paired device sees the song and controls playback', () async {
    delay = 400;
    await join();
    final seen = (await remote.nowPlaying())!;
    expect(seen.id, 'a');
    expect(seen.positionMs, inInclusiveRange(60000, 61500));
    expect(remote.outputDelayMs, 400);
    await remote.pause();
    await remote.seek(1234);
    await remote.enqueue('x', next: true);
    await remote.move('q1', before: 'q2');
    await remote.playCollection('p1');
    expect((player as QueuePlayer).calls, [
      'pause', 'seek 1234', 'enqueue x next', 'move q1 before q2', //
      'playCollection p1'
    ]);
    expect((await remote.collections()).single.title, 'Evening');
  });

  test('unpaired and removed devices are refused', () async {
    final response =
        await http.post(at(callPath), body: jsonEncode({'method': 'pause'}));
    expect(response.statusCode, 401);
    expect((player as QueuePlayer).calls, isEmpty);
    await join();
    await host.remove(host.devices.single);
    await expectLater(remote.pause(), throwsA(isA<MusicAuthException>()));
    expect((player as QueuePlayer).calls, isEmpty);
  });

  test('a code works once, expires, and dies after too many guesses', () async {
    Future<void> attempt(String code) => remote.pair(
        address: '127.0.0.1', port: port(), code: code, deviceName: 'Phone');
    host.startPairing();
    final used = host.pairingCode!;
    await attempt(used);
    await expectLater(attempt(used), throwsA(isA<MusicControlException>()));

    host.startPairing();
    final expired = host.pairingCode!;
    now = now.add(HostService.codeLifetime);
    await expectLater(attempt(expired), throwsA(isA<MusicControlException>()));

    host.startPairing();
    final right = host.pairingCode!;
    final wrong = right == '000000' ? '000001' : '000000';
    for (var i = 0; i < HostService.maxAttempts; i++) {
      await expectLater(attempt(wrong), throwsA(isA<MusicControlException>()));
    }
    await expectLater(attempt(right), throwsA(isA<MusicControlException>()));
    expect(host.devices, hasLength(1));
  });

  test('tokens are stored only as hashes and survive a restart', () async {
    await join();
    final saved =
        (await SharedPreferences.getInstance()).getString('remote_host')!;
    expect(saved, isNot(contains(store.value!.token)));
    await host.setEnabled(false);
    await host.setEnabled(true);
    store.value = store.value!.at('127.0.0.1', port());
    final again = RemoteClient(store: store, discovery: discovery);
    expect(await again.restore(), isTrue);
    expect((await again.nowPlaying())!.id, 'a');
  });

  test('several remotes share one read of the player', () async {
    await join();
    await Future.wait([for (var i = 0; i < 5; i++) remote.nowPlaying()]);
    expect((player as QueuePlayer).reads, 1);
    await remote.next();
    await remote.nowPlaying();
    expect((player as QueuePlayer).reads, 2);
  });

  test('a player without search explains what is needed', () async {
    player = BasicPlayer()..now = song('a');
    await join();
    await expectLater(
        remote.search('x'),
        throwsA(isA<MusicControlException>().having((e) => e.message, 'message',
            contains(MusicSource.appleMusic.label))));
    expect(await remote.queue(), isEmpty);
    player = null;
    await expectLater(
        remote.nowPlaying(), throwsA(isA<MusicControlException>()));
  });

  test('embedded covers travel as a link, not with every poll', () async {
    final art = 'data:image/png;base64,${base64Encode([1, 2, 3])}';
    (player as QueuePlayer).now = song('a', art: art);
    await join();
    final url = Uri.parse((await remote.nowPlaying())!.artUrl!);
    expect(url.path, startsWith(artPath));
    final response = await http.get(url);
    expect(response.headers['content-type'], 'image/png');
    expect(response.bodyBytes, [1, 2, 3]);
  });

  test('an unreachable host is reported, then found at its new address',
      () async {
    await join();
    final real = store.value!;
    store.value = real.at('127.0.0.1', 1);
    final moved = RemoteClient(store: store, discovery: discovery);
    discovery.found = [
      FoundHost(id: real.id, name: 'Mac', address: '127.0.0.1', port: real.port)
    ];
    await moved.restore();
    await expectLater(
        moved.nowPlaying(), throwsA(isA<MusicControlException>()));
    expect(moved.problem.value, contains('Can’t reach Mac'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect((await moved.nowPlaying())!.id, 'a');
    expect(moved.problem.value, isNull);
  });

  test('several speakers can be switched by paired devices only', () async {
    Future<http.Response> call(String token, Object? on) =>
        http.post(at(callPath),
            headers: {'Authorization': 'Bearer $token'},
            body: jsonEncode({'method': 'speakers', 'on': on}));
    speakerCalls.clear();
    expect((await call('wrong', true)).statusCode, 401);
    expect(speakerCalls, isEmpty);
    await join();
    final token = (await store.load())!.token;
    expect(jsonDecode((await call(token, true)).body), {
      'result': {'phase': 'on'}
    });
    await call(token, null);
    expect(speakerCalls, [true, null]);
  });

  test('a phone plays along only once the host sends its sound', () async {
    final native = <MethodCall>[];
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    HttpOverrides.global = null; // the binding blocks real connections
    messenger.setMockMethodCallHandler(musicKitChannel, (call) async {
      native.add(call);
      return null;
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(musicKitChannel, null));
    addTearDown(() => speakerState = {'phase': 'on'});
    await join();
    final speaker = SpeakerHere(joined: () => remote, deviceName: 'Test phone');
    addTearDown(speaker.dispose);
    speakerState = {'phase': 'off', 'message': 'No permission.'};
    await speaker.setOn(true);
    expect((speaker.on, speaker.error), (false, 'No permission.'));
    expect(native, isEmpty);

    speakerState = {'phase': 'on'};
    await speaker.setOn(true);
    expect((speaker.on, speaker.error), (true, null));
    expect(
        native.single.arguments, {'host': '127.0.0.1', 'name': 'Test phone'});
    await speaker.setOn(false);
    expect(native.last.method, 'speakerStop');
  });

  test('bad requests are refused without failing', () async {
    await join();
    final headers = {'Authorization': 'Bearer ${store.value!.token}'};
    Future<int> send(String body) async =>
        (await http.post(at(callPath), headers: headers, body: body))
            .statusCode;
    expect(await send('not json'), 400);
    expect(await send('{"method":"seek","positionMs":"soon"}'), 400);
    expect(await send('{"method":"format-disk"}'), 404);
    expect(await send('x' * 20000), 413);
    expect((await http.get(at('/'))).body, contains('<title>Lyricsflow'));
  });

  test('addresses are read with or without scheme and port', () {
    expect(parseHostAddress('192.168.1.20'),
        (host: '192.168.1.20', port: remotePort));
    expect(parseHostAddress(' http://mac.local:81/ '),
        (host: 'mac.local', port: 81));
    expect(parseHostAddress(''), isNull);
    expect(parseHostAddress('http://'), isNull);
  });
}
