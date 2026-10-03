import 'package:flutter/material.dart';

import 'settings.dart';

// Shared "no hard edges" controls used by the panels and the settings screen.
// Each follows Settings.controlLook: soft blurred glows (default) or solid
// filled shapes.

SliderThemeData softSliderTheme(BuildContext context) =>
    SliderTheme.of(context).copyWith(
      trackHeight: 4,
      activeTrackColor: Colors.white,
      inactiveTrackColor: Colors.white24,
      thumbColor: Colors.white,
      overlayColor: Colors.white12,
      disabledActiveTrackColor: Colors.white24,
      disabledInactiveTrackColor: Colors.white10,
      disabledThumbColor: Colors.white24,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      showValueIndicator: ShowValueIndicator.never,
    );

/// Icon control with a soft hover: a blurred white glow fades in behind the
/// icon (no hard-edged Material hover circle) and the icon brightens.
/// [restGlow] > 0 keeps a glow even without hover (the play/pause button);
/// with the solid look that button is a filled white circle instead.
class SoftIconButton extends StatefulWidget {
  const SoftIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.dimension = 44,
    this.iconSize = 24,
    this.restGlow = 0,
    this.hoverGlow = 0.16,
    this.color = Colors.white70,
    this.tooltip,
  });

  final Widget icon;
  final VoidCallback? onTap; // null = disabled
  final double dimension, iconSize, restGlow, hoverGlow;
  final Color color;
  final String? tooltip;

  @override
  State<SoftIconButton> createState() => _SoftIconButtonState();
}

class _SoftIconButtonState extends State<SoftIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final solid = AppSettings.of(context).controlLook == ControlLook.solid;
    final enabled = widget.onTap != null;
    final hot = _hover && enabled;
    final d = widget.dimension;
    final primary = widget.restGlow > 0;

    final Decoration decoration;
    Color iconColor = !enabled
        ? Colors.white24
        : hot
            ? Colors.white
            : widget.color;
    if (solid) {
      final fill = primary
          ? (enabled ? Colors.white : Colors.white24)
          : Colors.white.withValues(alpha: hot ? 0.14 : 0);
      decoration = BoxDecoration(shape: BoxShape.circle, color: fill);
      if (primary && enabled) iconColor = Colors.black;
    } else {
      decoration = BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.white
                .withValues(alpha: hot ? widget.hoverGlow : widget.restGlow),
            blurRadius: d * 0.42,
            spreadRadius: -d * 0.1,
          ),
        ],
      );
    }

    Widget button = MouseRegion(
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
                width: solid ? d * (primary ? 0.86 : 0.82) : d,
                height: solid ? d * (primary ? 0.86 : 0.82) : d,
                decoration: decoration,
              ),
              IconTheme(
                data: IconThemeData(size: widget.iconSize, color: iconColor),
                child: widget.icon,
              ),
            ],
          ),
        ),
      ),
    );
    if (widget.tooltip != null) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }
    return button;
  }
}

/// Clickable row with a soft hover: a faint blurred glow fades in behind it
/// (no ripple or hard-edged hover box). [selected] keeps a stronger glow.
class SoftHoverTile extends StatefulWidget {
  const SoftHoverTile({
    super.key,
    required this.child,
    required this.onTap,
    this.selected = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool selected;

  @override
  State<SoftHoverTile> createState() => _SoftHoverTileState();
}

class _SoftHoverTileState extends State<SoftHoverTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final solid = AppSettings.of(context).controlLook == ControlLook.solid;
    final enabled = widget.onTap != null;
    final level = widget.selected
        ? 1.0
        : _hover && enabled
            ? 0.55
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
          decoration: solid
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: Colors.white.withValues(alpha: 0.13 * level),
                )
              : BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.white.withValues(alpha: 0.12 * level),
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

/// Pill-style tab bar / segmented control; the selected pill slides between
/// the labels.
class SoftTabs extends StatelessWidget {
  const SoftTabs({
    super.key,
    required this.labels,
    required this.index,
    required this.onTap,
    this.height = 40,
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    final solid = AppSettings.of(context).controlLook == ControlLook.solid;
    final r = height / 2;
    return SizedBox(
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Soft tinted backdrop drawn as a blurred shape (like a shadow), so
          // it fades out on every side with no edge at all. Masks and
          // BackdropFilter both left a faint hard boundary on Windows.
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: solid
                    ? BoxDecoration(
                        borderRadius: BorderRadius.circular(r),
                        color: Colors.white.withValues(alpha: 0.07),
                      )
                    : BoxDecoration(
                        borderRadius: BorderRadius.circular(r),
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
                        decoration: solid
                            ? BoxDecoration(
                                borderRadius: BorderRadius.circular(r - 4),
                                color: Colors.white.withValues(alpha: 0.22),
                              )
                            : BoxDecoration(
                                borderRadius: BorderRadius.circular(r - 4),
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
                                    child: Text(labels[i],
                                        maxLines: 1,
                                        overflow: TextOverflow.fade,
                                        softWrap: false),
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

/// On/off toggle drawn as a soft pill whose knob glides across; no Material
/// outline or ripple.
class SoftSwitch extends StatelessWidget {
  const SoftSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          width: 42,
          height: 24,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: Colors.white
                .withValues(alpha: !enabled ? 0.06 : (value ? 0.42 : 0.12)),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: enabled
                    ? (value ? Colors.white : Colors.white60)
                    : Colors.white24,
                boxShadow: [
                  if (value && enabled)
                    BoxShadow(
                      color: Colors.white.withValues(alpha: 0.4),
                      blurRadius: 8,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Text button in the app's soft style (glowing on hover).
class SoftTextButton extends StatelessWidget {
  const SoftTextButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.color = Colors.white,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final Color color;

  @override
  Widget build(BuildContext context) => SoftHoverTile(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon,
                    size: 18, color: onTap == null ? Colors.white24 : color),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: onTap == null ? Colors.white24 : color,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      );
}
