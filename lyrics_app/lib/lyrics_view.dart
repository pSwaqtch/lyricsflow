import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import 'lyrics.dart';

const _scrollDuration = Duration(milliseconds: 650);
const _fadeDuration = Duration(milliseconds: 500);
const _dim = 0.32; // brightness of unsung / inactive words

/// Apple Music–style lyrics: the active line is centred and sung word by word
/// (left-to-right sweep, slight lift, glow that swells and fades on each word);
/// other lines are dimmed and progressively blurred with distance.
class LyricsView extends StatefulWidget {
  const LyricsView({
    super.key,
    required this.lines,
    required this.index,
    required this.position,
    this.onLineTap,
  });

  final List<LyricLine> lines;

  /// Index of the active line, or -1 before the first line starts.
  final int index;

  /// Current playback position in ms, read every frame by the active line.
  final int Function() position;

  /// Called with a line's start time (ms) when the user clicks it.
  final ValueChanged<int>? onLineTap;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

/// How long after the last scroll before the view follows the song again.
/// Also how long a swipe-opened side panel stays before hiding.
const resumeFollowAfter = Duration(milliseconds: 3500);

class _LyricsViewState extends State<LyricsView> {
  final _scroll = ScrollController();
  List<GlobalKey> _keys = [];

  /// True while the user is scrolling through the lyrics: auto-follow pauses
  /// and every line is shown sharp so it can be read and clicked.
  bool _browsing = false;
  Timer? _resume;

  void _browse() {
    _resume?.cancel();
    if (!_browsing) setState(() => _browsing = true);
    _resume = Timer(resumeFollowAfter, _follow);
  }

  void _follow() {
    _resume?.cancel();
    if (!mounted) return;
    setState(() => _browsing = false);
    _centerActive(animate: true);
  }

  void _tapLine(int i) {
    widget.onLineTap?.call(widget.lines[i].ms);
    _follow();
  }

  @override
  void initState() {
    super.initState();
    _keys = List.generate(widget.lines.length, (_) => GlobalKey());
    _centerActive(animate: false);
  }

  @override
  void didUpdateWidget(LyricsView old) {
    super.didUpdateWidget(old);
    if (!identical(old.lines, widget.lines)) {
      _keys = List.generate(widget.lines.length, (_) => GlobalKey());
      _centerActive(animate: false);
    } else if (old.index != widget.index && !_browsing) {
      _centerActive(animate: true);
    }
  }

  void _centerActive({required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_keys.isEmpty) return;
      final ctx = _keys[max(widget.index, 0)].currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: animate ? _scrollDuration : Duration.zero,
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _resume?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final fontSize = (size.width * 0.045).clamp(26.0, 64.0);
    final hPad = (size.width * 0.08).clamp(24.0, 160.0);
    final style = TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w800,
      height: 1.2,
      letterSpacing: -0.5,
      color: Colors.white,
    );

    // Mouse wheel and touch drags count as browsing; our own animated
    // re-centring does not (it never sets a user scroll direction).
    return Listener(
      onPointerSignal: (e) {
        if (e is PointerScrollEvent) _browse();
      },
      child: NotificationListener<UserScrollNotification>(
        onNotification: (n) {
          if (n.direction != ScrollDirection.idle) _browse();
          return false;
        },
        child: ScrollConfiguration(
          behavior: const ScrollBehavior().copyWith(scrollbars: false),
          child: SingleChildScrollView(
            controller: _scroll,
            physics: const ClampingScrollPhysics(),
            padding: EdgeInsets.symmetric(
                vertical: size.height / 2, horizontal: hPad),
            child: Column(
              children: [
                for (var i = 0; i < widget.lines.length; i++)
                  // Isolate each line so the active line's per-frame repaint
                  // doesn't re-run the blur on every other line.
                  RepaintBoundary(
                    key: _keys[i],
                    child: _Line(
                      line: widget.lines[i],
                      distance:
                          widget.index < 0 ? i + 1 : (i - widget.index).abs(),
                      style: style,
                      position: widget.position,
                      browsing: _browsing,
                      onTap: widget.onLineTap == null ? null : () => _tapLine(i),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Line extends StatefulWidget {
  const _Line({
    required this.line,
    required this.distance,
    required this.style,
    required this.position,
    required this.browsing,
    this.onTap,
  });

  final LyricLine line;
  final int distance;
  final TextStyle style;
  final int Function() position;
  final bool browsing;
  final VoidCallback? onTap;

  @override
  State<_Line> createState() => _LineState();
}

class _LineState extends State<_Line> {
  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    final style = widget.style;
    final position = widget.position;
    final active = widget.distance == 0;
    // Sharp while browsing so every line can be read before clicking.
    final blur = widget.browsing ? 0.0 : min(widget.distance, 4) * 1.2;
    final fontSize = style.fontSize!;

    return MouseRegion(
      cursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: _content(line, style, position, active, blur, fontSize),
      ),
    );
  }

  Widget _content(LyricLine line, TextStyle style, int Function() position,
      bool active, double blur, double fontSize) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: fontSize * 0.13),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: blur),
        duration: _fadeDuration,
        curve: Curves.easeOut,
        builder: (context, sigma, child) => sigma < 0.05
            ? child!
            : ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                child: child,
              ),
        child: AnimatedScale(
          scale: active ? 1.0 : 0.95,
          duration: _fadeDuration,
          curve: Curves.easeOut,
          // Lines fade back to dim after they are sung (1 -> 0).
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: active ? 1.0 : 0.0),
            duration: _fadeDuration,
            curve: Curves.easeOut,
            builder: (context, lit, _) => active
                ? _ActiveLine(line: line, style: style, position: position)
                : _StaticLine(
                    line: line,
                    style: style,
                    brightness: lerpDouble(_dim, 1, lit)!,
                  ),
          ),
        ),
      ),
    );
  }
}

/// Room around each word so glyphs that overhang the text box (Devanagari
/// headlines, accents, descenders) stay inside the sweep mask. Applied to
/// every word, active or not, so layout doesn't jump when a line activates.
EdgeInsets _wordPad(TextStyle style) => EdgeInsets.symmetric(
    horizontal: style.fontSize! * 0.08, vertical: style.fontSize! * 0.22);

Widget _wrap(TextStyle style, List<Widget> words) => Wrap(
      alignment: WrapAlignment.center,
      runAlignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: style.fontSize! * 0.2,
      children: words,
    );

class _StaticLine extends StatelessWidget {
  const _StaticLine({
    required this.line,
    required this.style,
    required this.brightness,
  });

  final LyricLine line;
  final TextStyle style;
  final double brightness;

  @override
  Widget build(BuildContext context) {
    if (line.words.isEmpty) return _Dots(progress: 0, style: style);
    // Opaque text faded as one layer: translucent text colour would double up
    // where glyphs overlap (Devanagari headlines, conjuncts) and show dots.
    return Opacity(
      opacity: brightness,
      child: _wrap(style, [
        for (final w in line.words)
          Padding(
            padding: _wordPad(style),
            child: Text(w.text, style: style),
          ),
      ]),
    );
  }
}

/// The line being sung. Rebuilds every frame from the playback position.
class _ActiveLine extends StatefulWidget {
  const _ActiveLine({
    required this.line,
    required this.style,
    required this.position,
  });

  final LyricLine line;
  final TextStyle style;
  final int Function() position;

  @override
  State<_ActiveLine> createState() => _ActiveLineState();
}

class _ActiveLineState extends State<_ActiveLine>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;

  @override
  void initState() {
    super.initState();
    // Must be started eagerly: a lazy `late final` initializer would never
    // run, leaving the line frozen after its fade-in.
    _ticker = createTicker((_) => setState(() {}))..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pos = widget.position();
    final line = widget.line;

    if (line.words.isEmpty) {
      final span = max(1, line.endMs - line.ms);
      return _Dots(
          progress: ((pos - line.ms) / span).clamp(0.0, 1.0),
          style: widget.style);
    }

    return _wrap(widget.style, [
      for (final w in line.words)
        _Word(word: w, positionMs: pos, style: widget.style),
    ]);
  }
}

const _glowRiseMs = 150; // glow fades in as the word starts
const _glowFadeMs = 450; // and lingers this long after the word ends
const _edge = 0.22; // softness of the sweep front, as a fraction of the word

/// One word of the active line. White flows continuously across it, left to
/// right, over exactly the time the word is sung; the word lifts as it fills
/// and glows on its sung part, fading after it ends. Long held words glow and
/// swell more.
class _Word extends StatelessWidget {
  const _Word({
    required this.word,
    required this.positionMs,
    required this.style,
  });

  final LyricWord word;
  final int positionMs;
  final TextStyle style;

  /// 0..1 — how much of the word has been sung.
  double get progress => ((positionMs - word.startMs) /
          max(1, word.endMs - word.startMs))
      .clamp(0.0, 1.0);

  /// Shader that is opaque on the sung part, [rest] alpha after the front.
  static Shader _sweep(Rect rect, double p, double rest) {
    // Map p so the soft front starts fully off the word and ends fully past it.
    final c = p * (1 + 2 * _edge) - _edge;
    return LinearGradient(
      colors: [Colors.white, Colors.white.withValues(alpha: rest)],
      stops: [(c - _edge).clamp(0.0, 1.0), (c + _edge).clamp(0.0, 1.0)],
    ).createShader(rect);
  }

  /// Like [_sweep] but for a rect inflated by [halo] on each side: the sweep
  /// front moves across the word's own span, and the halo left of the front
  /// stays visible while everything right of it is hidden.
  static Shader _haloSweep(Rect rect, double halo, double p) {
    final a = (halo / rect.width).clamp(0.0, 0.49); // word starts at a
    final span = 1 - 2 * a;
    final c = p * (1 + 2 * _edge) - _edge; // front, in word fractions
    return LinearGradient(
      colors: const [Colors.white, Colors.transparent],
      stops: [
        (a + (c - _edge) * span).clamp(0.0, 1.0),
        // Once the word is done, open the mask fully so its right halo shows.
        p >= 1 ? 1.0 : (a + (c + _edge) * span).clamp(0.0, 1.0),
      ],
    ).createShader(rect);
  }

  @override
  Widget build(BuildContext context) {
    final fontSize = style.fontSize!;
    final t = positionMs - word.startMs; // ms since this word started
    final dur = max(1, word.endMs - word.startMs);
    final p = progress;

    final halo = fontSize; // room for the glow's blur on every side
    final hold = ((dur - 250) / 900).clamp(0.35, 1.0);
    final rise = (t / _glowRiseMs).clamp(0.0, 1.0);
    final fade = 1 - ((t - dur) / _glowFadeMs).clamp(0.0, 1.0);
    final glow = rise * fade * hold;

    // Opaque text masked as one layer, so overlapping glyphs (Devanagari
    // headlines, conjuncts) never double up into bright dots.
    final fill = ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => _sweep(rect, p, _dim),
      child: Padding(
        padding: _wordPad(style),
        child: Text(word.text, style: style),
      ),
    );

    // The word being sung grows a touch, then settles once it's done, so the
    // current word reads as "selected" rather than the line just sweeping.
    final singing = t > 0 && t < dur;
    final focus = singing ? sin(pi * p) : 0.0;

    return Transform.translate(
      offset: Offset(0, -fontSize * 0.05 * Curves.easeOut.transform(p)),
      child: Transform.scale(
        // Kept small: scaling doesn't reserve layout space, so a bigger bump
        // pushes long words into their neighbours.
        scale: 1 + 0.012 * focus + 0.01 * glow * hold,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (glow > 0.02)
              // Glow only behind the part already sung. The mask layer is
              // inflated by [halo] on every side so the whole blur fits inside
              // it; a mask the size of the word cuts the glow off in a hard
              // box and lets the rest spill past it.
              Positioned(
                left: -halo,
                right: -halo,
                top: -halo,
                bottom: -halo,
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (rect) => _haloSweep(rect, halo, p),
                  child: Padding(
                    padding: EdgeInsets.all(halo) + _wordPad(style),
                    child: Text(
                      word.text,
                      style: style.copyWith(
                        color: Colors.transparent,
                        shadows: [
                          Shadow(
                            color: Colors.white.withValues(alpha: 0.8 * glow),
                            blurRadius: fontSize * 0.45 * glow,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            fill,
          ],
        ),
      ),
    );
  }
}

/// Instrumental break: three dots that fill in turn and breathe.
class _Dots extends StatelessWidget {
  const _Dots({required this.progress, required this.style});

  final double progress;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final d = style.fontSize! * 0.32;
    final breathe = 1 + 0.12 * sin(progress * pi * 6);
    return Transform.scale(
      scale: progress > 0 ? breathe : 1,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 3; i++)
            Container(
              width: d,
              height: d,
              margin: EdgeInsets.symmetric(horizontal: d * 0.45),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(
                  alpha: lerpDouble(
                      _dim, 1, ((progress * 3) - i).clamp(0.0, 1.0))!,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
