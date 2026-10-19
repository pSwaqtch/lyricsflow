/// Verifies connection persistence, ownership, failure recovery, and session isolation.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/playback/models.dart';
import 'package:lyricsflow/playback/music_client.dart';
import 'package:lyricsflow/playback/source_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Player implements MusicClient, CancelableConnection {
  _Player(this.source);
  @override
  final MusicSource source;
  @override
  bool isConfigured = true;
  @override
  String? get unavailableReason => isConfigured ? null : 'Unavailable';
  bool restored = true,
      failRestore = false,
      failPause = false,
      failLogout = false;
  bool chooseAccount = false;
  bool failCancellation = false;
  int pauses = 0, logins = 0;
  Completer<void>? connection;
  @override
  bool get canCancelLogin => true;
  @override
  Future<void> cancelLogin() async {
    if (failCancellation) throw const MusicControlException('Cancel failed');
    if (connection?.isCompleted == false) {
      connection!.completeError(const MusicLoginCancelledException());
    }
  }

  @override
  Future<bool> restore() async {
    if (failRestore) throw const MusicAuthException('Access revoked');
    return restored;
  }

  @override
  Future<void> login({bool chooseAccount = false}) async {
    logins++;
    this.chooseAccount = chooseAccount;
    await connection?.future;
  }

  @override
  Future<void> logout() async {
    if (failLogout) throw const MusicControlException('Disconnect failed');
  }

  @override
  Future<void> pause() async {
    pauses++;
    if (failPause) throw const MusicControlException('Pause failed');
  }

  @override
  Future<MusicAccount?> profile() async => const MusicAccount(name: 'Test');
  @override
  Future<NowPlaying?> nowPlaying() async => null;
  @override
  Future<void> play() async {}
  @override
  Future<void> next() async {}
  @override
  Future<void> previous() async {}
  @override
  Future<void> seek(int positionMs) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<MusicSource, _Player> clients;
  late SourceController sources;
  late List<String> errors;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    clients = {
      for (final source in MusicSource.values) source: _Player(source)
    };
    errors = [];
    sources = SourceController(clients: clients, log: errors.add);
  });
  tearDown(() => sources.dispose());

  test('every source must have a matching client', () {
    expect(() => SourceController(clients: {}, log: errors.add),
        throwsArgumentError);
  });

  test('restores the saved source without connecting other providers',
      () async {
    SharedPreferences.setMockInitialValues({'music_source': 'musicApp'});
    await sources.restore();
    expect(sources.source, MusicSource.musicApp);
    expect(sources.phase, ConnectionPhase.running);
    expect(clients.values.every((p) => p.logins == 0), isTrue);
  });

  test('Apple Music can start without a Spotify client ID', () async {
    clients[MusicSource.spotify]!.isConfigured = false;
    await sources.restore();
    expect(sources.source, MusicSource.appleMusic);
  });

  test('unconfigured sources cannot connect through account settings',
      () async {
    for (final player in clients.values) {
      player.isConfigured = false;
    }
    await sources.restore();
    await sources.login();
    expect(sources.error, 'Unavailable');
    expect(clients.values.every((p) => p.logins == 0), isTrue);
    expect(sources.phase, ConnectionPhase.needsLogin);
  });

  test('authorization failure leaves a visible retryable connection state',
      () async {
    final player = clients[MusicSource.spotify]!..restored = false;
    await sources.restore();
    player.connection = Completer<void>();
    final login = sources.login();
    player.connection!.completeError(const MusicAuthException('Denied'));
    await login;
    expect(sources.phase, ConnectionPhase.needsLogin);
    expect(sources.error, 'Denied');
    expect(sources.busy, isFalse);
    player.connection = null;
    await sources.login();
    expect(sources.phase, ConnectionPhase.running);
    expect(sources.error, isNull);
  });

  test('an unavailable saved provider falls back to a configured source',
      () async {
    SharedPreferences.setMockInitialValues({'music_source': 'appleMusic'});
    clients[MusicSource.appleMusic]!.isConfigured = false;
    await sources.restore();
    expect(sources.source, MusicSource.spotify);
    final epoch = sources.epoch;
    await sources.select(MusicSource.appleMusic);
    expect(sources.epoch, epoch);
    expect(sources.error, 'Unavailable');
    expect(errors, isNotEmpty);
  });

  test('switching pauses only the owned player and invalidates old work',
      () async {
    await sources.restore();
    final spotifyEpoch = sources.epoch;
    await sources.select(MusicSource.appleMusic);
    expect(sources.epoch, greaterThan(spotifyEpoch));
    expect(clients[MusicSource.spotify]!.pauses, 0);
    await sources.select(MusicSource.musicApp);
    expect(clients[MusicSource.appleMusic]!.pauses, 1);
    await sources.select(MusicSource.spotify);
    expect(clients[MusicSource.musicApp]!.pauses, 0);
    expect((await SharedPreferences.getInstance()).getString('music_source'),
        'spotify');
  });

  test('a failed pause retains the active session and switching can be retried',
      () async {
    await sources.restore();
    await sources.select(MusicSource.appleMusic);
    final epoch = sources.epoch;
    clients[MusicSource.appleMusic]!.failPause = true;
    await sources.select(MusicSource.spotify);
    expect(sources.source, MusicSource.appleMusic);
    expect(sources.phase, ConnectionPhase.running);
    expect(sources.epoch, epoch);
    expect(sources.error, 'Pause failed');
    clients[MusicSource.appleMusic]!.failPause = false;
    await sources.select(MusicSource.spotify);
    expect(sources.source, MusicSource.spotify);
    expect(sources.error, isNull);
  });

  test('connection prompts cannot overlap or change source mid-authorization',
      () async {
    final player = clients[MusicSource.spotify]!..restored = false;
    await sources.restore();
    player.connection = Completer<void>();
    final login = sources.login();
    await sources.login();
    await sources.select(MusicSource.appleMusic);
    expect(player.logins, 1);
    expect(sources.source, MusicSource.spotify);
    expect(sources.busy, isTrue);
    player.connection!.complete();
    await login;
    expect(sources.phase, ConnectionPhase.running);
    expect(sources.busy, isFalse);
  });

  test('abandoned browser login can be canceled before selecting Apple Music',
      () async {
    final player = clients[MusicSource.spotify]!..restored = false;
    await sources.restore();
    player.connection = Completer<void>();
    final login = sources.login();
    expect(sources.canCancelLogin, isTrue);
    await sources.cancelLogin();
    await login;
    expect(sources.busy, isFalse);
    expect(sources.error, isNull);
    await sources.select(MusicSource.appleMusic);
    expect(sources.phase, ConnectionPhase.running);
    expect(sources.source, MusicSource.appleMusic);
  });

  test('cancellation failures are surfaced and can be retried', () async {
    final player = clients[MusicSource.spotify]!..restored = false;
    await sources.restore();
    player.connection = Completer<void>();
    player.failCancellation = true;
    final login = sources.login();
    await sources.cancelLogin();
    expect(sources.error, 'Cancel failed');
    expect(errors, hasLength(1));
    player.failCancellation = false;
    await sources.cancelLogin();
    await login;
    expect(sources.error, isNull);
    expect(sources.busy, isFalse);
  });

  test(
      'restore and disconnect errors are visible and never leave loading stuck',
      () async {
    clients[MusicSource.spotify]!.failRestore = true;
    await sources.restore();
    expect(sources.phase, ConnectionPhase.needsLogin);
    expect(sources.error, 'Access revoked');
    await sources.login();
    final epoch = sources.epoch;
    clients[MusicSource.spotify]!.failLogout = true;
    await sources.logout();
    expect(sources.epoch, greaterThan(epoch));
    expect(sources.phase, ConnectionPhase.needsLogin);
    expect(sources.error, 'Disconnect failed');
    expect(sources.busy, isFalse);
    expect(errors, hasLength(2));
  });

  test('explicit account switching opens chooser but expiry does not',
      () async {
    await sources.restore();
    await sources.logout(switchAccount: true);
    expect(clients[MusicSource.spotify]!.chooseAccount, isTrue);
    await sources.logout(expired: true);
    await sources.login();
    expect(clients[MusicSource.spotify]!.chooseAccount, isFalse);
  });
}
