/// Resolves remote catalog art and embedded artwork from the local Music app.
library;

import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

ImageProvider<Object> artworkProvider(String source) {
  final uri = Uri.parse(source);
  if (uri.scheme == 'data') {
    final data = uri.data;
    if (data == null || !data.mimeType.startsWith('image/')) {
      throw const FormatException('Invalid embedded album artwork.');
    }
    return EmbeddedArtwork(source);
  }
  return NetworkImage(source);
}

/// Uses the encoded source as the image-cache key, decoding once per cover.
/// MemoryImage keys by byte identity, which would re-decode on every poll.
class EmbeddedArtwork extends ImageProvider<String> {
  const EmbeddedArtwork(this.source);
  final String source;

  @override
  Future<String> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(source);

  @override
  ImageStreamCompleter loadImage(String key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
          codec: _decode(key, decode),
          scale: 1,
          debugLabel: 'Music app artwork');

  Future<ui.Codec> _decode(String key, ImageDecoderCallback decode) async {
    final data = Uri.parse(key).data!;
    final buffer =
        await ui.ImmutableBuffer.fromUint8List(data.contentAsBytes());
    return decode(buffer);
  }
}
