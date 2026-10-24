import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lyricsflow/audio_sync/agent/agent_client.dart';
import 'package:lyricsflow/audio_sync/agent/agent_models.dart';
import 'package:lyricsflow/audio_sync/agent/agent_store.dart';
import 'package:lyricsflow/audio_sync/agent/agents_controller.dart';
import 'package:lyricsflow/audio_sync/failures.dart';

String codeFor(String name, String url, String token) =>
    'lf1:${base64Url.encode(utf8.encode(jsonEncode({
              'n': name,
              'u': url,
              't': token
            }))).replaceAll('=', '')}';

final macCode = codeFor('Mac', 'http://100.78.5.18:7480', 'secret');

const statusJson = {
  'role': 'node',
  'host': 'z-mac.local',
  'os': 'darwin',
  'services': [
    {'name': 'client', 'state': 'running', 'restarts': 0},
    {'name': 'feed', 'state': 'backoff', 'restarts': 3, 'lastError': 'boom'},
  ],
};

class MemoryStore implements AgentStore {
  List<PairedAgent> saved = [];
  @override
  Future<List<PairedAgent>> load() async => saved;
  @override
  Future<void> save(List<PairedAgent> agents) async => saved = agents;
}

http.Response json(Object body, [int code = 200]) =>
    http.Response(jsonEncode(body), code,
        headers: {'content-type': 'application/json'});

void main() {
  group('PairedAgent.fromCode', () {
    test('reads the code the agent prints', () {
      final a = PairedAgent.fromCode('  $macCode\n');
      expect(a.name, 'Mac');
      expect(a.url, Uri.parse('http://100.78.5.18:7480'));
      expect(a.token, 'secret');
    });

    test('rejects anything else with a helpful failure', () {
      for (final bad in [
        '',
        'hello',
        'lf1:%%%',
        'lf1:${base64Url.encode(utf8.encode('{}'))}',
        codeFor('x', 'ftp://h:1', 't'),
        codeFor('x', 'http://u:p@h:1', 't'),
        codeFor('x', 'http://h:1/evil', 't'),
      ]) {
        expect(
            () => PairedAgent.fromCode(bad), throwsA(isA<AudioSyncFailure>()),
            reason: bad);
      }
    });
  });

  group('AgentClient', () {
    final agent = PairedAgent.fromCode(macCode);

    test('sends the token and parses status', () async {
      late http.BaseRequest seen;
      final client =
          AgentClient(agent, client: MockClient.streaming((r, _) async {
        seen = r;
        return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode(statusJson))), 200);
      }));
      final status = await client.status();
      expect(seen.headers['Authorization'], 'Bearer secret');
      expect(seen.url.toString(), 'http://100.78.5.18:7480/v1/status');
      expect(status.services.map((s) => s.state),
          [ServiceState.running, ServiceState.backoff]);
      expect(status.services.last.lastError, 'boom');
    });

    test('maps failures to typed errors', () async {
      Future<AudioSyncFailure> failure(MockClient mock) async {
        try {
          await AgentClient(agent,
                  client: mock, timeout: const Duration(milliseconds: 50))
              .status();
        } on AudioSyncFailure catch (e) {
          return e;
        }
        throw StateError('no failure');
      }

      expect(
          (await failure(MockClient((_) async => json({'error': 'x'}, 401))))
              .kind,
          AudioSyncFailureKind.rejected);
      expect(
          (await failure(
                  MockClient((_) async => throw http.ClientException('down'))))
              .kind,
          AudioSyncFailureKind.connection);
      expect(
          (await failure(MockClient((_) => Completer<http.Response>().future)))
              .kind,
          AudioSyncFailureKind.timeout);
      expect(
          (await failure(MockClient((_) async => http.Response('<html>', 200))))
              .kind,
          AudioSyncFailureKind.protocol);
    });

    test('a reply with the wrong shape is a protocol failure', () async {
      for (final body in [
        {'role': 'node'},
        {
          ...statusJson,
          'services': [
            {'name': 'c', 'state': 'exploding', 'restarts': 0}
          ]
        },
      ]) {
        final client =
            AgentClient(agent, client: MockClient((_) async => json(body)));
        await expectLater(
            client.status(),
            throwsA(isA<AudioSyncFailure>()
                .having((e) => e.kind, 'kind', AudioSyncFailureKind.protocol)));
      }
    });

    test('outputs is null when the device cannot switch', () async {
      final client = AgentClient(agent,
          client: MockClient((_) async => json({'error': 'nope'}, 501)));
      expect(await client.outputs(), isNull);
    });
  });

  group('AgentsController', () {
    late MemoryStore store;
    late List<String> calls;

    AgentsController build({bool down = false}) {
      calls = [];
      return AgentsController(
          store: store,
          clientFor: (agent) =>
              AgentClient(agent, client: MockClient((r) async {
                calls.add('${r.method} ${r.url.path}');
                if (down) throw http.ClientException('down');
                if (r.url.path == '/v1/status') return json(statusJson);
                if (r.url.path == '/v1/outputs' || r.url.path == '/v1/output') {
                  return json({
                    'current': 'Speakers',
                    'available': ['Speakers', 'Headphones']
                  });
                }
                return json({'name': 'client'}, 202);
              })));
    }

    setUp(() => store = MemoryStore());

    test('pairing saves the device and loads its state', () async {
      final c = build();
      await c.pair(macCode);
      expect(store.saved.single.name, 'Mac');
      expect(c.entries.single.online, isTrue);
      expect(c.entries.single.outputs!.available, contains('Headphones'));
      expect(c.messageIsError, isFalse);
    });

    test('a bad code or a duplicate adds nothing', () async {
      final c = build();
      await c.pair('nonsense');
      expect(c.entries, isEmpty);
      expect(c.messageIsError, isTrue);
      await c.pair(macCode);
      await c.pair(macCode);
      expect(c.entries, hasLength(1));
      expect(c.message, contains('already paired'));
    });

    test('an unreachable device shows as offline, not removed', () async {
      store.saved = [PairedAgent.fromCode(macCode)];
      final c = build(down: true);
      await c.load();
      expect(c.entries.single.online, isFalse);
      expect(c.entries.single.error, contains('Can’t reach'));
    });

    test('restart and output call the agent, then refresh', () async {
      final c = build();
      await c.pair(macCode);
      calls.clear();
      await c.act(c.entries.single, 'client', ServiceAction.restart);
      expect(calls.first, 'POST /v1/services/client/restart');
      expect(calls, contains('GET /v1/status'));
      expect(c.message, 'Restarted client on Mac.');
      await c.setOutput(c.entries.single, 'Headphones');
      expect(calls, contains('POST /v1/output'));
    });

    test('remove forgets the device', () async {
      final c = build();
      await c.pair(macCode);
      await c.remove(c.entries.single);
      expect(c.entries, isEmpty);
      expect(store.saved, isEmpty);
    });
  });
}
