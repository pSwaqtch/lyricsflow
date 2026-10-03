import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' show ClientException;
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'album_background.dart';
import 'lyrics.dart';
import 'panels.dart';
import 'progress_line.dart';
import 'lyrics_view.dart';
import 'settings.dart';
import 'settings_screen.dart';
import 'soft_widgets.dart';
import 'spotify.dart';

const _pollInterval = Duration(milliseconds: 1500);
const _tickInterval = Duration(milliseconds: 50);

final _isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

/// macOS has its own animated full screen (own Space, restores the windowed
/// frame by itself), so the Windows workarounds below are skipped there.
final _nativeFullScreen = Platform.isMacOS;
const _windowedSize = Size(1280, 800);
const _windowSizeKey = 'window_size';

/// Last windowed size the user left the app at, if remembered.
Future<Size?> _savedWindowSize() async {
  final parts = (await SharedPreferences.getInstance())
      .getString(_windowSizeKey)
      ?.split(',')
      .map(double.tryParse)
      .toList();
  if (parts == null || parts.length != 2 || parts.contains(null)) return null;
  return Size(parts[0]!, parts[1]!);
}

/// Appends to `%TEMP%/lyricsflow.log` so problems are visible in release builds.
void log(String message) {
  debugPrint(message);
  try {
    File('${Directory.systemTemp.path}${Platform.pathSeparator}lyricsflow.log')
        .writeAsStringSync('${DateTime.now().toIso8601String()} $message\n',
            mode: FileMode.append);
  } catch (_) {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Release builds hide layout/render errors (widgets just vanish); log them.
  FlutterError.onError = (details) {
    log('flutter error: ${details.exceptionAsString()}');
    FlutterError.presentError(details);
  };
  final settings = SettingsController();
  await settings.load();
  final s = settings.value;
  if (_isDesktop) {
    await windowManager.ensureInitialized();
    final display = WidgetsBinding.instance.platformDispatcher.displays.first;
    final screen = display.size / display.devicePixelRatio;
    final saved = s.rememberWindowSize ? await _savedWindowSize() : null;
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        backgroundColor: Colors.black,
        title: 'Lyricsflow',
        // Windows, starting full screen: create the windowed frame at screen
        // size (macOS restores its own windowed frame, so it gets the normal
        // size and goes full screen after showing).
        // Leaving full screen restores this frame, and being screen-sized
        // means the first exit doesn't snap small before the shrink
        // animation runs; without a real frame, leaving full screen restores
        // a never-shown window and the app becomes invisible.
        size: s.startFullScreen && !_nativeFullScreen
            ? screen
            : (saved ?? _windowedSize),
        minimumSize: const Size(480, 360),
        center: true,
        fullScreen: s.startFullScreen && !_nativeFullScreen,
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
        // A hidden window can't enter macOS full screen; do it once shown.
        if (s.startFullScreen && _nativeFullScreen) {
          await windowManager.setFullScreen(true);
        }
      },
    );
  } else {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }
  if (s.keepAwake) unawaited(WakelockPlus.enable());
  runApp(LyricsflowApp(settings: settings));
}

class LyricsflowApp extends StatelessWidget {
  const LyricsflowApp({super.key, required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    return AppSettings(
      controller: settings,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: Colors.black),
        home: LyricsScreen(settings: settings),
      ),
    );
  }
}

enum _Phase { loading, needsLogin, running }

class LyricsScreen extends StatefulWidget {
  const LyricsScreen({super.key, required this.settings});

  final SettingsController settings;

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen>
    with WindowListener, SingleTickerProviderStateMixin {
  final _spotify = SpotifyClient();
  _Phase _phase = _Phase.loading;
  NowPlaying? _now;
  String? _trackId;
  List<LyricsOption> _options = const [];
  int _selected = 0;
  bool _loadingLyrics = false;
  List<LyricLine> _lines = const [];
  int _index = -1;
  bool _polling = false;
  String? _controlError;
  List<TrackSummary> _upNext = const [], _recent = const [];
  bool? _liked; // current song in Liked Songs? null while unknown
  SpotifyProfile? _profile;
  bool _settingsOpen = false;

  /// After an explicit log out, the next login lets the user pick an account.
  bool _chooseAccount = false;
  Timer? _pollTimer, _tickTimer, _errorTimer;

  Settings get _s => widget.settings.value;
  late Settings _applied = _s;

  /// Settings that need more than a rebuild: wakelock, re-timing the lyrics,
  /// re-ranking lyrics versions.
  void _onSettings() {
    final old = _applied, s = _applied = _s;
    if (s.keepAwake != old.keepAwake) {
      unawaited(s.keepAwake ? WakelockPlus.enable() : WakelockPlus.disable());
    }
    if (s.wordTiming != old.wordTiming && _options.isNotEmpty) {
      _showVersion(_selected);
    }
    if (s.preferNativeScript != old.preferNativeScript && _now != null) {
      _loadLyrics(_now!);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_onSettings);
    _lifecycle = AppLifecycleListener(onHide: _onHidden, onShow: _onShown);
    // Global key handler: unlike Shortcuts widgets it doesn't depend on
    // keyboard focus, which panel buttons/sliders/tabs take away when clicked.
    HardwareKeyboard.instance.addHandler(_onKey);
    // macOS app menu: Lyrics → Settings… (Cmd+,) is a native menu item, so
    // the key never reaches Flutter; the runner forwards it here.
    if (Platform.isMacOS) {
      const MethodChannel('lyricsflow/menu').setMethodCallHandler((call) async {
        if (call.method == 'openSettings') _openSettings();
      });
    }
    if (_isDesktop) {
      windowManager.addListener(this);
      _savedWindowSize().then((s) => _rememberedSize = s);
      // Reflect the real window state in the full-screen button.
      windowManager.isFullScreen().then((fs) {
        if (mounted) setState(() => _fullScreen = fs);
      });
    }
    if (clientId.isEmpty) return;
    _spotify.restore().then(
      (ok) => ok ? _start() : _setPhase(_Phase.needsLogin),
      onError: (Object e) {
        log('restore failed: $e');
        _setPhase(_Phase.needsLogin);
      },
    );
  }

  void _setPhase(_Phase p) => mounted ? setState(() => _phase = p) : null;

  void _start() {
    _setPhase(_Phase.running);
    _loadProfile();
    _startTimers();
  }

  void _startTimers() {
    _poll();
    _pollTimer?.cancel();
    _tickTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) => _poll());
    _tickTimer = Timer.periodic(_tickInterval, (_) => _tick());
  }

  // --- app hidden / shown (backgrounded on mobile, minimised on desktop) ---

  late final AppLifecycleListener _lifecycle;

  /// Nothing is visible: stop polling Spotify and ticking the lyrics, so a
  /// backgrounded phone app uses no network or battery.
  void _onHidden() {
    _pollTimer?.cancel();
    _tickTimer?.cancel();
    _pollTimer = _tickTimer = null;
  }

  /// Visible again: refresh at once and resume. Android drops immersive mode
  /// and the keep-awake flag with the window, so re-apply them.
  void _onShown() {
    if (_phase == _Phase.running && _pollTimer == null) _startTimers();
    if (!_isDesktop) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    if (_s.keepAwake) unawaited(WakelockPlus.enable());
  }

  /// Why the last login attempt failed, shown under the Connect button.
  String? _loginError;

  Future<void> _login({bool? chooseAccount}) async {
    if (_loginError != null) setState(() => _loginError = null);
    try {
      await _spotify.login(chooseAccount: chooseAccount ?? _chooseAccount);
      _chooseAccount = false;
      _start();
    } on LoginCancelledException {
      // Replaced by a newer login attempt (or logged out); nothing to do.
    } catch (e) {
      log('login failed: $e');
      if (!mounted) return;
      setState(() {
        _phase = _Phase.needsLogin;
        _loginError = switch (e) {
          SpotifyAuthException() => 'Spotify login failed: ${e.message}',
          SocketException() || ClientException() =>
            'Could not reach Spotify. Check the connection and try again.',
          _ => 'Login failed: $e',
        };
      });
    }
  }

  Future<void> _loadProfile() async {
    try {
      final p = await _spotify.profile();
      if (mounted && _phase == _Phase.running) setState(() => _profile = p);
    } catch (e) {
      log('profile failed: $e');
    }
  }

  /// Stops polling and forgets the account and everything loaded for it.
  /// Lyrics-version choices are keyed by track, so they are kept.
  Future<void> _logout({bool switchAccount = false}) async {
    _pollTimer?.cancel();
    _tickTimer?.cancel();
    _pollTimer = _tickTimer = null;
    await _spotify.logout();
    if (!mounted) return;
    setState(() {
      _phase = _Phase.needsLogin;
      _now = null;
      _trackId = null;
      _options = const [];
      _selected = 0;
      _lines = const [];
      _index = -1;
      _upNext = _recent = const [];
      _liked = null;
      _profile = null;
      _controlError = null;
      _chooseAccount = true;
    });
    if (switchAccount) await _login(chooseAccount: true);
  }

  void _openSettings() {
    if (!_settingsOpen) setState(() => _settingsOpen = true);
  }

  void _closeSettings() {
    if (_settingsOpen) setState(() => _settingsOpen = false);
  }

  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    try {
      final now = await _spotify.nowPlaying();
      // Logged out while the request was in flight: drop the result.
      if (!mounted || _phase != _Phase.running) return;
      _now = now;
      if (now?.id != _trackId) {
        _trackId = now?.id;
        setState(() {
          _options = const [];
          _selected = 0;
          _lines = const [];
          _index = -1;
        });
        if (now != null) _loadLyrics(now);
        _loadQueue();
        _loadLiked(now?.id);
      } else {
        setState(() {}); // refresh play state / panel info
      }
    } on SpotifyAuthException catch (e) {
      log('auth error: $e');
      await _logout();
      _chooseAccount = false; // expired, not a deliberate log out
    } catch (e) {
      // Network hiccup: keep the last known state and try again next poll.
      log('poll failed: $e');
    } finally {
      _polling = false;
    }
  }

  static String _choiceKey(String trackId) => 'lyrics_choice_$trackId';

  Future<void> _loadLyrics(NowPlaying track) async {
    setState(() => _loadingLyrics = true);
    final options = await fetchLyricsOptions(
      title: track.title,
      artist: track.artist,
      album: track.album,
      durationMs: track.durationMs,
      preferNativeScript: _s.preferNativeScript,
    );
    if (!mounted || _trackId != track.id) return;

    // Reuse the version picked last time for this track, if still available.
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getInt(_choiceKey(track.id));
    final i = options.indexWhere((o) => o.id == saved);

    setState(() {
      _loadingLyrics = false;
      _options = options;
    });
    _showVersion(i < 0 ? 0 : i);
  }

  void _showVersion(int i) {
    if (i >= _options.length) return;
    setState(() {
      _selected = i;
      _lines = _options[i].linesFor(_s.wordTiming);
      _index = -1;
    });
    _tick();
  }

  Future<void> _selectVersion(int i) async {
    _showVersion(i);
    final id = _trackId;
    if (id == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_choiceKey(id), _options[i].id);
  }

  // --- playback controls ---

  Future<void> _control(Future<void> Function() action) async {
    try {
      await action();
      if (_controlError != null) setState(() => _controlError = null);
    } catch (e) {
      log('control failed: $e');
      _errorTimer?.cancel();
      setState(() => _controlError = e is SpotifyControlException
          ? e.message
          : 'Could not reach Spotify.');
      _errorTimer = Timer(const Duration(seconds: 6), () {
        if (mounted) setState(() => _controlError = null);
      });
    }
    // Spotify takes a moment to apply commands; refresh soon after.
    Timer(const Duration(milliseconds: 350), _poll);
  }

  /// Playback commands need Premium; on a known Free account say so instead
  /// of sending a request Spotify will refuse.
  bool get _canControl => _profile?.canControlPlayback ?? true;

  Future<void> _playback(Future<void> Function() action) => _canControl
      ? _control(action)
      : _control(() async => throw SpotifyControlException(
          'Playback control needs Spotify Premium.'));

  void _playPause() => _playback(
      () => (_now?.isPlaying ?? false) ? _spotify.pause() : _spotify.play());
  void _next() => _playback(_spotify.next);
  void _previous() => _playback(_spotify.previous);
  void _seek(int ms) => _playback(() => _spotify.seek(ms));
  void _setVolume(int percent) => _playback(() => _spotify.setVolume(percent));

  Future<void> _loadLiked(String? trackId) async {
    setState(() => _liked = null);
    if (trackId == null) return;
    try {
      final liked = await _spotify.isLiked(trackId);
      if (mounted && _trackId == trackId) setState(() => _liked = liked);
    } catch (e) {
      log('liked check failed: $e');
    }
  }

  /// Flips Liked Songs for the current song: updates the heart at once and
  /// puts it back if Spotify refuses.
  Future<void> _toggleLike() async {
    final id = _trackId, was = _liked;
    if (id == null || was == null) return;
    setState(() => _liked = !was);
    try {
      await _spotify.setLiked(id, !was);
    } catch (e) {
      log('like failed: $e');
      if (mounted && _trackId == id) {
        setState(() {
          _liked = was;
          _controlError = e is SpotifyControlException
              ? e.message
              : 'Could not update Liked Songs.';
        });
      }
    }
  }

  /// Refreshes "Up next" and "Recently played" (on track change and whenever
  /// the left panel opens).
  Future<void> _loadQueue() async {
    try {
      final results =
          await Future.wait([_spotify.queue(), _spotify.recentlyPlayed()]);
      if (!mounted) return;
      setState(() {
        _upNext = results[0];
        _recent = results[1];
      });
    } catch (e) {
      log('queue failed: $e');
    }
  }

  /// Highlight slightly early (Settings offset) so lines feel in time with
  /// the vocals.
  int _positionMs() => (_now?.positionMs ?? 0) + _s.offsetMs;

  void _tick() {
    if (_now == null || _lines.isEmpty) return;
    final pos = _positionMs();
    var idx = -1;
    for (var i = 0; i < _lines.length && _lines[i].ms <= pos; i++) {
      idx = i;
    }
    if (idx != _index) setState(() => _index = idx);
  }

  late bool _fullScreen = _isDesktop && _s.startFullScreen;

  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final key = e.logicalKey;
    final kb = HardwareKeyboard.instance;
    // Ctrl+, (Cmd+, on macOS) always toggles settings, even with shortcuts
    // off, so they can be turned back on.
    if (key == LogicalKeyboardKey.comma &&
        (kb.isControlPressed || kb.isMetaPressed)) {
      _settingsOpen ? _closeSettings() : _openSettings();
      return true;
    }
    if (_settingsOpen) {
      if (key == LogicalKeyboardKey.escape) {
        _closeSettings();
        return true;
      }
      // Typing in a settings field (font names) must not play/pause.
      return false;
    }
    if (!_s.keyboardShortcuts) return false;
    if (key == LogicalKeyboardKey.f11) {
      log('key: F11 -> toggle full screen');
      _toggleFullScreen();
    } else if (key == LogicalKeyboardKey.escape) {
      log('key: Esc (full screen: $_fullScreen)');
      if (!_fullScreen) return false; // like browsers: Esc only leaves
      _toggleFullScreen();
    } else if (key == LogicalKeyboardKey.space) {
      _playPause();
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _next();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _previous();
    } else {
      return false;
    }
    return true;
  }

  // Double-click detection on raw pointer events: it stays out of the gesture
  // arena, so single clicks on lyric lines still seek instantly.
  static const _doubleClickTime = Duration(milliseconds: 320);
  static const _doubleClickSlop = 24.0;
  DateTime? _lastDown;
  Offset? _lastDownAt;

  void _onPointerDown(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.touch && _touchId == null) {
      _touchId = e.pointer;
      _touchStart = e.position;
      _touchFired = false;
    }
    // Right-click anywhere on the lyrics opens settings (the way back in
    // when the left panel is turned off).
    if (e.buttons == kSecondaryMouseButton) {
      _openSettings();
      return;
    }
    if (e.buttons != kPrimaryMouseButton || !_s.doubleClickFullScreen) return;
    final now = DateTime.now();
    final isDouble = _lastDown != null &&
        now.difference(_lastDown!) < _doubleClickTime &&
        (e.position - _lastDownAt!).distance < _doubleClickSlop;
    if (isDouble) {
      _lastDown = null; // a triple click doesn't toggle twice
      _toggleFullScreen();
    } else {
      _lastDown = now;
      _lastDownAt = e.position;
    }
  }

  // --- two-finger horizontal swipe opens the matching side panel ---

  final _leftPanel = GlobalKey<EdgePanelState>();
  final _rightPanel = GlobalKey<EdgePanelState>();
  static const _swipeDistance = 80.0; // logical px of sideways travel
  double _swipeDx = 0;
  bool _swipeFired = false;
  DateTime _lastSwipe = DateTime(0);

  /// [dx] > 0 means the fingers moved right (pull the left panel in).
  void _onSwipe(double dx, double dy) {
    final now = DateTime.now();
    // Wheel-style events have no start/end; treat a pause as a new gesture.
    if (now.difference(_lastSwipe) > const Duration(milliseconds: 300)) {
      _swipeDx = 0;
      _swipeFired = false;
    }
    _lastSwipe = now;
    if (_swipeFired || dx.abs() <= dy.abs()) return; // mostly vertical: scroll
    if (!_s.swipeOpensPanels || _settingsOpen) return;
    _swipeDx += dx;
    if (_swipeDx.abs() < _swipeDistance) return;
    _swipeFired = true;
    _swipePanels(_swipeDx > 0);
  }

  /// Fingers moving right: push an open right panel away, else pull the left
  /// one in (and the mirror image for a leftward swipe).
  void _swipePanels(bool fingersRight) {
    final left = _leftPanel.currentState, right = _rightPanel.currentState;
    if (fingersRight) {
      right?.isOpen == true ? right!.close() : left?.peek();
    } else {
      left?.isOpen == true ? left!.close() : right?.peek();
    }
  }

  // --- one-finger touch swipe (phones, tablets, touch screens) ---
  // Watched on raw pointer events over the lyrics, so it never competes with
  // the lyrics' vertical scrolling or line taps in the gesture arena. Swipes
  // that start on an open panel don't reach this listener, so dragging its
  // seek or volume slider can't close it; tap outside (or wait) to close.
  int? _touchId;
  Offset _touchStart = Offset.zero;
  bool _touchFired = false;

  void _onTouchMove(PointerMoveEvent e) {
    if (e.pointer != _touchId || _touchFired) return;
    final d = e.position - _touchStart;
    // Clearly sideways and far enough; anything steeper is a scroll.
    if (d.dx.abs() < _swipeDistance * 0.75 || d.dx.abs() < d.dy.abs() * 1.5) {
      return;
    }
    _touchFired = true;
    if (_s.swipeOpensPanels && !_settingsOpen) _swipePanels(d.dx > 0);
  }

  void _onTouchEnd(PointerEvent e) {
    if (e.pointer == _touchId) _touchId = null;
  }

  void _onPointerSignal(PointerSignalEvent e) {
    // Touchpads that report as horizontal wheel scrolling: content scrolls
    // opposite to the fingers, so flip the sign.
    if (e is PointerScrollEvent) _onSwipe(-e.scrollDelta.dx, e.scrollDelta.dy);
  }

  void _onPanZoomUpdate(PointerPanZoomUpdateEvent e) =>
      _onSwipe(e.panDelta.dx, e.panDelta.dy);

  void _onPanZoomEnd(PointerPanZoomEndEvent e) {
    _swipeDx = 0;
    _swipeFired = false;
  }

  // The title bar's maximize button means "make it big": go true full
  // screen instead of a maximized window that keeps the title bar.
  @override
  void onWindowMaximize() async {
    // macOS: the green button already means full screen; zoom stays zoom.
    if (_switching || _nativeFullScreen) return;
    await _switchMode(() async {
      await windowManager.unmaximize();
      await _enterFullScreen();
    });
    if (mounted) setState(() => _fullScreen = true);
  }

  @override
  void onWindowEnterFullScreen() {
    if (mounted) setState(() => _fullScreen = true);
  }

  @override
  void onWindowLeaveFullScreen() {
    if (mounted) setState(() => _fullScreen = false);
  }

  /// Windowed size to restore when leaving full screen (remembered across
  /// launches when the setting is on).
  Size? _rememberedSize;
  Timer? _saveSize;

  @override
  void onWindowResized() {
    if (_fullScreen || _switching || !_s.rememberWindowSize) return;
    _saveSize?.cancel();
    _saveSize = Timer(const Duration(milliseconds: 500), () async {
      // Also ask the window: macOS resizes during its full-screen animation.
      if (_fullScreen || _switching || await windowManager.isFullScreen()) {
        return;
      }
      final size = await windowManager.getSize();
      _rememberedSize = size;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_windowSizeKey, '${size.width},${size.height}');
    });
  }

  // Windows has no animated full-screen transition, and resizing the real
  // window frame by frame stutters (each step rebuilds the render surface).
  // So the window switches instantly, like native apps, and the *content*
  // animates from where it was on screen to its new place: a GPU-only
  // transform that stays smooth.
  bool _switching = false;
  late final AnimationController _zoom = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: 1,
  );

  /// Where the content was before the switch, in the new window's coordinates.
  Rect? _zoomFrom;

  Future<void> _toggleFullScreen() async {
    if (!_isDesktop || _switching) return;
    final next = !await windowManager.isFullScreen();
    await _switchMode(next ? _enterFullScreen : _exitFullScreen);
    if (mounted) setState(() => _fullScreen = next);
  }

  Future<void> _enterFullScreen() async {
    if (_nativeFullScreen) return windowManager.setFullScreen(true);
    final before = await windowManager.getBounds();
    await windowManager.setFullScreen(true);
    _zoomFromOld(before, Offset.zero & _screenRect.size);
  }

  Future<void> _exitFullScreen() async {
    if (_nativeFullScreen) return windowManager.setFullScreen(false);
    final before = _screenRect;
    await windowManager.setFullScreen(false);
    final after = _windowedRect;
    await windowManager.setBounds(after);
    await windowManager.show();
    await windowManager.focus();
    _zoomFromOld(before, after);
  }

  /// Starts the content off at [before] (old on-screen rect) and animates it
  /// into the new window occupying [after].
  void _zoomFromOld(Rect before, Rect after) {
    if (!mounted) return;
    setState(() => _zoomFrom = before.shift(-after.topLeft));
    _zoom.forward(from: 0);
  }

  /// Applies the zoom transform to [child] (identity once finished).
  Widget _zoomed(Widget child) => AnimatedBuilder(
        animation: _zoom,
        child: child,
        builder: (context, child) {
          final from = _zoomFrom;
          if (from == null || _zoom.isCompleted) return child!;
          final size = MediaQuery.sizeOf(context);
          final full = Offset.zero & size;
          final t = Curves.easeOutCubic.transform(_zoom.value);
          final r = Rect.lerp(from, full, t)!;
          // Uniform scale (by width) so text never stretches.
          final scale = r.width / size.width;
          final shift = r.center - full.center;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.translationValues(shift.dx, shift.dy, 0)
              ..scaleByDouble(scale, scale, 1, 1),
            child: child,
          );
        },
      );

  /// The screen the app is on, in logical pixels.
  Rect get _screenRect {
    final display = View.of(context).display;
    return Offset.zero & (display.size / display.devicePixelRatio);
  }

  Rect get _windowedRect {
    final size = _s.rememberWindowSize
        ? (_rememberedSize ?? _windowedSize)
        : _windowedSize;
    final screen = _screenRect;
    return Rect.fromCenter(
      center: screen.center,
      width: size.width.clamp(480.0, screen.width),
      height: size.height.clamp(360.0, screen.height),
    );
  }

  Future<void> _switchMode(Future<void> Function() change) async {
    setState(() => _switching = true);
    log('switch: start');
    try {
      // window_manager calls can fail to complete on Windows; don't wait
      // forever, or the app would ignore every later toggle.
      await change().timeout(const Duration(seconds: 3));
    } catch (e) {
      log('switch: $e');
    } finally {
      if (mounted) setState(() => _switching = false);
      log('switch: done');
    }
  }

  // --- playing from the right panel's lists ---

  /// Queue songs can't be jumped to directly; skip forward to reach one,
  /// which keeps the rest of the queue intact.
  void _playUpNext(int i) => _playFromList(() => _spotify.skip(i + 1));

  void _playRecent(int i) {
    final t = _recent[i];
    _playFromList(() => _spotify.playTrack(t.uri, contextUri: t.contextUri));
  }

  Future<void> _playFromList(Future<void> Function() action) async {
    await _playback(action);
    // Spotify updates the queue / history shortly after the change.
    Timer(const Duration(milliseconds: 900), _loadQueue);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _tickTimer?.cancel();
    _errorTimer?.cancel();
    _saveSize?.cancel();
    widget.settings.removeListener(_onSettings);
    _lifecycle.dispose();
    HardwareKeyboard.instance.removeHandler(_onKey);
    if (_isDesktop) windowManager.removeListener(this);
    _zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Keys are handled globally in [_onKey]; no focus-bound shortcuts here.
    final s = AppSettings.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      // Swipes are watched over the whole window, panels included, so an open
      // panel can be swiped closed while the pointer is on it.
      body: Listener(
        onPointerSignal: _onPointerSignal,
        onPointerPanZoomUpdate: _onPanZoomUpdate,
        onPointerPanZoomEnd: _onPanZoomEnd,
        behavior: HitTestBehavior.translucent,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Double-click on the background/lyrics toggles full screen.
            // Panels sit above this in the stack, so double-clicks on
            // their buttons never reach it.
            Listener(
              onPointerDown: _onPointerDown,
              onPointerMove: _onTouchMove,
              onPointerUp: _onTouchEnd,
              onPointerCancel: _onTouchEnd,
              behavior: HitTestBehavior.translucent,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Background fills the new window at once (no black edges);
                  // only the lyrics zoom between old and new placement.
                  AlbumBackground(artUrl: _now?.artUrl),
                  _zoomed(_body()),
                ],
              ),
            ),
            if (_phase == _Phase.running && _now != null)
              ProgressLine(
                position: () => _now?.positionMs ?? 0,
                durationMs: _now!.durationMs,
                playing: _now!.isPlaying,
              ),
            if (_phase == _Phase.running && s.leftPanel)
              EdgePanel(
                key: _leftPanel,
                left: true,
                hoverOpens: s.hoverOpensPanels,
                autoHide: s.autoHide,
                child: NowPlayingPanel(
                  now: _now,
                  position: () => _now?.positionMs ?? 0,
                  onPlayPause: _playPause,
                  onNext: _next,
                  onPrevious: _previous,
                  onSeek: _seek,
                  onVolume: _setVolume,
                  isFullScreen: _fullScreen,
                  onToggleFullScreen: _isDesktop ? _toggleFullScreen : null,
                  liked: _liked,
                  onToggleLike: _toggleLike,
                  error: _controlError,
                  canControl: _canControl,
                  onOpenSettings: _openSettings,
                ),
              ),
            if (_phase == _Phase.running && s.rightPanel)
              EdgePanel(
                key: _rightPanel,
                left: false,
                hoverOpens: s.hoverOpensPanels,
                autoHide: s.autoHide,
                onOpen: _loadQueue,
                verticalPadding: 0, // lists run the full height
                child: RightPanel(
                  options: _options,
                  selected: _selected,
                  loading: _loadingLyrics,
                  onSelect: _selectVersion,
                  upNext: _upNext,
                  recent: _recent,
                  onPlayUpNext: _playUpNext,
                  onPlayRecent: _playRecent,
                ),
              ),
            // Settings overlay, above everything (fades in and out).
            IgnorePointer(
              ignoring: !_settingsOpen,
              child: AnimatedOpacity(
                opacity: _settingsOpen ? 1 : 0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                child: _settingsOpen
                    ? SettingsScreen(
                        controller: widget.settings,
                        isDesktop: _isDesktop,
                        onClose: _closeSettings,
                        account: AccountInfo(
                          loggedIn: _phase == _Phase.running,
                          profile: _profile,
                          onLogin: () {
                            _closeSettings();
                            _login();
                          },
                          onLogout: () {
                            _closeSettings();
                            _logout();
                          },
                          onSwitchAccount: () {
                            _closeSettings();
                            _logout(switchAccount: true);
                          },
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (clientId.isEmpty) {
      return const _Hint(
          'Run with --dart-define=SPOTIFY_CLIENT_ID=<your client id>');
    }
    switch (_phase) {
      case _Phase.loading:
        return const SizedBox.shrink();
      case _Phase.needsLogin:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SoftTextButton(
                label: 'Connect Spotify',
                icon: Icons.login_rounded,
                color: Colors.white70,
                onTap: _login,
              ),
              if (_loginError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
                  child: Text(_loginError!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: Color(0xFFFFB4A9), fontSize: 13)),
                ),
              const SizedBox(height: 10),
              SoftIconButton(
                tooltip: 'Settings ($settingsShortcut)',
                onTap: _openSettings,
                icon: const Icon(Icons.settings_rounded),
              ),
            ],
          ),
        );
      case _Phase.running:
        if (_now == null) return const SizedBox.shrink();
        if (_lines.isEmpty) return const _Hint('•  •  •');
        return LyricsView(
          lines: _lines,
          index: _index,
          position: _positionMs,
          // Clicking a line seeks, which needs Premium.
          onLineTap: _canControl ? _seek : null,
        );
    }
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Text(text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white24, fontSize: 18)),
      );
}
