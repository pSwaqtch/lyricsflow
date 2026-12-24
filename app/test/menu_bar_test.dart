/// The menu bar item must work from fresh state, as the window may be closed.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/menu_bar.dart';
import 'package:lyricsflow/playback/models.dart';
import 'package:lyricsflow/playback/music_client.dart';

class _Player implements MusicClient {
  bool playing = true, fails = false;
  final calls = <String>[];

  @override
  Future<NowPlaying?> nowPlaying() async {
    if (fails) throw const MusicControlException('offline');
    return NowPlaying(
        id: 'a',
        title: 'Clocks',
        artist: 'Coldplay',
        album: '',
        durationMs: 1000,
        progressMs: 0,
        isPlaying: playing);
  }

  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('shows the song and toggles from what is really playing', () async {
    final player = _Player();
    final menu = StatusMenuHandler(player: () => player, together: null);
    final state = await menu.handle('state') as Map;
    expect(state['song'], 'Clocks – Coldplay');
    expect(state['playing'], isTrue);
    await menu.handle('playPause');
    player.playing = false;
    await menu.handle('playPause');
    expect(player.calls, ['pause', 'play']);
  });

  test('still opens without a player, or when it does not answer', () async {
    final none = await StatusMenuHandler(player: () => null, together: null)
        .handle('state') as Map;
    expect(none['connected'], isFalse);
    final player = _Player()..fails = true;
    final state = await StatusMenuHandler(player: () => player, together: null)
        .handle('state') as Map;
    expect(state['connected'], isTrue);
    expect(state['song'], isNull);
  });
}
