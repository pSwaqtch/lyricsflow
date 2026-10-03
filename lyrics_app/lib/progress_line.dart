import 'dart:math';

import 'package:flutter/material.dart';

/// A hairline (one physical pixel) along the bottom edge showing how much of
/// the song has played, with a tiny softly twinkling spark at its tip.
class ProgressLine extends StatefulWidget {
  const ProgressLine({
    super.key,
    required this.position,
    required this.durationMs,
    required this.playing,
  });

  final int Function() position;
  final int durationMs;
  final bool playing;

  @override
  State<ProgressLine> createState() => _ProgressLineState();
}

class _ProgressLineState extends State<ProgressLine>
    with SingleTickerProviderStateMixin {
  // Drives both the progress and the twinkle every frame, without rebuilds.
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 10),
  )..repeat();

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: CustomPaint(
          size: Size.infinite,
          painter: _ProgressPainter(
            clock: _clock,
            position: widget.position,
            durationMs: widget.durationMs,
            playing: widget.playing,
            pixel: 1 / MediaQuery.devicePixelRatioOf(context),
          ),
        ),
      );
}

class _ProgressPainter extends CustomPainter {
  _ProgressPainter({
    required this.clock,
    required this.position,
    required this.durationMs,
    required this.playing,
    required this.pixel,
  }) : super(repaint: clock);

  final Animation<double> clock;
  final int Function() position;
  final int durationMs;
  final bool playing;
  final double pixel; // one physical pixel, in logical units

  @override
  void paint(Canvas canvas, Size size) {
    if (durationMs <= 0) return;
    final p = (position() / durationMs).clamp(0.0, 1.0);
    final x = size.width * p;
    final y = size.height - pixel / 2;

    // Played part only: nothing is drawn after the tip.
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - pixel, x, pixel),
      Paint()..color = Colors.white.withValues(alpha: 0.5),
    );

    // Two out-of-step waves make the twinkle feel irregular, not a pulse.
    final t = clock.value * 2 * pi * 10; // seconds -> radians
    final twinkle = playing
        ? 0.5 + 0.3 * sin(t * 0.9) + 0.2 * sin(t * 2.3 + 1.7)
        : 0.25;

    final glowR = 5.0 + 1.5 * twinkle;
    canvas.drawCircle(
      Offset(x, y),
      glowR,
      Paint()
        ..shader = RadialGradient(colors: [
          Colors.white.withValues(alpha: 0.22 + 0.2 * twinkle),
          Colors.white.withValues(alpha: 0),
        ]).createShader(Rect.fromCircle(center: Offset(x, y), radius: glowR)),
    );
    canvas.drawCircle(
      Offset(x, y),
      max(pixel, 1.1),
      Paint()..color = Colors.white.withValues(alpha: 0.7 + 0.3 * twinkle),
    );
  }

  @override
  bool shouldRepaint(_ProgressPainter old) =>
      old.durationMs != durationMs ||
      old.playing != playing ||
      old.pixel != pixel;
}
