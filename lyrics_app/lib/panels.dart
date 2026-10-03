import 'dart:async';

import 'package:flutter/material.dart';

import 'lyrics.dart';
import 'lyrics_view.dart' show resumeFollowAfter;
import 'spotify.dart';

const _panelFade = Duration(milliseconds: 260);
const _hideDelay = Duration(milliseconds: 350);
const _edgeHotZone = 14.0; // px at the screen edge that opens a panel

/// A side panel that fades in when the pointer touches that screen edge
/// (or the edge is tapped) and fades out shortly after the pointer leaves.
/// It takes ~25% of the width over a gradient that fades into the lyrics
/// rather than a solid sheet.
class EdgePanel extends StatefulWidget {
  const EdgePanel({
    super.key,
    required this.left,
    required this.child,
    this.onOpen,
    this.verticalPadding = 36,
  });

  final bool left;
  final Widget child;

  /// Top/bottom inset; 0 lets content (e.g. scrolling lists) reach the edges.
  final double verticalPadding;

  /// Called each time the panel opens (e.g. to refresh what it shows).
  final VoidCallback? onOpen;

  @override
  State<EdgePanel> createState() => EdgePanelState();
}

class EdgePanelState extends State<EdgePanel> {
  bool _open = false;
  bool _hovered = false;
  Timer? _hide;

  void _show() {
    _hide?.cancel();
    if (_open) return;
    setState(() => _open = true);
    widget.onOpen?.call();
  }

  void _scheduleHide([Duration delay = _hideDelay]) {
    _hide?.cancel();
    _hide = Timer(delay, () {
      if (mounted && !_hovered) setState(() => _open = false);
    });
  }

  /// Opens without the pointer at the edge (e.g. a two-finger swipe). It
  /// closes again after the same idle time the lyrics wait before following
  /// the song, unless the pointer moves onto it.
  void peek() {
    _show();
    if (!_hovered) _scheduleHide(resumeFollowAfter);
  }

  bool get isOpen => _open;

  /// Closes immediately (e.g. swiping the panel back out).
  void close() {
    _hide?.cancel();
    if (_open) setState(() => _open = false);
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context).width;
    final width = (screen * 0.25).clamp(300.0, 520.0);
    final left = widget.left;

    final panel = AnimatedOpacity(
      opacity: _open ? 1 : 0,
      duration: _panelFade,
      curve: Curves.easeOut,
      child: AnimatedSlide(
        offset: _open ? Offset.zero : Offset(left ? -0.06 : 0.06, 0),
        duration: _panelFade,
        curve: Curves.easeOutCubic,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: left ? Alignment.centerLeft : Alignment.centerRight,
              end: left ? Alignment.centerRight : Alignment.centerLeft,
              colors: const [
                Color(0xD9000000),
                Color(0xA6000000),
                Color(0x00000000),
              ],
              stops: const [0, 0.6, 1],
            ),
          ),
          child: Padding(
            padding: EdgeInsets.only(
              left: left ? 36 : width * 0.18,
              right: left ? width * 0.18 : 36,
              top: widget.verticalPadding,
              bottom: widget.verticalPadding,
            ),
            child: widget.child,
          ),
        ),
      ),
    );

    return Positioned(
      left: left ? 0 : null,
      right: left ? null : 0,
      top: 0,
      bottom: 0,
      width: _open ? width : _edgeHotZone,
      child: TapRegion(
        onTapOutside: (_) => _scheduleHide(),
        child: MouseRegion(
          onEnter: (_) {
            _hovered = true;
            _show();
          },
          onHover: (_) => _show(),
          onExit: (_) {
            _hovered = false;
            _scheduleHide();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _show,
            child: IgnorePointer(
              ignoring: !_open,
              child: OverflowBox(
                alignment: left ? Alignment.centerLeft : Alignment.centerRight,
                minWidth: width,
                maxWidth: width,
                child: panel,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _fmt(int ms) {
  final s = (ms / 1000).floor().clamp(0, 359999);
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Left panel: cover, track info, live progress with seeking, and transport.
class NowPlayingPanel extends StatefulWidget {
  const NowPlayingPanel({
    super.key,
    required this.now,
    required this.position,
    required this.onPlayPause,
    required this.onNext,
    required this.onPrevious,
    required this.onSeek,
    required this.onVolume,
    this.isFullScreen = false,
    this.onToggleFullScreen,
    this.liked,
    this.onToggleLike,
    this.error,
  });

  /// Whether the current song is in Liked Songs (null while unknown).
  final bool? liked;
  final VoidCallback? onToggleLike;

  final NowPlaying? now;
  final int Function() position;
  final VoidCallback onPlayPause, onNext, onPrevious;
  final ValueChanged<int> onSeek;
  final ValueChanged<int> onVolume;
  final bool isFullScreen;

  /// Null where full screen isn't applicable (mobile); hides the button.
  final VoidCallback? onToggleFullScreen;
  final String? error;

  @override
  State<NowPlayingPanel> createState() => _NowPlayingPanelState();
}

const _timeStyle = TextStyle(
  color: Colors.white60,
  fontSize: 12,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// Volume as just an icon: click mutes / restores, hovering slides out the
/// slider with the current value next to it.
class _VolumeControl extends StatefulWidget {
  const _VolumeControl({
    required this.value,
    required this.onChanged,
    required this.onToggleMute,
  });

  /// 0-100, or null when the device doesn't allow remote volume.
  final double? value;
  final ValueChanged<double> onChanged;
  final VoidCallback onToggleMute;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  bool _open = false;
  Timer? _close;

  void _show() {
    _close?.cancel();
    if (!_open) setState(() => _open = true);
  }

  void _hide() {
    _close?.cancel();
    _close = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _open = false);
    });
  }

  @override
  void dispose() {
    _close?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.value;
    final enabled = v != null;
    final icon = v == null
        ? Icons.volume_off_rounded
        : v == 0
            ? Icons.volume_off_rounded
            : v < 50
                ? Icons.volume_down_rounded
                : Icons.volume_up_rounded;

    return MouseRegion(
      onEnter: (_) => enabled ? _show() : null,
      onExit: (_) => _hide(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SoftIconButton(
            onTap: enabled ? widget.onToggleMute : null,
            icon: Icon(icon),
          ),
          ClipRect(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              width: _open ? 170 : 0,
              // Fixed height: the panel scrolls vertically, so without it the
              // OverflowBox below gets unbounded height and layout fails.
              height: 48,
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: 170,
                maxWidth: 170,
                child: Row(
                  children: [
                    Expanded(
                      child: SliderTheme(
                        data: _sliderTheme(context),
                        child: Slider(
                          value: (v ?? 0).clamp(0, 100),
                          max: 100,
                          onChanged: enabled ? widget.onChanged : null,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 30,
                      child: Text(
                        '${(v ?? 0).round()}',
                        textAlign: TextAlign.right,
                        style: _timeStyle,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

SliderThemeData _sliderTheme(BuildContext context) =>
    SliderTheme.of(context).copyWith(
      trackHeight: 4,
      activeTrackColor: Colors.white,
      inactiveTrackColor: Colors.white24,
      thumbColor: Colors.white,
      overlayColor: Colors.white12,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      showValueIndicator: ShowValueIndicator.never,
    );

/// Icon control with a soft hover: a blurred white glow fades in behind the
/// icon (no hard-edged Material hover circle) and the icon brightens.
/// [restGlow] > 0 keeps a glow even without hover (the play/pause button).
class _SoftIconButton extends StatefulWidget {
  const _SoftIconButton({
    required this.icon,
    required this.onTap,
    this.dimension = 44,
    this.iconSize = 24,
    this.restGlow = 0,
    this.hoverGlow = 0.16,
    this.color = Colors.white70,
  });

  final Widget icon;
  final VoidCallback? onTap; // null = disabled
  final double dimension, iconSize, restGlow, hoverGlow;
  final Color color;

  @override
  State<_SoftIconButton> createState() => _SoftIconButtonState();
}

class _SoftIconButtonState extends State<_SoftIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final hot = _hover && enabled;
    final d = widget.dimension;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: SizedBox.square(
          dimension: d,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                width: d,
                height: d,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.white.withValues(
                          alpha: hot ? widget.hoverGlow : widget.restGlow),
                      blurRadius: d * 0.42,
                      spreadRadius: -d * 0.1,
                    ),
                  ],
                ),
              ),
              IconTheme(
                data: IconThemeData(
                  size: widget.iconSize,
                  color: !enabled
                      ? Colors.white24
                      : hot
                          ? Colors.white
                          : widget.color,
                ),
                child: widget.icon,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NowPlayingPanelState extends State<NowPlayingPanel> {
  late final Timer _clock;
  double? _drag; // seek position while the slider is held
  double? _volume; // volume while the slider is held / until Spotify confirms
  Timer? _volumeSend;
  int? _beforeMute; // volume to restore when unmuting
  bool _showTotal = false; // VLC-style: right time shows total vs remaining

  void _toggleMute(double current) {
    if (current > 0) {
      _beforeMute = current.round();
      _setVolumeNow(0);
    } else {
      _setVolumeNow((_beforeMute ?? 50).toDouble());
    }
  }

  void _setVolumeNow(double v) {
    _volumeSend?.cancel();
    _volumeSend = null;
    setState(() => _volume = v);
    widget.onVolume(v.round());
  }

  void _changeVolume(double v) {
    setState(() => _volume = v);
    // Spotify rate-limits volume changes; send at most every 150ms.
    _volumeSend ??= Timer(const Duration(milliseconds: 150), () {
      _volumeSend = null;
      if (_volume != null) widget.onVolume(_volume!.round());
    });
  }

  @override
  void didUpdateWidget(NowPlayingPanel old) {
    super.didUpdateWidget(old);
    // Drop the local value once Spotify reports the volume we asked for.
    if (_volume != null &&
        _volumeSend == null &&
        widget.now?.volumePercent == _volume!.round()) {
      _volume = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(
        const Duration(milliseconds: 250), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock.cancel();
    _volumeSend?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now;
    if (now == null) {
      return const Center(
        child: Text('Nothing playing', style: TextStyle(color: Colors.white54)),
      );
    }
    final total = now.durationMs.toDouble().clamp(1.0, double.infinity);
    final pos = _drag ?? widget.position().toDouble().clamp(0.0, total);

    final volume = _volume ?? now.volumePercent?.toDouble();

    // Centred vertically; scrolls only if the window is too short.
    return ScrollConfiguration(
      behavior: const ScrollBehavior().copyWith(scrollbars: false),
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 340),
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: now.coverUrl == null
                            ? const ColoredBox(color: Colors.white10)
                            : Image.network(now.coverUrl!,
                                fit: BoxFit.cover, gaplessPlayback: true),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(now.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        height: 1.2)),
                const SizedBox(height: 4),
                Text(now.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(color: Colors.white70, fontSize: 16)),
                if (now.album.isNotEmpty)
                  Text(now.album,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white38, fontSize: 13)),
                const SizedBox(height: 18),
                SliderTheme(
                  data: _sliderTheme(context),
                  child: Slider(
                    value: pos,
                    max: total,
                    onChanged: (v) => setState(() => _drag = v),
                    onChangeEnd: (v) {
                      widget.onSeek(v.round());
                      setState(() => _drag = null);
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  // Click either time to switch the right one between time left and
                  // total length, like VLC.
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _showTotal = !_showTotal),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(_fmt(pos.round()), style: _timeStyle),
                          Text(
                            _showTotal
                                ? _fmt(total.round())
                                : '-${_fmt((total - pos).round())}',
                            style: _timeStyle,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _SoftIconButton(
                      dimension: 52,
                      iconSize: 34,
                      color: Colors.white,
                      onTap: widget.onPrevious,
                      icon: const Icon(Icons.skip_previous_rounded),
                    ),
                    const SizedBox(width: 14),
                    _SoftIconButton(
                      dimension: 64,
                      iconSize: 40,
                      color: Colors.white,
                      restGlow: 0.2,
                      hoverGlow: 0.3,
                      onTap: widget.onPlayPause,
                      icon: Icon(now.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded),
                    ),
                    const SizedBox(width: 14),
                    _SoftIconButton(
                      dimension: 52,
                      iconSize: 34,
                      color: Colors.white,
                      onTap: widget.onNext,
                      icon: const Icon(Icons.skip_next_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                // Volume on the left, full-screen toggle on the right.
                Row(
                  children: [
                    _VolumeControl(
                      value: volume,
                      onChanged: _changeVolume,
                      onToggleMute: () => _toggleMute(volume ?? 0),
                    ),
                    const Spacer(),
                    if (widget.onToggleLike != null)
                      _SoftIconButton(
                        color: widget.liked == true
                            ? Colors.white
                            : Colors.white70,
                        onTap:
                            widget.liked == null ? null : widget.onToggleLike,
                        icon: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          transitionBuilder: (child, anim) =>
                              ScaleTransition(scale: anim, child: child),
                          child: Icon(
                            widget.liked == true
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            key: ValueKey(widget.liked == true),
                          ),
                        ),
                      ),
                    if (widget.onToggleFullScreen != null)
                      _SoftIconButton(
                        onTap: widget.onToggleFullScreen,
                        icon: Icon(widget.isFullScreen
                            ? Icons.fullscreen_exit_rounded
                            : Icons.fullscreen_rounded),
                      ),
                  ],
                ),
                if (widget.error != null) ...[
                  const SizedBox(height: 12),
                  Text(widget.error!,
                      style: const TextStyle(
                          color: Color(0xFFFFB4A9), fontSize: 13)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact row for a queued / recently played track.
/// Clickable row with a soft hover: a faint blurred glow fades in behind it
/// (no ripple or hard-edged hover box). [selected] keeps a stronger glow.
class _SoftHoverTile extends StatefulWidget {
  const _SoftHoverTile({
    required this.child,
    required this.onTap,
    this.selected = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool selected;

  @override
  State<_SoftHoverTile> createState() => _SoftHoverTileState();
}

class _SoftHoverTileState extends State<_SoftHoverTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final glow = widget.selected
        ? 0.12
        : _hover && enabled
            ? 0.07
            : 0.0;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.white.withValues(alpha: glow),
                blurRadius: 28,
                spreadRadius: -8,
              ),
            ],
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({required this.track, this.onTap});
  final TrackSummary track;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) =>
      _SoftHoverTile(onTap: onTap, child: _row());

  // Sized to match the lyrics-version tiles in the same panel.
  Widget _row() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox.square(
                dimension: 52,
                child: track.imageUrl == null
                    ? const ColoredBox(color: Colors.white10)
                    : Image.network(track.imageUrl!, fit: BoxFit.cover),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  // Time shares the artist line so the title keeps full width.
                  Row(
                    children: [
                      Expanded(
                        child: Text(track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white60, fontSize: 13)),
                      ),
                      if (track.durationMs > 0) ...[
                        const SizedBox(width: 12),
                        Text(
                          _fmt(track.durationMs),
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 13,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}

/// Right panel with three tabs: lyrics versions, the Spotify queue, and
/// recently played tracks. The chosen tab is kept while the app runs.
class RightPanel extends StatefulWidget {
  const RightPanel({
    super.key,
    required this.options,
    required this.selected,
    required this.loading,
    required this.onSelect,
    required this.upNext,
    required this.recent,
    required this.onPlayUpNext,
    required this.onPlayRecent,
  });

  final List<LyricsOption> options;
  final int selected;
  final bool loading;
  final ValueChanged<int> onSelect;
  final List<TrackSummary> upNext, recent;

  /// Index into [upNext] / [recent] of the song clicked.
  final ValueChanged<int> onPlayUpNext, onPlayRecent;

  @override
  State<RightPanel> createState() => _RightPanelState();
}

class _RightPanelState extends State<RightPanel> {
  static const _tabs = ['Lyrics', 'Up next', 'Recent'];
  int _tab = 0;

  // Layout of the full-height panel: tabs float near the top, lists run the
  // whole height underneath them and fade out at both ends.
  static const _tabsTop = 36.0;
  static const _tabsHeight = 40.0;
  static const _listTop =
      _tabsTop + _tabsHeight + 18; // first item's resting place
  static const _bottomFade = 72.0;

  @override
  Widget build(BuildContext context) {
    const pad = EdgeInsets.only(top: _listTop, bottom: _bottomFade);
    final content = switch (_tab) {
      0 => _LyricsVersions(
          options: widget.options,
          selected: widget.selected,
          loading: widget.loading,
          onSelect: widget.onSelect,
          padding: pad,
        ),
      1 => _TrackList(
          tracks: widget.upNext,
          empty: 'Your queue is empty.',
          onTap: widget.onPlayUpNext,
          padding: pad,
        ),
      _ => _TrackList(
          tracks: widget.recent,
          empty: 'Nothing played yet.',
          onTap: widget.onPlayRecent,
          padding: pad,
        ),
    };

    return Stack(
      children: [
        Positioned.fill(
          // Lists dissolve as they slide under the tabs and near the bottom.
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) {
              final h = rect.height;
              return LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: const [
                  Colors.transparent,
                  Colors.transparent,
                  Colors.white,
                  Colors.white,
                  Colors.transparent,
                ],
                // Fully hidden down to the bottom of the tabs, then a long
                // ramp, so rows dissolve well before they reach the pill.
                stops: [
                  0,
                  ((_tabsTop + _tabsHeight) / h).clamp(0.0, 1.0),
                  ((_listTop + 48) / h).clamp(0.0, 1.0),
                  ((h - _bottomFade) / h).clamp(0.0, 1.0),
                  1,
                ],
              ).createShader(rect);
            },
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position:
                      Tween(begin: const Offset(0, 0.02), end: Offset.zero)
                          .animate(anim),
                  child: child,
                ),
              ),
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [...previous, if (current != null) current],
              ),
              child: KeyedSubtree(key: ValueKey(_tab), child: content),
            ),
          ),
        ),
        Positioned(
          top: _tabsTop,
          left: 0,
          right: 0,
          height: _tabsHeight,
          child: _Tabs(
            labels: _tabs,
            index: _tab,
            onTap: (i) => setState(() => _tab = i),
          ),
        ),
      ],
    );
  }
}

/// Pill-style tab bar; the selected pill slides between tabs.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.labels, required this.index, required this.onTap});

  final List<String> labels;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Soft tinted backdrop drawn as a blurred shape (like a shadow), so
          // it fades out on every side with no edge at all. Masks and
          // BackdropFilter both left a faint hard boundary on Windows.
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.white.withValues(alpha: 0.11),
                      blurRadius: 26,
                      spreadRadius: -2,
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(4),
            child: LayoutBuilder(
              builder: (context, box) {
                final w = box.maxWidth / labels.length;
                return Stack(
                  children: [
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      left: w * index,
                      width: w,
                      top: 0,
                      bottom: 0,
                      // Selected tab: a soft blurred shape (like a shadow) so
                      // it fades out on every side; a gradient clipped to the
                      // box left flat, hard top and bottom edges.
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.white.withValues(alpha: 0.2),
                              blurRadius: 14,
                              spreadRadius: -3,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        for (var i = 0; i < labels.length; i++)
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => onTap(i),
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: Center(
                                  child: AnimatedDefaultTextStyle(
                                    duration: const Duration(milliseconds: 200),
                                    style: TextStyle(
                                      color: i == index
                                          ? Colors.white
                                          : Colors.white54,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                    child: Text(labels[i]),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Every synced-lyrics version lrclib has for this track; tap one to show it
/// instead. The automatic pick is marked "Best match".
class _LyricsVersions extends StatelessWidget {
  const _LyricsVersions({
    required this.options,
    required this.selected,
    required this.loading,
    required this.onSelect,
    required this.padding,
  });

  final List<LyricsOption> options;
  final int selected;
  final bool loading;
  final ValueChanged<int> onSelect;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final summary = Align(
      alignment: Alignment.centerRight,
      child: Text(
        loading
            ? 'Searching lrclib…'
            : '${options.length} version${options.length == 1 ? '' : 's'} available',
        style: const TextStyle(color: Colors.white38, fontSize: 13),
      ),
    );
    if (options.isEmpty) {
      return Padding(
        padding: padding,
        child: Column(
          children: [
            summary,
            Expanded(
              child: Center(
                child: Text(
                  loading ? '' : 'No synced lyrics found for this track.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54),
                ),
              ),
            ),
          ],
        ),
      );
    }
    // The summary scrolls with the list so everything can pass under the tabs.
    return ScrollConfiguration(
      behavior: const ScrollBehavior().copyWith(scrollbars: false),
      child: ListView.separated(
        padding: padding,
        itemCount: options.length + 1,
        separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 12 : 8),
        itemBuilder: (context, i) => i == 0
            ? summary
            : _VersionTile(
                option: options[i - 1],
                best: i == 1,
                selected: i - 1 == selected,
                onTap: () => onSelect(i - 1),
              ),
      ),
    );
  }
}

class _TrackList extends StatelessWidget {
  const _TrackList({
    required this.tracks,
    required this.empty,
    required this.onTap,
    required this.padding,
  });

  final List<TrackSummary> tracks;
  final String empty;
  final ValueChanged<int> onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    if (tracks.isEmpty) {
      return Padding(
        padding: padding,
        child: Center(
          child: Text(empty, style: const TextStyle(color: Colors.white54)),
        ),
      );
    }
    return ScrollConfiguration(
      behavior: const ScrollBehavior().copyWith(scrollbars: false),
      child: ListView(
        padding: padding,
        children: [
          for (var i = 0; i < tracks.length; i++)
            _TrackRow(track: tracks[i], onTap: () => onTap(i)),
        ],
      ),
    );
  }
}

class _VersionTile extends StatelessWidget {
  const _VersionTile({
    required this.option,
    required this.best,
    required this.selected,
    required this.onTap,
  });

  final LyricsOption option;
  final bool best, selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final o = option;
    final details = [
      if (o.durationSec != null) _fmt((o.durationSec! * 1000).round()),
      '${o.lineCount} lines',
      if (o.albumName.isNotEmpty) o.albumName,
    ].join('  ·  ');

    // Selected version: a soft glow behind it rather than a solid box; no
    // ripple / hover rectangle either (both draw hard edges).
    return _SoftHoverTile(
      onTap: onTap,
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
              selected ? Icons.check_circle_rounded : Icons.lyrics_outlined,
              color: selected ? Colors.white : Colors.white38,
              size: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(o.script,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: selected
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.85),
                                fontSize: 16,
                                fontWeight: FontWeight.w700)),
                      ),
                      if (best) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text('Best match',
                              style:
                                  TextStyle(color: Colors.white, fontSize: 11)),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [o.trackName, o.artistName]
                        .where((s) => s.isNotEmpty)
                        .join(' — '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white60, fontSize: 13),
                  ),
                  Text(details,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white38, fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
