/// Verifies lyric timing against the listening room without real clocks or servers.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/audio_sync/audio_sync.dart';
import 'package:lyricsflow/playback/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

NowPlaying _track(
        {int progressMs = 10000,
        bool isPlaying = true,
        required int Function() elapsed}) =>
    NowPlaying(
        id: 'id',
        title: 'Song',
        artist: 'Artist',
        album: '',
        durationMs: 200000,
        progressMs: progressMs,
        isPlaying: isPlaying,
        deviceId: 'receiver',
        elapsedMilliseconds: elapsed);

final _endpoint = SnapcastEndpoint(host: 'mac.local');

SnapcastConnectionState _server(
        {String streamId = 'Spotify',
        SnapcastConnectionPhase phase = SnapcastConnectionPhase.ready,
        SnapcastEndpoint? endpoint}) =>
    SnapcastConnectionState(
        phase: phase,
        endpoint: endpoint ?? _endpoint,
        snapshot: SnapcastSnapshot(
            serverName: 'mac',
            serverVersion: '0.31.0',
            groups: [
              SnapcastGroup(
                  id: 'living',
                  name: 'Living room',
                  streamId: streamId,
                  muted: false,
                  receivers: const [])
            ],
            streams: const []));

final _configuration = AudioSyncConfiguration(
    endpoint: _endpoint,
    spotifyRoutes: {'Spotify': 'receiver', 'Kitchen': 'kitchen-receiver'});

final _calibration = ListeningCalibration(listeningGroupId: 'living')
    .withDelay('Spotify', 'living', 600)
    .withDelay('Kitchen', 'living', 900);

int _delay(
        {SnapcastConnectionState? server,
        AudioSyncConfiguration? configuration,
        ListeningCalibration? calibration,
        String? activeDeviceId = 'receiver'}) =>
    listeningDelayMs(
        server: server ?? _server(),
        configuration: configuration ?? _configuration,
        calibration: calibration ?? _calibration,
        activeDeviceId: activeDeviceId);

void main() {
  group('audible position', () {
    test('playing output lags the source by the delay; seeks use source time',
        () {
      final track = _track(elapsed: () => 500);
      expect(track.positionMs, 10500);
      expect(track.audibleMs(600), 9900);
      expect(track.audibleMs(0), track.positionMs);
    });

    test('a new track holds at its start until the buffer reaches the output',
        () {
      var elapsed = 0;
      final track = _track(progressMs: 100, elapsed: () => elapsed);
      expect(track.audibleMs(600), 0);
      elapsed = 700;
      expect(track.audibleMs(600), 200);
    });

    test('after a pause the output drains up to the paused source position',
        () {
      var elapsed = 0;
      final track = _track(isPlaying: false, elapsed: () => elapsed);
      expect(track.audibleMs(600), 9400);
      elapsed = 250;
      expect(track.audibleMs(600), 9650);
      elapsed = 5000;
      expect(track.audibleMs(600), 10000);
    });

    test('extrapolation stops when polls stop arriving', () {
      var elapsed = 0;
      final track = _track(progressMs: 0, elapsed: () => elapsed);
      elapsed = 60000;
      expect(track.positionMs, NowPlaying.maxExtrapolationMs);
    });
  });

  group('listening delay', () {
    test('applies when the listening room plays the active Spotify device', () {
      expect(_delay(), 600);
    });

    test('is kept per source stream of the room', () {
      expect(
          _delay(
              server: _server(streamId: 'Kitchen'),
              activeDeviceId: 'kitchen-receiver'),
          900);
    });

    test('keeps normal timing for any other route', () {
      expect(_delay(activeDeviceId: 'phone'), 0, reason: 'other device');
      expect(_delay(activeDeviceId: null), 0, reason: 'not Spotify');
      expect(_delay(calibration: _calibration.withListeningGroup(null)), 0,
          reason: 'controller only');
      expect(
          _delay(server: _server(phase: SnapcastConnectionPhase.disconnected)),
          0,
          reason: 'stale server');
      expect(_delay(server: _server(endpoint: SnapcastEndpoint(host: 'pc'))), 0,
          reason: 'other server');
      expect(_delay(server: _server(streamId: 'AirPlay')), 0,
          reason: 'room on an unbound stream');
      expect(_delay(calibration: _calibration.withListeningGroup('kitchen')), 0,
          reason: 'listening room missing');
    });
  });

  group('calibration', () {
    test('rejects delays outside the supported range', () {
      expect(() => ListeningCalibration().withDelay('s', 'g', -1),
          throwsA(isA<AudioSyncFailure>()));
      expect(
          () => ListeningCalibration()
              .withDelay('s', 'g', ListeningCalibration.maximumDelayMs + 1),
          throwsA(isA<AudioSyncFailure>()));
    });

    test('is stored per server and survives a reload', () async {
      SharedPreferences.setMockInitialValues({});
      final store = PreferencesCalibrationStore();
      await store.save(_endpoint, _calibration);
      final other = SnapcastEndpoint(host: 'pc');
      await store.save(other, ListeningCalibration(listeningGroupId: 'desk'));

      final loaded = await store.load(_endpoint);
      expect(loaded.listeningGroupId, 'living');
      expect(loaded.delayFor('Spotify', 'living'), 600);
      expect(loaded.delayFor('Kitchen', 'living'), 900);
      expect((await store.load(other)).listeningGroupId, 'desk');
    });

    test('unreadable data falls back to normal timing', () async {
      SharedPreferences.setMockInitialValues(
          {PreferencesCalibrationStore.preferenceKey: '{not json'});
      final loaded = await PreferencesCalibrationStore().load(_endpoint);
      expect(loaded.listeningGroupId, isNull);
      expect(loaded.delays, isEmpty);
    });
  });
}
