import 'dart:async';

import 'package:flutter/material.dart';

import 'lyrics.dart';
import 'settings.dart';
import 'soft_widgets.dart';
import 'playback/models.dart';
import 'playback/artwork.dart';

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
    this.hoverOpens = true,
    this.autoHide = const Duration(milliseconds: 3500),
  });

  final bool left;
  final Widget child;

  /// Top/bottom inset; 0 lets content (e.g. scrolling lists) reach the edges.
  final double verticalPadding;

  /// Called each time the panel opens (e.g. to refresh what it shows).
  final VoidCallback? onOpen;

  /// Whether touching the screen edge with the pointer opens the panel.
  /// When false it only opens via [EdgePanelState.peek] (swipes).
  final bool hoverOpens;

  /// How long a peeked (swipe-opened) panel stays without the pointer on it.
  final Duration autoHide;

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
  /// closes again after [EdgePanel.autoHide] (the same idle time the lyrics
  /// wait before following the song), unless the pointer moves onto it.
  void peek() {
    _show();
    _peeked = true;
    if (!_hovered) _scheduleHide(widget.autoHide);
  }

  /// Opened by [peek] (no pointer hovering it, e.g. a touch screen).
  bool _peeked = false;

  /// Touching a peeked panel counts as using it: restart the auto-hide, so
  /// it doesn't vanish mid-seek on a phone (touch has no hover).
  void _onPanelTouch(PointerDownEvent _) {
    if (_peeked && !_hovered) _scheduleHide(widget.autoHide);
  }

  bool get isOpen => _open;

  /// Closes immediately (e.g. swiping the panel back out).
  void close() {
    _hide?.cancel();
    _peeked = false;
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
      width: _open
          ? width
          : widget.hoverOpens
              ? _edgeHotZone
              : 0,
      child: TapRegion(
        onTapOutside: (_) => _scheduleHide(),
        child: MouseRegion(
          onEnter: (_) {
            _hovered = true;
            if (_open || widget.hoverOpens) _show();
          },
          onHover: (_) => _open || widget.hoverOpens ? _show() : null,
          onExit: (_) {
            _hovered = false;
            _scheduleHide();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _show,
            child: IgnorePointer(
              ignoring: !_open,
              child: Listener(
                onPointerDown: _onPanelTouch,
                child: OverflowBox(
                  alignment:
                      left ? Alignment.centerLeft : Alignment.centerRight,
                  minWidth: width,
                  maxWidth: width,
                  child: panel,
                ),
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
    this.canControl = true,
    this.canSetVolume = true,
    this.controlHint = 'Playback controls require Spotify Premium.',
    this.onSearch,
    this.onOpenSettings,
    this.onOpenDevices,
  });

  /// False on Spotify Free: play/pause/seek/volume/skip are greyed out
  /// (Spotify only allows them for Premium accounts).
  final bool canControl, canSetVolume;
  final String controlHint;
  final VoidCallback? onSearch;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenDevices;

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
    this.enabled = true,
    required this.value,
    required this.onChanged,
    required this.onToggleMute,
  });

  final bool enabled;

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
    final enabled = widget.enabled && v != null;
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
          SoftIconButton(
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
                        data: softSliderTheme(context),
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
    final settings = AppSettings.of(context);
    final can = widget.canControl;
    if (now == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Nothing playing',
                style: TextStyle(color: Colors.white54)),
            if (widget.onOpenDevices != null)
              SoftTextButton(
                  label: 'Devices / Rooms',
                  icon: Icons.speaker_group_outlined,
                  onTap: widget.onOpenDevices),
            if (widget.onOpenSettings != null) ...[
              const SizedBox(height: 12),
              SoftIconButton(
                tooltip: 'Settings ($settingsShortcut)',
                onTap: widget.onOpenSettings,
                icon: const Icon(Icons.settings_rounded),
              ),
            ],
          ],
        ),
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
                            : Image(
                                image: artworkProvider(now.coverUrl!),
                                fit: BoxFit.cover,
                                gaplessPlayback: true),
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
                  data: softSliderTheme(context),
                  child: Slider(
                    value: pos,
                    max: total,
                    onChanged: can ? (v) => setState(() => _drag = v) : null,
                    onChangeEnd: (v) {
                      widget.onSeek(v.round());
                      setState(() => _drag = null);
                    },
                  ),
                ),
                if (settings.showTimes)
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
                    SoftIconButton(
                      dimension: 52,
                      iconSize: 34,
                      color: Colors.white,
                      onTap: can ? widget.onPrevious : null,
                      icon: const Icon(Icons.skip_previous_rounded),
                    ),
                    const SizedBox(width: 14),
                    SoftIconButton(
                      dimension: 64,
                      iconSize: 40,
                      color: Colors.white,
                      restGlow: 0.2,
                      hoverGlow: 0.3,
                      onTap: can ? widget.onPlayPause : null,
                      icon: Icon(now.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded),
                    ),
                    const SizedBox(width: 14),
                    SoftIconButton(
                      dimension: 52,
                      iconSize: 34,
                      color: Colors.white,
                      onTap: can ? widget.onNext : null,
                      icon: const Icon(Icons.skip_next_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                // Volume on the left; like, full screen and settings on the right.
                Row(
                  children: [
                    if (settings.showVolume && widget.canSetVolume)
                      _VolumeControl(
                        enabled: can,
                        value: volume,
                        onChanged: _changeVolume,
                        onToggleMute: () => _toggleMute(volume ?? 0),
                      ),
                    const Spacer(),
                    if (settings.showLike && widget.onToggleLike != null)
                      SoftIconButton(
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
                    if (settings.showFullScreenButton &&
                        widget.onToggleFullScreen != null)
                      SoftIconButton(
                        onTap: widget.onToggleFullScreen,
                        icon: Icon(widget.isFullScreen
                            ? Icons.fullscreen_exit_rounded
                            : Icons.fullscreen_rounded),
                      ),
                    if (widget.onSearch != null)
                      SoftIconButton(
                          tooltip: 'Search Apple Music',
                          onTap: widget.onSearch,
                          icon: const Icon(Icons.search)),
                    if (widget.onOpenSettings != null)
                      SoftIconButton(
                        tooltip: 'Settings ($settingsShortcut)',
                        onTap: widget.onOpenSettings,
                        icon: const Icon(Icons.settings_rounded),
                      ),
                  ],
                ),
                if (widget.onOpenDevices != null)
                  SoftTextButton(
                      label: 'Devices / Rooms',
                      icon: Icons.speaker_group_outlined,
                      onTap: widget.onOpenDevices),
                if (!can) ...[
                  const SizedBox(height: 12),
                  Text(widget.controlHint,
                      style:
                          const TextStyle(color: Colors.white38, fontSize: 12)),
                ],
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
class _TrackRow extends StatelessWidget {
  const _TrackRow({required this.track, this.onTap, this.menu});
  final TrackSummary track;
  final VoidCallback? onTap;
  final Widget? menu;

  @override
  Widget build(BuildContext context) =>
      SoftHoverTile(onTap: onTap, child: _row());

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
            if (menu != null) menu!,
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
    this.supportsQueue = true,
    required this.recent,
    required this.onPlayUpNext,
    required this.onPlayRecent,
    this.onRemoveUpNext,
    this.onMoveUpNext,
  });

  /// Null when the source's queue can't be edited.
  final ValueChanged<int>? onRemoveUpNext;
  final void Function(int index, {required bool earlier})? onMoveUpNext;
  final List<LyricsOption> options;
  final int selected;
  final bool loading;
  final ValueChanged<int> onSelect;
  final List<TrackSummary> upNext, recent;
  final bool supportsQueue;

  /// Index into [upNext] / [recent] of the song clicked.
  final ValueChanged<int> onPlayUpNext, onPlayRecent;

  @override
  State<RightPanel> createState() => _RightPanelState();
}

class _RightPanelState extends State<RightPanel> {
  static const _labels = {
    RightTab.lyrics: 'Lyrics',
    RightTab.upNext: 'Up next',
    RightTab.recent: 'Recent',
  };
  RightTab _tab = RightTab.lyrics;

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
    final shown = [
      for (final t in RightTab.values)
        if (AppSettings.of(context).rightTabs.contains(t) &&
            (widget.supportsQueue || t == RightTab.lyrics))
          t,
    ];
    if (shown.isEmpty) shown.add(RightTab.lyrics);
    final tab = shown.contains(_tab) ? _tab : shown.first;
    final content = switch (tab) {
      RightTab.lyrics => _LyricsVersions(
          options: widget.options,
          selected: widget.selected,
          loading: widget.loading,
          onSelect: widget.onSelect,
          padding: pad,
        ),
      RightTab.upNext => _TrackList(
          tracks: widget.upNext,
          empty: 'Your queue is empty.',
          onTap: widget.onPlayUpNext,
          onRemove: widget.onRemoveUpNext,
          onMove: widget.onMoveUpNext,
          padding: pad,
        ),
      RightTab.recent => _TrackList(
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
              child: KeyedSubtree(key: ValueKey(tab), child: content),
            ),
          ),
        ),
        Positioned(
          top: _tabsTop,
          left: 0,
          right: 0,
          height: _tabsHeight,
          child: SoftTabs(
            labels: [for (final t in shown) _labels[t]!],
            index: shown.indexOf(tab),
            onTap: (i) => setState(() => _tab = shown[i]),
          ),
        ),
      ],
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
    this.onRemove,
    this.onMove,
  });

  final ValueChanged<int>? onRemove;
  final void Function(int index, {required bool earlier})? onMove;
  final List<TrackSummary> tracks;
  final String empty;
  final ValueChanged<int> onTap;
  final EdgeInsets padding;

  Widget? _menu(int i) {
    if (onRemove == null || onMove == null || tracks[i].queueId == null) {
      return null;
    }
    return PopupMenuButton<VoidCallback>(
      tooltip: 'Change queue',
      icon: const Icon(Icons.more_vert, color: Colors.white54, size: 20),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        if (i > 0)
          PopupMenuItem(
              value: () => onMove!(i, earlier: true),
              child: const Text('Play earlier')),
        if (i + 1 < tracks.length)
          PopupMenuItem(
              value: () => onMove!(i, earlier: false),
              child: const Text('Play later')),
        PopupMenuItem(value: () => onRemove!(i), child: const Text('Remove')),
      ],
    );
  }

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
            _TrackRow(track: tracks[i], onTap: () => onTap(i), menu: _menu(i)),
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
    return SoftHoverTile(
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
