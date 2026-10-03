import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lyrics.dart' show WordTiming;

/// Shortcut labels as shown in hints (macOS uses its own symbols).
final settingsShortcut = Platform.isMacOS ? '⌘,' : 'Ctrl+,';
final fullScreenShortcut = Platform.isMacOS ? '⌃⌘F / Esc' : 'F11 / Esc';

/// How the active line lights up.
enum HighlightStyle {
  /// Continuous left→right sweep through each word.
  flow,

  /// Each word lights up whole when it starts.
  words,

  /// The whole line lights up, no per-word timing.
  line,
}

enum LyricsAlignment { center, left }

enum BackgroundMode { living, staticBlur, solid, black }

/// Soft glow behind buttons/selections, or solid filled shapes.
enum ControlLook { glow, solid }

enum PanelTrigger { hover, swipe, both }

enum RightTab { lyrics, upNext, recent }

/// Every user-facing preference. Immutable; change it through
/// [SettingsController.update]. Unknown or missing keys in saved JSON fall
/// back to the defaults below, so new settings never break old saves.
@immutable
class Settings {
  const Settings({
    // lyrics
    this.highlight = HighlightStyle.flow,
    this.glow = true,
    this.glowStrength = 1.0,
    this.wordLift = true,
    this.alignment = LyricsAlignment.center,
    this.textScale = 1.0,
    this.blurInactive = true,
    this.dimInactive = true,
    this.dimLevel = 0.32,
    this.contextLines = 0,
    this.offsetMs = 100,
    this.commaPause = 1.2,
    this.stopPause = 2.0,
    this.lastWordHold = 1.0,
    this.instrumentalDots = true,
    this.preferNativeScript = true,
    // fonts
    this.fonts = const {},
    this.fontWeight = 800,
    // background & visuals
    this.background = BackgroundMode.living,
    this.backgroundColor = 0xFF101018,
    this.motionSpeed = 1.0,
    this.tint = 0.15,
    this.colourBoost = 1.35,
    this.grain = true,
    this.progressLine = true,
    this.progressBrightness = 1.0,
    this.twinkle = true,
    this.controlLook = ControlLook.glow,
    // panels & controls
    this.leftPanel = true,
    this.rightPanel = true,
    this.panelTrigger = PanelTrigger.both,
    this.autoHideMs = 3500,
    this.rightTabs = const {RightTab.lyrics, RightTab.upNext, RightTab.recent},
    this.showVolume = true,
    this.showLike = true,
    this.showFullScreenButton = true,
    this.showTimes = true,
    // window & behaviour
    this.startFullScreen = true,
    this.rememberWindowSize = true,
    this.doubleClickFullScreen = true,
    this.keepAwake = true,
    this.keyboardShortcuts = true,
  });

  // --- lyrics ---
  final HighlightStyle highlight;
  final bool glow;

  /// Multiplier on glow opacity and blur (0..2).
  final double glowStrength;
  final bool wordLift;
  final LyricsAlignment alignment;

  /// Scale on top of the width-based font size.
  final double textScale;
  final bool blurInactive, dimInactive;

  /// Brightness of unsung / inactive words (0..1).
  final double dimLevel;

  /// Lines shown either side of the active one; 0 = all.
  final int contextLines;

  /// Highlight this much early (negative = late), to line up with vocals.
  final int offsetMs;

  /// Word-timing weights, in syllable units (see `lyrics.dart`).
  final double commaPause, stopPause, lastWordHold;
  final bool instrumentalDots;

  /// Prefer lyrics in the song's own script over romanized copies.
  final bool preferNativeScript;

  // --- fonts ---
  /// Font family per script name (as returned by `scriptName`); missing or
  /// empty = system default.
  final Map<String, String> fonts;
  final int fontWeight;

  // --- background & visuals ---
  final BackgroundMode background;
  final int backgroundColor; // ARGB, for [BackgroundMode.solid]
  final double motionSpeed; // 0 = still
  final double tint; // darkening overlay, 0..1
  final double colourBoost; // saturation
  final bool grain;
  final bool progressLine;
  final double progressBrightness;
  final bool twinkle;
  final ControlLook controlLook;

  // --- panels & controls ---
  final bool leftPanel, rightPanel;
  final PanelTrigger panelTrigger;

  /// Idle time before a swipe-opened panel hides and the lyrics re-follow.
  final int autoHideMs;
  final Set<RightTab> rightTabs;
  final bool showVolume, showLike, showFullScreenButton, showTimes;

  // --- window & behaviour ---
  final bool startFullScreen, rememberWindowSize;
  final bool doubleClickFullScreen, keepAwake, keyboardShortcuts;

  Duration get autoHide => Duration(milliseconds: autoHideMs);
  bool get hoverOpensPanels => panelTrigger != PanelTrigger.swipe;
  bool get swipeOpensPanels => panelTrigger != PanelTrigger.hover;

  WordTiming get wordTiming => WordTiming(
      commaPause: commaPause, stopPause: stopPause, lastWordHold: lastWordHold);

  /// Font family for [script], or null for the system default.
  String? fontFor(String script) {
    final f = fonts[script]?.trim();
    return f == null || f.isEmpty ? null : f;
  }

  /// Every configured family, used as fallbacks for mixed-script lines.
  List<String> get fontFallback => [
        for (final f in fonts.values)
          if (f.trim().isNotEmpty) f.trim(),
      ];

  Settings copyWith({
    HighlightStyle? highlight,
    bool? glow,
    double? glowStrength,
    bool? wordLift,
    LyricsAlignment? alignment,
    double? textScale,
    bool? blurInactive,
    bool? dimInactive,
    double? dimLevel,
    int? contextLines,
    int? offsetMs,
    double? commaPause,
    double? stopPause,
    double? lastWordHold,
    bool? instrumentalDots,
    bool? preferNativeScript,
    Map<String, String>? fonts,
    int? fontWeight,
    BackgroundMode? background,
    int? backgroundColor,
    double? motionSpeed,
    double? tint,
    double? colourBoost,
    bool? grain,
    bool? progressLine,
    double? progressBrightness,
    bool? twinkle,
    ControlLook? controlLook,
    bool? leftPanel,
    bool? rightPanel,
    PanelTrigger? panelTrigger,
    int? autoHideMs,
    Set<RightTab>? rightTabs,
    bool? showVolume,
    bool? showLike,
    bool? showFullScreenButton,
    bool? showTimes,
    bool? startFullScreen,
    bool? rememberWindowSize,
    bool? doubleClickFullScreen,
    bool? keepAwake,
    bool? keyboardShortcuts,
  }) =>
      Settings(
        highlight: highlight ?? this.highlight,
        glow: glow ?? this.glow,
        glowStrength: glowStrength ?? this.glowStrength,
        wordLift: wordLift ?? this.wordLift,
        alignment: alignment ?? this.alignment,
        textScale: textScale ?? this.textScale,
        blurInactive: blurInactive ?? this.blurInactive,
        dimInactive: dimInactive ?? this.dimInactive,
        dimLevel: dimLevel ?? this.dimLevel,
        contextLines: contextLines ?? this.contextLines,
        offsetMs: offsetMs ?? this.offsetMs,
        commaPause: commaPause ?? this.commaPause,
        stopPause: stopPause ?? this.stopPause,
        lastWordHold: lastWordHold ?? this.lastWordHold,
        instrumentalDots: instrumentalDots ?? this.instrumentalDots,
        preferNativeScript: preferNativeScript ?? this.preferNativeScript,
        fonts: fonts ?? this.fonts,
        fontWeight: fontWeight ?? this.fontWeight,
        background: background ?? this.background,
        backgroundColor: backgroundColor ?? this.backgroundColor,
        motionSpeed: motionSpeed ?? this.motionSpeed,
        tint: tint ?? this.tint,
        colourBoost: colourBoost ?? this.colourBoost,
        grain: grain ?? this.grain,
        progressLine: progressLine ?? this.progressLine,
        progressBrightness: progressBrightness ?? this.progressBrightness,
        twinkle: twinkle ?? this.twinkle,
        controlLook: controlLook ?? this.controlLook,
        leftPanel: leftPanel ?? this.leftPanel,
        rightPanel: rightPanel ?? this.rightPanel,
        panelTrigger: panelTrigger ?? this.panelTrigger,
        autoHideMs: autoHideMs ?? this.autoHideMs,
        rightTabs: rightTabs ?? this.rightTabs,
        showVolume: showVolume ?? this.showVolume,
        showLike: showLike ?? this.showLike,
        showFullScreenButton: showFullScreenButton ?? this.showFullScreenButton,
        showTimes: showTimes ?? this.showTimes,
        startFullScreen: startFullScreen ?? this.startFullScreen,
        rememberWindowSize: rememberWindowSize ?? this.rememberWindowSize,
        doubleClickFullScreen:
            doubleClickFullScreen ?? this.doubleClickFullScreen,
        keepAwake: keepAwake ?? this.keepAwake,
        keyboardShortcuts: keyboardShortcuts ?? this.keyboardShortcuts,
      );

  Map<String, Object> toJson() => {
        'highlight': highlight.name,
        'glow': glow,
        'glowStrength': glowStrength,
        'wordLift': wordLift,
        'alignment': alignment.name,
        'textScale': textScale,
        'blurInactive': blurInactive,
        'dimInactive': dimInactive,
        'dimLevel': dimLevel,
        'contextLines': contextLines,
        'offsetMs': offsetMs,
        'commaPause': commaPause,
        'stopPause': stopPause,
        'lastWordHold': lastWordHold,
        'instrumentalDots': instrumentalDots,
        'preferNativeScript': preferNativeScript,
        'fonts': fonts,
        'fontWeight': fontWeight,
        'background': background.name,
        'backgroundColor': backgroundColor,
        'motionSpeed': motionSpeed,
        'tint': tint,
        'colourBoost': colourBoost,
        'grain': grain,
        'progressLine': progressLine,
        'progressBrightness': progressBrightness,
        'twinkle': twinkle,
        'controlLook': controlLook.name,
        'leftPanel': leftPanel,
        'rightPanel': rightPanel,
        'panelTrigger': panelTrigger.name,
        'autoHideMs': autoHideMs,
        'rightTabs': [
          for (final t in RightTab.values)
            if (rightTabs.contains(t)) t.name
        ],
        'showVolume': showVolume,
        'showLike': showLike,
        'showFullScreenButton': showFullScreenButton,
        'showTimes': showTimes,
        'startFullScreen': startFullScreen,
        'rememberWindowSize': rememberWindowSize,
        'doubleClickFullScreen': doubleClickFullScreen,
        'keepAwake': keepAwake,
        'keyboardShortcuts': keyboardShortcuts,
      };

  factory Settings.fromJson(Map<String, dynamic> j) {
    const d = Settings();
    bool b(String k, bool def) => j[k] is bool ? j[k] as bool : def;
    double n(String k, double def) =>
        j[k] is num ? (j[k] as num).toDouble() : def;
    int i(String k, int def) => j[k] is num ? (j[k] as num).round() : def;
    T e<T extends Enum>(String k, List<T> values, T def) =>
        values.where((v) => v.name == j[k]).firstOrNull ?? def;

    final fonts = j['fonts'];
    final tabs = j['rightTabs'];
    return Settings(
      highlight: e('highlight', HighlightStyle.values, d.highlight),
      glow: b('glow', d.glow),
      glowStrength: n('glowStrength', d.glowStrength),
      wordLift: b('wordLift', d.wordLift),
      alignment: e('alignment', LyricsAlignment.values, d.alignment),
      textScale: n('textScale', d.textScale),
      blurInactive: b('blurInactive', d.blurInactive),
      dimInactive: b('dimInactive', d.dimInactive),
      dimLevel: n('dimLevel', d.dimLevel),
      contextLines: i('contextLines', d.contextLines),
      offsetMs: i('offsetMs', d.offsetMs),
      commaPause: n('commaPause', d.commaPause),
      stopPause: n('stopPause', d.stopPause),
      lastWordHold: n('lastWordHold', d.lastWordHold),
      instrumentalDots: b('instrumentalDots', d.instrumentalDots),
      preferNativeScript: b('preferNativeScript', d.preferNativeScript),
      fonts: fonts is Map
          ? {
              for (final MapEntry(:key, :value) in fonts.entries)
                if (key is String && value is String) key: value,
            }
          : d.fonts,
      fontWeight: i('fontWeight', d.fontWeight).clamp(100, 900),
      background: e('background', BackgroundMode.values, d.background),
      backgroundColor: i('backgroundColor', d.backgroundColor),
      motionSpeed: n('motionSpeed', d.motionSpeed),
      tint: n('tint', d.tint),
      colourBoost: n('colourBoost', d.colourBoost),
      grain: b('grain', d.grain),
      progressLine: b('progressLine', d.progressLine),
      progressBrightness: n('progressBrightness', d.progressBrightness),
      twinkle: b('twinkle', d.twinkle),
      controlLook: e('controlLook', ControlLook.values, d.controlLook),
      leftPanel: b('leftPanel', d.leftPanel),
      rightPanel: b('rightPanel', d.rightPanel),
      panelTrigger: e('panelTrigger', PanelTrigger.values, d.panelTrigger),
      autoHideMs: i('autoHideMs', d.autoHideMs),
      rightTabs: tabs is List
          ? {
              for (final t in RightTab.values)
                if (tabs.contains(t.name)) t,
            }
          : d.rightTabs,
      showVolume: b('showVolume', d.showVolume),
      showLike: b('showLike', d.showLike),
      showFullScreenButton: b('showFullScreenButton', d.showFullScreenButton),
      showTimes: b('showTimes', d.showTimes),
      startFullScreen: b('startFullScreen', d.startFullScreen),
      rememberWindowSize: b('rememberWindowSize', d.rememberWindowSize),
      doubleClickFullScreen:
          b('doubleClickFullScreen', d.doubleClickFullScreen),
      keepAwake: b('keepAwake', d.keepAwake),
      keyboardShortcuts: b('keyboardShortcuts', d.keyboardShortcuts),
    );
  }
}

/// Holds the live [Settings] and persists every change to
/// shared_preferences as one JSON value.
class SettingsController extends ValueNotifier<Settings> {
  SettingsController([super.value = const Settings()]);

  static const storageKey = 'settings_v1';

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null) return;
    try {
      value = Settings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // Corrupt save: keep defaults rather than refusing to start.
    }
  }

  Timer? _save;

  /// Applies [change] at once (listeners rebuild live) and saves shortly
  /// after, so dragging a slider doesn't write to disk every frame.
  void update(Settings Function(Settings s) change) {
    value = change(value);
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 300), flush);
  }

  /// Writes pending changes now.
  Future<void> flush() async {
    _save?.cancel();
    _save = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, jsonEncode(value.toJson()));
  }

  Future<void> reset() {
    value = const Settings();
    return flush();
  }

  @override
  void dispose() {
    if (_save != null) flush();
    super.dispose();
  }
}

/// Exposes the settings to the widget tree; widgets that read them via
/// [AppSettings.of] rebuild whenever a setting changes.
class AppSettings extends InheritedNotifier<SettingsController> {
  const AppSettings({
    super.key,
    required SettingsController controller,
    required super.child,
  }) : super(notifier: controller);

  /// Current settings, or the defaults when there is no [AppSettings] above
  /// (e.g. widgets pumped on their own in tests).
  static Settings of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<AppSettings>()
          ?.notifier
          ?.value ??
      const Settings();

  static SettingsController? controllerOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppSettings>()?.notifier;
}
