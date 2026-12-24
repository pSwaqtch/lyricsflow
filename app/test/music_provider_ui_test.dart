/// Verifies source selection and Apple catalog search/play/error behavior.
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/apple_music/catalog_search.dart';
import 'package:lyricsflow/playback/models.dart';
import 'package:lyricsflow/playback/music_client.dart';
import 'package:lyricsflow/playback/provider_picker.dart';

import 'support/remote_fakes.dart';

class _SearchClient implements SearchClient {
  String? query, played;
  Completer<void>? playCompletion;
  bool failSearch = false, failPlay = false;
  @override
  Future<List<TrackSummary>> search(String query) async {
    this.query = query;
    if (failSearch) throw const MusicControlException('Catalog unavailable');
    return const [
      TrackSummary(
          uri: '123', title: 'A song', artist: 'An artist', durationMs: 60000)
    ];
  }

  @override
  Future<void> playTrack(String trackUri, {String? contextUri}) async {
    await playCompletion?.future;
    if (failPlay) throw const MusicControlException('Subscription required');
    played = trackUri;
  }
}

void main() {
  testWidgets('all three sources are selectable on Apple platforms',
      (tester) async {
    MusicSource? selected;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ProviderPicker(
                selected: MusicSource.spotify,
                appleMusicAvailable: true,
                onChanged: (source) => selected = source))));
    await tester.tap(find.text(MusicSource.appleMusic.label));
    expect(selected, MusicSource.appleMusic);
    await tester.tap(find.text(MusicSource.musicApp.label));
    expect(selected, MusicSource.musicApp);
  });

  testWidgets(
      'unsupported Apple choices are visible and disabled on a phone layout',
      (tester) async {
    tester.view.physicalSize = const Size(420, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MusicSource? selected;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ProviderPicker(
                selected: MusicSource.spotify,
                appleMusicAvailable: false,
                onChanged: (source) => selected = source))));
    await tester.tap(find.text(MusicSource.appleMusic.label));
    expect(selected, isNull);
    expect(find.textContaining('require macOS or iOS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Future<void> open(
      WidgetTester tester, _SearchClient client, VoidCallback played) async {
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) =>
                            CatalogSearch(client: client, onPlayed: played)),
                    child: const Text('Open'))))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'search results play through the selected provider and close on success',
      (tester) async {
    final client = _SearchClient();
    var played = false;
    await open(tester, client, () => played = true);
    await tester.enterText(find.byType(TextField), 'Artist');
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(client.query, 'Artist');
    await tester.tap(find.text('A song'));
    await tester.pumpAndSettle();
    expect(client.played, '123');
    expect(played, isTrue);
    expect(find.byType(CatalogSearch), findsNothing);
  });

  testWidgets('catalog and playback errors remain visible and retryable',
      (tester) async {
    final client = _SearchClient()..failSearch = true;
    await open(tester, client, () {});
    await tester.enterText(find.byType(TextField), 'Artist');
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(find.text('Catalog unavailable'), findsOneWidget);
    client.failSearch = false;
    client.failPlay = true;
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A song'));
    await tester.pumpAndSettle();
    expect(find.text('Subscription required'), findsOneWidget);
    expect(find.byType(CatalogSearch), findsOneWidget);
  });

  testWidgets('a pending play cannot be dismissed before it finishes',
      (tester) async {
    final client = _SearchClient()..playCompletion = Completer<void>();
    await open(tester, client, () {});
    await tester.enterText(find.byType(TextField), 'Artist');
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A song'));
    await tester.pump();
    expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Close'))
            .onPressed,
        isNull);
    await Navigator.of(tester.element(find.byType(CatalogSearch))).maybePop();
    await tester.pump();
    expect(find.byType(CatalogSearch), findsOneWidget);
    client.playCompletion!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(CatalogSearch), findsNothing);
  });

  testWidgets('catalog remains usable on a phone with the keyboard open',
      (tester) async {
    tester.view.physicalSize = const Size(420, 820);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    addTearDown(tester.view.reset);
    await open(tester, _SearchClient(), () {});
    await tester.enterText(find.byType(TextField), 'Artist');
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(find.text('A song'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('joining another device needs no Apple platform', (tester) async {
    MusicSource? selected;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ProviderPicker(
                selected: MusicSource.spotify,
                appleMusicAvailable: false,
                onChanged: (source) => selected = source))));
    await tester.tap(find.text(MusicSource.remote.label));
    expect(selected, MusicSource.remote);
  });

  testWidgets('songs can be queued and playlists started from the dialog',
      (tester) async {
    final player = QueuePlayer()
      ..onSearch = (_) => [track('7', 'Found', 'Artist')];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: CatalogSearch(client: player, onPlayed: () {}))));
    await tester.pumpAndSettle();
    expect(find.text('Your playlists'), findsOneWidget);
    expect(find.text('Evening'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'found');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add to queue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play next'));
    await tester.pumpAndSettle();
    expect(player.calls, ['enqueue 7 next']);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
