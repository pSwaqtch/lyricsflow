// Builds the app-icon masters from assets/icon/source.png (chrome glyph on
// white). Run from lyrics_app/:
//
//   dart run tool/make_icons.dart
//   dart run flutter_launcher_icons
//
// Outputs (all 1024×1024, in assets/icon/):
//   icon.png             transparent glyph, small margin (Windows, in-app)
//   icon_foreground.png  transparent glyph for Android's adaptive icon
//                        (flutter_launcher_icons adds a 16% inset, so the
//                        glyph ends up ~50% wide, inside the circle mask)
//   icon_monochrome.png  white silhouette of the same (Android 13+ themed icon)
//   icon_plate.png       glyph on a dark rounded plate (macOS, Android legacy)
//   icon_full.png        glyph on a full-bleed dark square (iOS masks it)
//
// It also writes windows/runner/resources/app_icon.ico with every size
// Windows asks for (16–256 px), so small taskbar/title-bar icons stay crisp.
import 'dart:io';
import 'dart:math';

import 'package:image/image.dart' as img;

const _size = 1024;

/// Plate colours: near-black like the app, slightly lifted at the top so the
/// chrome reads as lit from above.
const _plateTop = (0x24, 0x24, 0x2C);
const _plateBottom = (0x06, 0x06, 0x09);

void main() {
  final src = img.decodePng(File('assets/icon/source.png').readAsBytesSync())!
      .convert(numChannels: 4);
  final glyph = _cutOut(src);
  final cropped = _crop(glyph);
  stdout.writeln('glyph ${cropped.width}×${cropped.height}');

  final master = _place(cropped, 0.88);
  _save('icon.png', master);
  _writeIco(master, 'windows/runner/resources/app_icon.ico');
  _save('icon_foreground.png', _place(cropped, 0.74));
  _save('icon_monochrome.png', _silhouette(_place(cropped, 0.74)));
  _save('icon_plate.png', _plated(cropped, rounded: true));
  _save('icon_full.png', _plated(cropped, rounded: false));
}

void _save(String name, img.Image im) {
  File('assets/icon/$name').writeAsBytesSync(img.encodePng(im));
  stdout.writeln('wrote assets/icon/$name');
}

/// Makes the white background transparent. Only white *connected to the
/// border* is removed (flood fill), so the chrome's own white highlights stay.
/// Pixels on the boundary get partial alpha and are un-blended from white, so
/// the edge has no white halo on dark backgrounds.
img.Image _cutOut(img.Image src) {
  final w = src.width, h = src.height;
  int lum(int x, int y) {
    final p = src.getPixel(x, y);
    return min(p.r.toInt(), min(p.g.toInt(), p.b.toInt()));
  }

  // 1. Background = near-white region reachable from the border.
  const bgMin = 238;
  final bg = List.filled(w * h, false);
  final queue = <int>[];
  void seed(int x, int y) {
    final i = y * w + x;
    if (!bg[i] && lum(x, y) >= bgMin) {
      bg[i] = true;
      queue.add(i);
    }
  }

  for (var x = 0; x < w; x++) {
    seed(x, 0);
    seed(x, h - 1);
  }
  for (var y = 0; y < h; y++) {
    seed(0, y);
    seed(w - 1, y);
  }
  while (queue.isNotEmpty) {
    final i = queue.removeLast();
    final x = i % w, y = i ~/ w;
    if (x > 0) seed(x - 1, y);
    if (x < w - 1) seed(x + 1, y);
    if (y > 0) seed(x, y - 1);
    if (y < h - 1) seed(x, y + 1);
  }

  // 2. Distance (in px, up to _band) from the background, for the soft edge.
  const band = 3;
  final dist = List.filled(w * h, band + 1);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (bg[y * w + x]) continue;
      var d = band + 1;
      for (var dy = -band; dy <= band && d > 1; dy++) {
        for (var dx = -band; dx <= band; dx++) {
          final nx = x + dx, ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
          if (bg[ny * w + nx]) d = min(d, max(dx.abs(), dy.abs()));
        }
      }
      dist[y * w + x] = d;
    }
  }

  // 3. Write RGBA.
  final out = img.Image(width: w, height: h, numChannels: 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      if (bg[i]) {
        out.setPixelRgba(x, y, 0, 0, 0, 0);
        continue;
      }
      final p = src.getPixel(x, y);
      var r = p.r.toDouble(), g = p.g.toDouble(), b = p.b.toDouble();
      var a = 1.0;
      if (dist[i] <= band) {
        // Edge pixel = glyph blended with white. The chrome's rim is mid
        // grey, so estimate coverage from how far it is from white, then
        // remove the white: c = (c' - (1 - a) * 255) / a.
        final l = min(r, min(g, b));
        a = ((255 - l) / (255 - 150)).clamp(0.0, 1.0);
        if (a < 0.02) {
          out.setPixelRgba(x, y, 0, 0, 0, 0);
          continue;
        }
        double unblend(double c) => ((c - (1 - a) * 255) / a).clamp(0, 255);
        r = unblend(r);
        g = unblend(g);
        b = unblend(b);
      }
      out.setPixelRgba(x, y, r.round(), g.round(), b.round(), (a * 255).round());
    }
  }
  return out;
}

/// Multi-size Windows icon from the transparent [master].
void _writeIco(img.Image master, String path) {
  final sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256];
  final frames = [
    for (final s in sizes)
      img.copyResize(master,
          width: s, height: s, interpolation: img.Interpolation.average),
  ];
  File(path).writeAsBytesSync(img.IcoEncoder().encodeImages(frames));
  stdout.writeln('wrote $path (${sizes.join(', ')} px)');
}

/// White shape with [im]'s alpha: Android tints it for themed icons.
img.Image _silhouette(img.Image im) {
  final out = img.Image(width: im.width, height: im.height, numChannels: 4);
  for (final p in im) {
    out.setPixelRgba(p.x, p.y, 255, 255, 255, p.a.toInt());
  }
  return out;
}

/// Crops to the opaque content.
img.Image _crop(img.Image im) {
  var minX = im.width, minY = im.height, maxX = 0, maxY = 0;
  for (var y = 0; y < im.height; y++) {
    for (var x = 0; x < im.width; x++) {
      if (im.getPixel(x, y).a > 8) {
        minX = min(minX, x);
        maxX = max(maxX, x);
        minY = min(minY, y);
        maxY = max(maxY, y);
      }
    }
  }
  return img.copyCrop(im,
      x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1);
}

/// Centres [glyph] on a transparent square, its longer side [fill] × size.
img.Image _place(img.Image glyph, double fill) {
  final canvas = img.Image(width: _size, height: _size, numChannels: 4);
  img.compositeImage(canvas, _scaled(glyph, fill), center: true);
  return canvas;
}

img.Image _scaled(img.Image glyph, double fill) {
  final target = (_size * fill).round();
  final s = target / max(glyph.width, glyph.height);
  return img.copyResize(glyph,
      width: (glyph.width * s).round(),
      height: (glyph.height * s).round(),
      interpolation: img.Interpolation.cubic);
}

/// Glyph on a dark vertical-gradient plate: a rounded square with margin
/// (macOS grid: 824 px plate, ~185 px corner radius) or full bleed.
img.Image _plated(img.Image glyph, {required bool rounded}) {
  final canvas = img.Image(width: _size, height: _size, numChannels: 4);
  final inset = rounded ? (_size - 824) / 2 : 0.0;
  final radius = rounded ? 185.0 : 0.0;
  final lo = inset, hi = _size - inset;
  for (var y = 0; y < _size; y++) {
    final t = ((y - lo) / (hi - lo)).clamp(0.0, 1.0);
    int mix(int a, int b) => (a + (b - a) * t).round();
    for (var x = 0; x < _size; x++) {
      final cov = rounded
          ? _roundedCoverage(x + 0.5, y + 0.5, lo, hi, radius)
          : 1.0;
      if (cov <= 0) continue;
      canvas.setPixelRgba(
        x,
        y,
        mix(_plateTop.$1, _plateBottom.$1),
        mix(_plateTop.$2, _plateBottom.$2),
        mix(_plateTop.$3, _plateBottom.$3),
        (cov * 255).round(),
      );
    }
  }
  final plate = hi - lo;
  img.compositeImage(canvas, _scaled(glyph, plate * 0.68 / _size),
      center: true);
  return canvas;
}

/// Anti-aliased coverage of a rounded rectangle [lo, hi]² with [r] corners.
double _roundedCoverage(double x, double y, double lo, double hi, double r) {
  final cx = x.clamp(lo + r, hi - r), cy = y.clamp(lo + r, hi - r);
  final d = sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy));
  return (r + 0.5 - d).clamp(0.0, 1.0);
}
