/// Verifies playback extrapolation and artwork handling without real clocks or IO.
library;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyricsflow/playback/artwork.dart';
import 'package:lyricsflow/playback/models.dart';

void main() {
  test('playing position follows an injected clock and stops at track duration',
      () {
    var elapsed = 200;
    final track = NowPlaying(
        id: 'id',
        title: 'Song',
        artist: 'Artist',
        album: '',
        durationMs: 2000,
        progressMs: 1000,
        isPlaying: true,
        elapsedMilliseconds: () => elapsed);
    expect(track.positionMs, 1200);
    elapsed = 2000;
    expect(track.positionMs, 2000);
  });

  test('paused and negative positions are stable and bounded', () {
    final track = NowPlaying(
        id: 'id',
        title: 'Song',
        artist: 'Artist',
        album: '',
        durationMs: 2000,
        progressMs: -1,
        isPlaying: false,
        elapsedMilliseconds: () => 500);
    expect(track.positionMs, 0);
  });

  test(
      'catalog artwork uses the network and local artwork has a stable cache key',
      () async {
    expect(artworkProvider('https://example.com/art.jpg'), isA<NetworkImage>());
    const source = 'data:image/jpeg;base64,AQID';
    final first = artworkProvider(source);
    final second = artworkProvider(source);
    expect(first, isA<EmbeddedArtwork>());
    expect(await first.obtainKey(ImageConfiguration.empty),
        await second.obtainKey(ImageConfiguration.empty));
    expect(() => artworkProvider('data:text/plain;base64,AQID'),
        throwsFormatException);
  });
}
