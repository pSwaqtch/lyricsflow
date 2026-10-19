import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'settings.dart';
import 'soft_widgets.dart';
import 'playback/models.dart';
import 'playback/music_client.dart';
import 'playback/provider_picker.dart';

/// Account actions and state shown in the settings' Account section.
class AccountInfo {
  const AccountInfo({
    required this.loggedIn,
    this.profile,
    this.onLogin,
    this.onLogout,
    this.onSwitchAccount,
    this.source = MusicSource.spotify,
    this.appleMusicAvailable = false,
    this.changingSource = false,
    this.onSourceChanged,
    this.onSearch,
  });

  final bool loggedIn;
  final MusicAccount? profile;
  final MusicSource source;
  final bool appleMusicAvailable, changingSource;
  final ValueChanged<MusicSource>? onSourceChanged;
  final VoidCallback? onSearch;
  final VoidCallback? onLogin, onLogout, onSwitchAccount;
}

/// Settings overlay: a soft, borderless card over the lyrics with a category
/// list on the left. Every change applies live and is saved automatically.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.controller,
    required this.account,
    required this.onClose,
    this.isDesktop = true,
    this.initialSection = 0,
    this.onOpenDevices,
  });

  final SettingsController controller;
  final AccountInfo account;
  final VoidCallback onClose;
  final VoidCallback? onOpenDevices;

  /// Hides window-only options (full screen, window size) on mobile.
  final bool isDesktop;
  final int initialSection;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const _sections = [
    ('Lyrics', Icons.lyrics_rounded),
    ('Fonts', Icons.text_fields_rounded),
    ('Background', Icons.gradient_rounded),
    ('Panels', Icons.view_sidebar_rounded),
    ('Window', Icons.desktop_windows_rounded),
    ('Account', Icons.person_rounded),
    ('Devices', Icons.speaker_group_outlined),
  ];
  late int _section = widget.initialSection;

  void _set(Settings Function(Settings s) change) =>
      widget.controller.update(change);

  @override
  Widget build(BuildContext context) {
    final s = AppSettings.of(context);
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 720;

    final body = switch (_section) {
      0 => _lyrics(s),
      1 => _fonts(s),
      2 => _background(s),
      3 => _panels(s),
      4 => _window(s),
      6 => _Group(children: [
          const _Header('Devices / Rooms'),
          const Text(
              'Connect your audio server, control speakers, and move Spotify playback.',
              style: TextStyle(color: Colors.white60, height: 1.5)),
          const SizedBox(height: 16),
          SoftTextButton(
              label: 'Open Devices / Rooms',
              icon: Icons.speaker_group_outlined,
              onTap: widget.onOpenDevices),
        ]),
      _ => _AccountSection(account: widget.account),
    };

    final nav = narrow
        ? SizedBox(
            height: 44,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < _sections.length; i++)
                    SoftHoverTile(
                      selected: i == _section,
                      onTap: () => setState(() => _section = i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        child: Text(_sections[i].$1, style: _navStyle(i)),
                      ),
                    ),
                ],
              ),
            ),
          )
        : SizedBox(
            width: 190,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(14, 4, 14, 18),
                  child: Text('Settings',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800)),
                ),
                Expanded(
                    child: ListView(children: [
                  for (var i = 0; i < _sections.length; i++) ...[
                    SoftHoverTile(
                      selected: i == _section,
                      onTap: () => setState(() => _section = i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 11),
                        child: Row(
                          children: [
                            Icon(_sections[i].$2,
                                size: 19,
                                color: i == _section
                                    ? Colors.white
                                    : Colors.white54),
                            const SizedBox(width: 12),
                            Flexible(
                              child: Text(_sections[i].$1,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: _navStyle(i)),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                ])),
                Padding(
                  padding: const EdgeInsets.only(left: 14, bottom: 4),
                  child: Text(
                    'Saved automatically.\n'
                    '$settingsShortcut or right-click opens this.',
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.3),
                        fontSize: 11,
                        height: 1.4),
                  ),
                ),
              ],
            ),
          );

    final content = ScrollConfiguration(
      behavior: const ScrollBehavior().copyWith(scrollbars: false),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: ListView(
          key: ValueKey(_section),
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
          children: [body],
        ),
      ),
    );

    final card = Container(
      constraints: const BoxConstraints(maxWidth: 900, maxHeight: 680),
      margin: EdgeInsets.all(narrow ? 12 : 40),
      padding: EdgeInsets.all(narrow ? 16 : 26),
      // A soft dark shape (blurred shadow) rather than a bordered sheet.
      decoration: BoxDecoration(
        color: const Color(0xF20B0B10),
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [
          BoxShadow(color: Color(0xCC000000), blurRadius: 60, spreadRadius: 8),
        ],
      ),
      child: Stack(
        children: [
          narrow
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 44),
                    nav,
                    const SizedBox(height: 10),
                    Expanded(child: content),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    nav,
                    const SizedBox(width: 18),
                    Expanded(child: content),
                  ],
                ),
          Positioned(
            top: 0,
            right: 0,
            child: SoftIconButton(
              tooltip: 'Close (Esc)',
              onTap: widget.onClose,
              icon: const Icon(Icons.close_rounded),
            ),
          ),
        ],
      ),
    );

    // Clicking the dimmed area outside the card closes it.
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onClose,
          child: const ColoredBox(color: Color(0x99000000)),
        ),
        Center(
          child: GestureDetector(onTap: () {}, child: card),
        ),
      ],
    );
  }

  TextStyle _navStyle(int i) => TextStyle(
        color: i == _section ? Colors.white : Colors.white60,
        fontSize: 14,
        fontWeight: FontWeight.w700,
      );

  // --- sections ---

  Widget _lyrics(Settings s) => _Group(children: [
        const _Header('Highlight'),
        _ChoiceRow(
          label: 'Style',
          hint: switch (s.highlight) {
            HighlightStyle.flow => 'A continuous sweep through each word.',
            HighlightStyle.words => 'Each word lights up whole when it starts.',
            HighlightStyle.line => 'The whole line lights up, no word timing.',
          },
          options: const ['Flow', 'Discrete words', 'Line only'],
          index: s.highlight.index,
          onChanged: (i) =>
              _set((s) => s.copyWith(highlight: HighlightStyle.values[i])),
        ),
        _ToggleRow(
          label: 'Glow',
          value: s.glow,
          onChanged: (v) => _set((s) => s.copyWith(glow: v)),
        ),
        _SliderRow(
          label: 'Glow strength',
          value: s.glowStrength,
          min: 0.2,
          max: 2,
          enabled: s.glow,
          format: (v) => '${(v * 100).round()}%',
          onChanged: (v) => _set((s) => s.copyWith(glowStrength: v)),
        ),
        _ToggleRow(
          label: 'Word lift',
          hint: 'Words rise slightly as they are sung.',
          value: s.wordLift,
          onChanged: (v) => _set((s) => s.copyWith(wordLift: v)),
        ),
        _ToggleRow(
          label: 'Instrumental dots',
          hint: 'Three breathing dots during breaks.',
          value: s.instrumentalDots,
          onChanged: (v) => _set((s) => s.copyWith(instrumentalDots: v)),
        ),
        const _Header('Layout'),
        _ChoiceRow(
          label: 'Alignment',
          options: const ['Centre', 'Left'],
          index: s.alignment.index,
          onChanged: (i) =>
              _set((s) => s.copyWith(alignment: LyricsAlignment.values[i])),
        ),
        _SliderRow(
          label: 'Text size',
          value: s.textScale,
          min: 0.6,
          max: 1.6,
          format: (v) => '${(v * 100).round()}%',
          onChanged: (v) => _set((s) => s.copyWith(textScale: v)),
        ),
        _SliderRow(
          label: 'Lines around the current one',
          hint: 'Compact mode hides lines further away (all show while '
              'scrolling).',
          value: s.contextLines == 0 ? 9 : s.contextLines.toDouble(),
          min: 1,
          max: 9,
          divisions: 8,
          format: (v) => v >= 9 ? 'All' : '${v.round()}',
          onChanged: (v) =>
              _set((s) => s.copyWith(contextLines: v >= 9 ? 0 : v.round())),
        ),
        _ToggleRow(
          label: 'Blur inactive lines',
          value: s.blurInactive,
          onChanged: (v) => _set((s) => s.copyWith(blurInactive: v)),
        ),
        _ToggleRow(
          label: 'Dim inactive lines',
          value: s.dimInactive,
          onChanged: (v) => _set((s) => s.copyWith(dimInactive: v)),
        ),
        _SliderRow(
          label: 'Dim level',
          hint: 'Brightness of unsung words and inactive lines.',
          value: s.dimLevel,
          min: 0.1,
          max: 0.8,
          format: (v) => '${(v * 100).round()}%',
          onChanged: (v) => _set((s) => s.copyWith(dimLevel: v)),
        ),
        const _Header('Timing'),
        _SliderRow(
          label: 'Timing offset',
          hint: 'Positive highlights earlier, negative later.',
          value: s.offsetMs.toDouble(),
          min: -2000,
          max: 2000,
          divisions: 80,
          format: (v) =>
              '${v >= 0 ? '+' : '−'}${(v.abs() / 1000).toStringAsFixed(2)} s',
          onChanged: (v) => _set((s) => s.copyWith(offsetMs: v.round())),
        ),
        _ToggleRow(
          label: 'Prefer native script',
          hint: 'Pick lyrics in the song\'s own script (Devanagari, Arabic, '
              'kana…) over romanized copies.',
          value: s.preferNativeScript,
          onChanged: (v) => _set((s) => s.copyWith(preferNativeScript: v)),
        ),
        const _Header('Word timing (advanced)'),
        const _Hint('Used when lyrics only have line timestamps: how long the '
            'singer pauses after punctuation and holds the last word, in '
            'syllable lengths.'),
        _SliderRow(
          label: 'Pause after , ; :',
          value: s.commaPause,
          min: 0,
          max: 4,
          format: (v) => v.toStringAsFixed(1),
          onChanged: (v) => _set((s) => s.copyWith(commaPause: v)),
        ),
        _SliderRow(
          label: 'Pause after . ! ?',
          value: s.stopPause,
          min: 0,
          max: 4,
          format: (v) => v.toStringAsFixed(1),
          onChanged: (v) => _set((s) => s.copyWith(stopPause: v)),
        ),
        _SliderRow(
          label: 'Last-word hold',
          value: s.lastWordHold,
          min: 0,
          max: 3,
          format: (v) => v.toStringAsFixed(1),
          onChanged: (v) => _set((s) => s.copyWith(lastWordHold: v)),
        ),
      ]);

  static const _fontScripts = [
    ('Latin', 'Sing along'),
    ('Devanagari', 'गीत गाओ'),
    ('Arabic', 'غنِّ معنا'),
    ('Chinese', '一起唱歌'),
    ('Japanese', '一緒に歌おう'),
    ('Hangul', '함께 노래해'),
    ('Cyrillic', 'Пой со мной'),
    ('Greek', 'Τραγούδα'),
    ('Hebrew', 'שיר איתי'),
    ('Thai', 'ร้องเพลง'),
    ('Bengali', 'গান গাও'),
    ('Gurmukhi', 'ਗੀਤ ਗਾਓ'),
    ('Gujarati', 'ગીત ગાઓ'),
    ('Tamil', 'பாடுங்கள்'),
    ('Telugu', 'పాడండి'),
    ('Kannada', 'ಹಾಡಿರಿ'),
    ('Malayalam', 'പാടൂ'),
  ];

  Widget _fonts(Settings s) => _Group(children: [
        const _Header('Weight'),
        _SliderRow(
          label: 'Font weight',
          value: s.fontWeight.toDouble(),
          min: 100,
          max: 900,
          divisions: 8,
          format: (v) => '${v.round()}',
          onChanged: (v) => _set((s) => s.copyWith(fontWeight: v.round())),
        ),
        const _Header('Font per script'),
        const _Hint(
            'Type the name of a font installed on this device (e.g. "Segoe '
            'UI", "Noto Sans Devanagari"). Empty uses the system default. '
            'Every font listed here is also a fallback for mixed lines.'),
        for (final (script, sample) in _fontScripts)
          _FontRow(
            script: script,
            sample: sample,
            family: s.fonts[script] ?? '',
            weight: s.fontWeight,
            onChanged: (family) => _set((s) {
              final fonts = {...s.fonts};
              if (family.trim().isEmpty) {
                fonts.remove(script);
              } else {
                fonts[script] = family;
              }
              return s.copyWith(fonts: fonts);
            }),
          ),
      ]);

  static const _swatches = [
    0xFF000000, 0xFF101018, 0xFF1B1530, 0xFF0F2027, 0xFF2C1A1A, //
    0xFF14261C, 0xFF2B2B2B, 0xFF3A1C40, 0xFF102A43, 0xFF402218,
  ];

  Widget _background(Settings s) => _Group(children: [
        const _Header('Background'),
        _ChoiceRow(
          label: 'Background',
          options: const ['Living art', 'Static cover', 'Colour', 'Black'],
          index: s.background.index,
          onChanged: (i) =>
              _set((s) => s.copyWith(background: BackgroundMode.values[i])),
        ),
        if (s.background == BackgroundMode.solid)
          _Row(
            label: 'Colour',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final c in _swatches)
                  _Swatch(
                    color: Color(c),
                    selected: s.backgroundColor == c,
                    onTap: () => _set((s) => s.copyWith(backgroundColor: c)),
                  ),
              ],
            ),
          ),
        if (s.background == BackgroundMode.living)
          _SliderRow(
            label: 'Motion speed',
            value: s.motionSpeed,
            min: 0,
            max: 3,
            format: (v) => v == 0 ? 'Still' : '${v.toStringAsFixed(1)}×',
            onChanged: (v) => _set((s) => s.copyWith(motionSpeed: v)),
          ),
        if (s.background == BackgroundMode.living ||
            s.background == BackgroundMode.staticBlur) ...[
          _SliderRow(
            label: 'Darkness',
            value: s.tint,
            min: 0,
            max: 0.8,
            format: (v) => '${(v * 100).round()}%',
            onChanged: (v) => _set((s) => s.copyWith(tint: v)),
          ),
          _SliderRow(
            label: 'Colour boost',
            value: s.colourBoost,
            min: 0.5,
            max: 2,
            format: (v) => '${(v * 100).round()}%',
            onChanged: (v) => _set((s) => s.copyWith(colourBoost: v)),
          ),
          _ToggleRow(
            label: 'Film grain',
            hint: 'Fine noise that hides colour banding.',
            value: s.grain,
            onChanged: (v) => _set((s) => s.copyWith(grain: v)),
          ),
        ],
        const _Header('Progress line'),
        _ToggleRow(
          label: 'Sparkle progress line',
          hint: 'The hairline along the bottom edge.',
          value: s.progressLine,
          onChanged: (v) => _set((s) => s.copyWith(progressLine: v)),
        ),
        _SliderRow(
          label: 'Brightness',
          value: s.progressBrightness,
          min: 0.2,
          max: 1,
          enabled: s.progressLine,
          format: (v) => '${(v * 100).round()}%',
          onChanged: (v) => _set((s) => s.copyWith(progressBrightness: v)),
        ),
        _ToggleRow(
          label: 'Twinkle',
          value: s.twinkle,
          onChanged: s.progressLine
              ? (v) => _set((s) => s.copyWith(twinkle: v))
              : null,
        ),
        const _Header('Buttons'),
        _ChoiceRow(
          label: 'Button style',
          hint: 'Soft glows, or solid filled shapes (play button, selected '
              'tab and tiles).',
          options: const ['Soft glow', 'Solid'],
          index: s.controlLook.index,
          onChanged: (i) =>
              _set((s) => s.copyWith(controlLook: ControlLook.values[i])),
        ),
      ]);

  Widget _panels(Settings s) => _Group(children: [
        const _Header('Side panels'),
        _ToggleRow(
          label: 'Left panel',
          hint: 'Now playing and controls. Without it, open settings with '
              '$settingsShortcut or a right-click.',
          value: s.leftPanel,
          onChanged: (v) => _set((s) => s.copyWith(leftPanel: v)),
        ),
        _ToggleRow(
          label: 'Right panel',
          hint: 'Lyrics versions, up next, recently played.',
          value: s.rightPanel,
          onChanged: (v) => _set((s) => s.copyWith(rightPanel: v)),
        ),
        _ChoiceRow(
          label: 'Open panels by',
          options: const ['Edge hover', 'Swipe', 'Both'],
          index: s.panelTrigger.index,
          onChanged: (i) =>
              _set((s) => s.copyWith(panelTrigger: PanelTrigger.values[i])),
        ),
        _SliderRow(
          label: 'Auto-hide delay',
          hint: 'How long a swipe-opened panel stays, and how long the '
              'lyrics wait after you scroll before following the song.',
          value: s.autoHideMs.toDouble(),
          min: 1000,
          max: 10000,
          divisions: 18,
          format: (v) => '${(v / 1000).toStringAsFixed(1)} s',
          onChanged: (v) => _set((s) => s.copyWith(autoHideMs: v.round())),
        ),
        const _Header('Right panel tabs'),
        for (final (tab, label) in const [
          (RightTab.lyrics, 'Lyrics versions'),
          (RightTab.upNext, 'Up next'),
          (RightTab.recent, 'Recently played'),
        ])
          _ToggleRow(
            label: label,
            value: s.rightTabs.contains(tab),
            // Keep at least one tab.
            onChanged: s.rightTabs.length == 1 && s.rightTabs.contains(tab)
                ? null
                : (v) => _set((s) => s.copyWith(
                    rightTabs: v
                        ? {...s.rightTabs, tab}
                        : ({...s.rightTabs}..remove(tab)))),
          ),
        const _Header('Left panel controls'),
        _ToggleRow(
          label: 'Volume',
          value: s.showVolume,
          onChanged: (v) => _set((s) => s.copyWith(showVolume: v)),
        ),
        _ToggleRow(
          label: 'Like button',
          value: s.showLike,
          onChanged: (v) => _set((s) => s.copyWith(showLike: v)),
        ),
        if (widget.isDesktop)
          _ToggleRow(
            label: 'Full-screen button',
            value: s.showFullScreenButton,
            onChanged: (v) => _set((s) => s.copyWith(showFullScreenButton: v)),
          ),
        _ToggleRow(
          label: 'Times under the progress bar',
          value: s.showTimes,
          onChanged: (v) => _set((s) => s.copyWith(showTimes: v)),
        ),
      ]);

  Widget _window(Settings s) => _Group(children: [
        if (widget.isDesktop) ...[
          const _Header('Window'),
          _ToggleRow(
            label: 'Start in full screen',
            hint: 'Applies from the next launch.',
            value: s.startFullScreen,
            onChanged: (v) => _set((s) => s.copyWith(startFullScreen: v)),
          ),
          _ToggleRow(
            label: 'Remember window size',
            value: s.rememberWindowSize,
            onChanged: (v) => _set((s) => s.copyWith(rememberWindowSize: v)),
          ),
          _ToggleRow(
            label: 'Double-click toggles full screen',
            value: s.doubleClickFullScreen,
            onChanged: (v) => _set((s) => s.copyWith(doubleClickFullScreen: v)),
          ),
        ],
        const _Header('Behaviour'),
        _ToggleRow(
          label: 'Keep screen awake',
          value: s.keepAwake,
          onChanged: (v) => _set((s) => s.copyWith(keepAwake: v)),
        ),
        _ToggleRow(
          label: 'Keyboard shortcuts',
          hint: 'Space play/pause · ← → previous/next · $fullScreenShortcut '
              'full screen. $settingsShortcut always opens settings.',
          value: s.keyboardShortcuts,
          onChanged: (v) => _set((s) => s.copyWith(keyboardShortcuts: v)),
        ),
        const _Header('Reset'),
        _ResetButton(onReset: widget.controller.reset),
      ]);
}

// --- account ---

class _AccountSection extends StatelessWidget {
  const _AccountSection({required this.account});
  final AccountInfo account;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProviderPicker(
              selected: account.source,
              onChanged: account.onSourceChanged,
              appleMusicAvailable: account.appleMusicAvailable,
              busy: account.changingSource),
          const SizedBox(height: 24),
          _content(context),
        ],
      );

  Widget _content(BuildContext context) {
    final p = account.profile;
    if (!account.loggedIn) {
      return _Group(children: [
        _Header('${account.source.serviceName} account'),
        const _Hint('Not connected.'),
        Align(
          alignment: Alignment.centerLeft,
          child: SoftTextButton(
            label: 'Connect ${account.source.serviceName}',
            icon: Icons.login_rounded,
            onTap: account.onLogin,
          ),
        ),
      ]);
    }

    final details = [
      if (p?.country != null) ('Country', p!.country!),
      if (p?.followers != null) ('Followers', '${p!.followers}'),
    ];

    return _Group(children: [
      _Header('${account.source.serviceName} account'),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            _Avatar(url: p?.imageUrl, name: p?.name ?? '?', size: 72),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          p?.name ?? 'Loading…',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w800),
                        ),
                      ),
                      if (p?.planLabel != null) ...[
                        const SizedBox(width: 10),
                        _PlanBadge(label: p!.planLabel!),
                      ],
                    ],
                  ),
                  if (p?.email != null) ...[
                    const SizedBox(height: 4),
                    Text(p!.email!,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white60, fontSize: 14)),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      for (final (k, v) in details)
        _Row(
          label: k,
          child: Text(v,
              style: const TextStyle(color: Colors.white70, fontSize: 14)),
        ),
      if (p != null &&
          !p.canControlPlayback &&
          account.source == MusicSource.spotify)
        const _Hint(
            'Spotify Free: play, pause, skip, seek and volume can only be '
            'controlled with Spotify Premium, so those buttons are greyed '
            'out. Lyrics, Liked Songs, Up next and Recent still work.'),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (p?.profileUrl != null)
            SoftTextButton(
              label: 'Open profile',
              icon: Icons.open_in_new_rounded,
              onTap: () => launchUrl(Uri.parse(p!.profileUrl!),
                  mode: LaunchMode.externalApplication),
            ),
          if (account.onSearch != null)
            SoftTextButton(
                label: 'Search Apple Music',
                icon: Icons.search,
                onTap: account.onSearch),
          if (account.onSwitchAccount != null)
            SoftTextButton(
              label: 'Switch account',
              icon: Icons.swap_horiz_rounded,
              onTap: account.onSwitchAccount,
            ),
          SoftTextButton(
            label: account.source == MusicSource.spotify
                ? 'Log out'
                : 'Disconnect',
            icon: Icons.logout_rounded,
            color: const Color(0xFFFFB4A9),
            onTap: account.onLogout,
          ),
        ],
      ),
    ]);
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.url, required this.name, this.size = 40});
  final String? url;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initial = Text(
      name.characters.firstOrNull?.toUpperCase() ?? '?',
      style: TextStyle(
          color: Colors.white70,
          fontSize: size * 0.42,
          fontWeight: FontWeight.w700),
    );
    return ClipOval(
      child: SizedBox.square(
        dimension: size,
        child: url == null
            ? ColoredBox(color: Colors.white12, child: Center(child: initial))
            : Image.network(url!,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => ColoredBox(
                    color: Colors.white12, child: Center(child: initial))),
      ),
    );
  }
}

class _PlanBadge extends StatelessWidget {
  const _PlanBadge({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final premium = label == 'Premium';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: premium ? Colors.white : Colors.white24,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(label,
          style: TextStyle(
              color: premium ? Colors.black : Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w800)),
    );
  }
}

// --- building blocks ---

class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 6),
        child: Text(text.toUpperCase(),
            style: const TextStyle(
                color: Colors.white38,
                fontSize: 11,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w700)),
      );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text,
            style: const TextStyle(
                color: Colors.white38, fontSize: 12, height: 1.4)),
      );
}

/// Label (+ optional hint) on the left, control on the right.
class _Row extends StatelessWidget {
  const _Row({required this.label, this.hint, required this.child});
  final String label;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                  if (hint != null) ...[
                    const SizedBox(height: 2),
                    Text(hint!,
                        style: const TextStyle(
                            color: Colors.white38, fontSize: 12, height: 1.3)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 16),
            Flexible(
              flex: 6,
              child: Align(alignment: Alignment.centerRight, child: child),
            ),
          ],
        ),
      );
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.label,
    this.hint,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String? hint;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => _Row(
        label: label,
        hint: hint,
        child: SoftSwitch(value: value, onChanged: onChanged),
      );
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.label,
    this.hint,
    required this.options,
    required this.index,
    required this.onChanged,
  });

  final String label;
  final String? hint;
  final List<String> options;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => _Row(
        label: label,
        hint: hint,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 110.0 * options.length),
          child: SoftTabs(
            height: 36,
            labels: options,
            index: index,
            onTap: onChanged,
          ),
        ),
      );
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    this.hint,
    required this.value,
    required this.min,
    required this.max,
    required this.format,
    required this.onChanged,
    this.divisions,
    this.enabled = true,
  });

  final String label;
  final String? hint;
  final double value, min, max;
  final int? divisions;
  final bool enabled;
  final String Function(double) format;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final v = value.clamp(min, max).toDouble();
    return _Row(
      label: label,
      hint: hint,
      child: Row(
        children: [
          Expanded(
            child: SliderTheme(
              data: softSliderTheme(context),
              child: Slider(
                value: v,
                min: min,
                max: max,
                divisions: divisions,
                onChanged: enabled ? onChanged : null,
              ),
            ),
          ),
          SizedBox(
            width: 64,
            child: Text(format(v),
                textAlign: TextAlign.right,
                style: TextStyle(
                    color: enabled ? Colors.white70 : Colors.white24,
                    fontSize: 13,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ),
        ],
      ),
    );
  }
}

/// Font name field with a live preview of the script in that font.
class _FontRow extends StatefulWidget {
  const _FontRow({
    required this.script,
    required this.sample,
    required this.family,
    required this.weight,
    required this.onChanged,
  });

  final String script, sample, family;
  final int weight;
  final ValueChanged<String> onChanged;

  @override
  State<_FontRow> createState() => _FontRowState();
}

class _FontRowState extends State<_FontRow> {
  late final _text = TextEditingController(text: widget.family);

  @override
  void didUpdateWidget(_FontRow old) {
    super.didUpdateWidget(old);
    // Reset all / external change: show the new value.
    if (widget.family != old.family && widget.family != _text.text) {
      _text.text = widget.family;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final family = _text.text.trim();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 100,
            child: Text(widget.script,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600)),
          ),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(12),
              ),
              child: TextField(
                controller: _text,
                onChanged: (v) {
                  setState(() {}); // refresh preview
                  widget.onChanged(v);
                },
                cursorColor: Colors.white,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                decoration: const InputDecoration.collapsed(
                  hintText: 'System default',
                  hintStyle: TextStyle(color: Colors.white30),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          SizedBox(
            width: 150,
            child: Text(
              widget.sample,
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: TextStyle(
                color: Colors.white70,
                fontSize: 18,
                fontFamily: family.isEmpty ? null : family,
                fontWeight:
                    FontWeight.values[(widget.weight ~/ 100 - 1).clamp(0, 8)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch(
      {required this.color, required this.selected, required this.onTap});
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.white.withValues(alpha: selected ? 0.55 : 0.12),
                  blurRadius: selected ? 10 : 4,
                  spreadRadius: selected ? 1 : 0,
                ),
              ],
            ),
          ),
        ),
      );
}

/// Two-step reset (no modal dialog): the first tap arms it for a few seconds.
class _ResetButton extends StatefulWidget {
  const _ResetButton({required this.onReset});
  final Future<void> Function() onReset;

  @override
  State<_ResetButton> createState() => _ResetButtonState();
}

class _ResetButtonState extends State<_ResetButton> {
  Timer? _armed;

  @override
  void dispose() {
    _armed?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: SoftTextButton(
          label: _armed == null
              ? 'Reset all settings to defaults'
              : 'Click again to reset everything',
          icon: Icons.restart_alt_rounded,
          color: _armed == null ? Colors.white : const Color(0xFFFFB4A9),
          onTap: () {
            if (_armed == null) {
              setState(() => _armed = Timer(const Duration(seconds: 4), () {
                    if (mounted) setState(() => _armed = null);
                  }));
            } else {
              _armed!.cancel();
              setState(() => _armed = null);
              widget.onReset();
            }
          },
        ),
      );
}
