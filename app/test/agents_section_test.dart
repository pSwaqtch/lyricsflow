import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lyricsflow/audio_sync/agent/agent_client.dart';
import 'package:lyricsflow/audio_sync/agent/agent_models.dart';
import 'package:lyricsflow/audio_sync/agent/agent_store.dart';
import 'package:lyricsflow/audio_sync/agent/agents_controller.dart';
import 'package:lyricsflow/audio_sync/ui/agents_section.dart';

import 'agent_test.dart' show codeFor, statusJson;
import 'dart:convert';

class _Store implements AgentStore {
  _Store(this.agents);
  List<PairedAgent> agents;
  @override
  Future<List<PairedAgent>> load() async => agents;
  @override
  Future<void> save(List<PairedAgent> a) async => agents = a;
}

AgentsController controller({required bool reachable, int agents = 1}) =>
    AgentsController(
        store: _Store([
          for (var i = 0; i < agents; i++)
            PairedAgent.fromCode(
                codeFor('Device $i', 'http://100.0.0.$i:7480', 't'))
        ]),
        clientFor: (a) => AgentClient(a, client: MockClient((r) async {
              if (!reachable) throw http.ClientException('down');
              if (r.url.path == '/v1/status') {
                return http.Response(jsonEncode(statusJson), 200);
              }
              return http.Response(
                  jsonEncode({
                    'current': 'Speakers',
                    'available': ['Speakers', 'WH-CH720N']
                  }),
                  200);
            })));

Future<void> show(WidgetTester tester, AgentsController c, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: AgentsSection(controller: c))));
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [const Size(1400, 900), const Size(420, 820)]) {
    testWidgets('renders devices without layout errors at $size',
        (tester) async {
      final c = controller(reachable: true, agents: 2);
      await tester.runAsync(c.load);
      await show(tester, c, size);
      expect(find.text('Device 0'), findsOneWidget);
      expect(find.text('Speaker'), findsWidgets);
      expect(find.text('Apple Music AirPlay'), findsWidgets);
      expect(find.text('Plays on'), findsWidgets);
    });
  }

  testWidgets('an unreachable device is shown offline with controls disabled',
      (tester) async {
    final c = controller(reachable: false);
    await tester.runAsync(c.load);
    await show(tester, c, const Size(900, 700));
    expect(find.textContaining('Can’t reach Device 0'), findsOneWidget);
    expect(find.text('Plays on'), findsNothing);
  });

  testWidgets('with no devices it explains how to pair', (tester) async {
    final c = controller(reachable: true, agents: 0);
    await show(tester, c, const Size(900, 700));
    expect(find.textContaining('lyricsflowd pair'), findsOneWidget);
  });
}
