import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show ImageFilter, TileMode;

import 'package:flutter/material.dart';

import 'settings.dart';
import 'playback/artwork.dart';

/// Apple Music–style living background: a few copies of the album art,
/// heavily blurred and slowly drifting/rotating, so the cover's colours flow.
class AlbumBackground extends StatefulWidget {
  const AlbumBackground({super.key, required this.artUrl});

  final String? artUrl;

  @override
  State<AlbumBackground> createState() => _AlbumBackgroundState();
}

class _AlbumBackgroundState extends State<AlbumBackground>
    with SingleTickerProviderStateMixin {
  static const _period = Duration(seconds: 60); // one turn at speed 1
  late final _spin = AnimationController(vsync: this, duration: _period);
  double? _speed;

  /// Runs the drift at the Settings speed (0 or a still mode = frozen).
  void _applySpeed(double speed) {
    if (speed == _speed) return;
    _speed = speed;
    if (speed <= 0) {
      _spin.stop();
    } else {
      _spin.repeat(period: _period * (1 / speed));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppSettings.of(context);
    _applySpeed(s.background == BackgroundMode.living ? s.motionSpeed : 0);
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSettings.of(context);
    final living = s.background == BackgroundMode.living;
    final url = widget.artUrl;
    final Widget child = switch (s.background) {
      BackgroundMode.black => const ColoredBox(
          key: ValueKey('black'),
          color: Colors.black,
          child: SizedBox.expand()),
      BackgroundMode.solid => ColoredBox(
          key: ValueKey(s.backgroundColor),
          color: Color(s.backgroundColor),
          child: const SizedBox.expand()),
      _ when url == null => const ColoredBox(
          key: ValueKey('black'),
          color: Colors.black,
          child: SizedBox.expand()),
      _ => _Blobs(
          key: ValueKey((url, living)),
          url: url,
          spin: _spin,
          still: !living,
          tint: s.tint,
          saturation: s.colourBoost,
          grain: s.grain,
        ),
    };
    return RepaintBoundary(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 1500),
        child: child,
      ),
    );
  }
}

class _Blobs extends StatelessWidget {
  const _Blobs({
    super.key,
    required this.url,
    required this.spin,
    this.still = false,
    this.tint = 0.15,
    this.saturation = 1.35,
    this.grain = true,
  });

  final String url;
  final Animation<double> spin;

  /// Static blurred cover: one unmoving copy, no orbiting layers.
  final bool still;
  final double tint, saturation;
  final bool grain;

  // (orbit radius, size factor, speed & direction, phase)
  static const _layers = [
    (0.25, 1.6, 1.0, 0.0),
    (0.45, 1.2, -1.4, 2.1),
    (0.35, 1.0, 2.0, 4.2),
  ];

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // Layers are squares at least as wide as the screen diagonal, so even
    // fully rotated they cover every corner (a screen-shaped layer would
    // expose black corners as it turns).
    final diag = sqrt(size.width * size.width + size.height * size.height);
    final blur = max(size.width, size.height) * 0.06;
    // Decode small: it is blurred beyond recognition anyway.
    final image = ResizeImage(artworkProvider(url), width: 256);

    Widget art(double dimension) => SizedBox.square(
          dimension: dimension,
          child: Image(
            image: image,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => const SizedBox(),
          ),
        );

    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Colors.black),
        ColorFiltered(
          colorFilter: _vivid(saturation),
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(
                sigmaX: blur, sigmaY: blur, tileMode: TileMode.clamp),
            child: AnimatedBuilder(
              animation: spin,
              builder: (context, _) {
                final t = spin.value * 2 * pi;
                return Stack(
                  fit: StackFit.expand,
                  clipBehavior: Clip.none,
                  children: [
                    // Full-bleed base, slowly turning and breathing.
                    OverflowBox(
                      maxWidth: double.infinity,
                      maxHeight: double.infinity,
                      child: Transform.rotate(
                        angle: -t * 0.5,
                        child: art(diag * (1.15 + 0.08 * sin(t))),
                      ),
                    ),
                    if (!still)
                      for (final (orbit, scale, speed, phase) in _layers)
                        Align(
                          alignment: Alignment(
                            cos(t * speed + phase) * orbit,
                            sin(t * speed * 0.7 + phase) * orbit,
                          ),
                          child: OverflowBox(
                            maxWidth: double.infinity,
                            maxHeight: double.infinity,
                            child: Transform.rotate(
                              angle: t * speed + phase,
                              child: art(diag * scale * 0.75),
                            ),
                          ),
                        ),
                  ],
                );
              },
            ),
          ),
        ),
        // Light tint so white lyrics stay readable on bright covers.
        ColoredBox(color: Colors.black.withValues(alpha: tint.clamp(0.0, 1.0))),
        // Fine grain on top: smooth dark gradients only have a few 8-bit
        // levels to step through and show up as stripes/rings (banding);
        // a faint noise breaks those steps up so the blur reads as smooth.
        if (grain) const _Grain(),
      ],
    );
  }

  /// Boosts saturation and lifts the darkest tones, so dark parts of a cover
  /// read as deep colour instead of black patches. No contrast squeeze: that
  /// leaves fewer brightness levels and makes banding worse.
  static ColorFilter _vivid(double s) {
    const lift = 18.0; // black lift (0-255)
    const lr = 0.2126, lg = 0.7152, lb = 0.0722;
    final r = (1 - s) * lr, g = (1 - s) * lg, b = (1 - s) * lb;
    return ColorFilter.matrix([
      r + s, g, b, 0, lift, //
      r, g + s, b, 0, lift, //
      r, g, b + s, 0, lift, //
      0, 0, 0, 1, 0, //
    ]);
  }
}

/// A faint tiled noise texture (generated once) used to dither the
/// background gradient.
class _Grain extends StatelessWidget {
  const _Grain();

  static const _size = 128;
  static final Future<ui.Image> _noise = () {
    final rnd = Random(7);
    final px = Uint8List(_size * _size * 4);
    // Pixels are premultiplied: colour channels must already be scaled by
    // alpha, or a 4% noise renders as full-strength static.
    const alpha = 10; // ~4% opacity: about ±3 levels of noise
    for (var i = 0; i < px.length; i += 4) {
      final v = rnd.nextInt(256) * alpha ~/ 255;
      px[i] = v;
      px[i + 1] = v;
      px[i + 2] = v;
      px[i + 3] = alpha;
    }
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
        px, _size, _size, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }();

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: FutureBuilder<ui.Image>(
          future: _noise,
          builder: (context, snap) => snap.hasData
              ? CustomPaint(painter: _GrainPainter(snap.data!))
              : const SizedBox.expand(),
        ),
      );
}

class _GrainPainter extends CustomPainter {
  _GrainPainter(this.noise);
  final ui.Image noise;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ImageShader(noise, TileMode.repeated, TileMode.repeated,
            Matrix4.identity().storage),
    );
  }

  @override
  bool shouldRepaint(_GrainPainter old) => old.noise != noise;
}
