/// The joining and sharing screens fit a phone and a desktop window.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/remote/discovery.dart';
import 'package:lyricsflow/remote/host_service.dart';
import 'package:lyricsflow/remote/remote_client.dart';
import 'package:lyricsflow/remote/ui/join_host.dart';
import 'package:lyricsflow/remote/ui/player_section.dart';
import 'package:lyricsflow/suggestions/autoplay.dart';
import 'package:lyricsflow/together/together_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/remote_fakes.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in const [Size(390, 844), Size(1200, 800)]) {
    testWidgets('sharing, speakers and keep playing fit $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final host = HostService(
          player: () => null,
          outputDelayMs: () => 0,
          discovery: NoDiscovery(),
          log: (_) {},
          name: 'Mac');
      final together =
          TogetherController(log: (_) {}, isPlaying: () async => false);
      final autoplay = AutoplayController(player: () => null, log: (_) {});
      addTearDown(host.dispose);
      addTearDown(together.dispose);
      addTearDown(autoplay.dispose);
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
              body: PlayerSection(
                  autoplay: autoplay, host: host, together: together))));
      await tester.pump();
      expect(find.text('Control from other devices'), findsOneWidget);
      expect(find.text('Play on several speakers'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Keep playing'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a found device can be picked instead of typing an address',
      (tester) async {
    final discovery = NoDiscovery()
      ..found = const [
        FoundHost(id: '1', name: 'Studio Mac', address: '10.0.0.2', port: 7490)
      ];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: JoinHost(
                    client: RemoteClient(
                        store: MemoryHostStore(), discovery: discovery),
                    onJoined: () {})))));
    await tester.pump();
    expect(find.text('Or type its address'), findsOneWidget);
    await tester.tap(find.text('Studio Mac'));
    await tester.pump();
    expect(find.text('Or type its address'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
