/// Verifies provider switching and catalog keyboard isolation in the complete screen.
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/apple_music/apple_music_client.dart';
import 'package:lyricsflow/main.dart';
import 'package:lyricsflow/panels.dart';
import 'package:lyricsflow/playback/music_client.dart';
import 'package:lyricsflow/settings.dart';
import 'package:lyricsflow/spotify.dart';
import 'package:lyricsflow/remote/remote_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/remote_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/screen/music');
  const windows = MethodChannel('window_manager');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> commands;
  Completer<Object?>? delayedSnapshot;

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'music_source': 'appleMusic',
      'connected_appleMusic': true,
      'connected_musicApp': true,
    });
    commands = [];
    delayedSnapshot = null;
    messenger.setMockMethodCallHandler(windows, (_) async => false);
    messenger.setMockMethodCallHandler(channel, (call) async {
      commands.add(call);
      return switch (call.method) {
        'restore' => true,
        'profile' => {'name': 'Test Apple Music', 'canControlPlayback': true},
        'nowPlaying' when (call.arguments as Map)['mode'] == 'appleMusic' =>
          delayedSnapshot == null ? null : await delayedSnapshot!.future,
        'queue' || 'recent' || 'search' => [],
        _ => null,
      };
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(windows, null);
  });

  Future<void> open(WidgetTester tester) async {
    final settings = SettingsController(const Settings(
        startFullScreen: false,
        keepAwake: false,
        background: BackgroundMode.black));
    addTearDown(settings.dispose);
    await tester.pumpWidget(AppSettings(
        controller: settings,
        child: MaterialApp(
            home: LyricsScreen(settings: settings, clients: {
          MusicSource.spotify: SpotifyClient(),
          MusicSource.appleMusic:
              AppleMusicClient(channel: channel, supported: true),
          MusicSource.musicApp:
              MacMusicAppClient(channel: channel, supported: true),
          MusicSource.remote:
              RemoteClient(store: MemoryHostStore(), discovery: NoDiscovery()),
        }))));
    await tester.pumpAndSettle();
  }

  testWidgets('typing space in catalog search does not control playback',
      (tester) async {
    await open(tester);
    await tester.tap(find.text('Search Apple Music').first);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(commands.where((c) => c.method == 'play' || c.method == 'pause'),
        isEmpty);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'switching polls the new player immediately and drops the old response',
      (tester) async {
    delayedSnapshot = Completer<Object?>();
    await open(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Account').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(MusicSource.musicApp.label));
    await tester.pumpAndSettle();
    expect(
        commands.any((c) =>
            c.method == 'nowPlaying' &&
            (c.arguments as Map)['mode'] == 'musicApp'),
        isTrue);
    expect(commands.where((c) => c.method == 'pause'), hasLength(1));
    delayedSnapshot!.complete({
      'id': 'old',
      'title': 'Stale song',
      'artist': 'Old',
      'durationMs': 60000,
      'progressMs': 0,
      'isPlaying': true
    });
    await tester.pumpAndSettle();
    expect(tester.widget<NowPlayingPanel>(find.byType(NowPlayingPanel)).now,
        isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
