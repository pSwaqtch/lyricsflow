/// Shared typography and status treatments for the Devices / Rooms surface.
library;

import 'package:flutter/material.dart';

const devicesMutedText =
    TextStyle(color: Colors.white60, fontSize: 13, height: 1.5);
const devicesErrorColor = Color(0xFFFFB4A9);
const devicesActiveColor = Color(0xFFABD7C0);

class DevicesNotice extends StatelessWidget {
  const DevicesNotice(this.message, {super.key, this.error = false});
  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(message,
              style: devicesMutedText.copyWith(
                  color: error ? devicesErrorColor : devicesActiveColor)),
        ),
      );
}

class DevicesHeading extends StatelessWidget {
  const DevicesHeading(this.title, {super.key, this.detail, this.action});
  final String title;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w600)),
                if (detail != null) ...[
                  const SizedBox(height: 4),
                  Text(detail!, style: devicesMutedText),
                ],
              ])),
          if (action != null) action!,
        ]),
      );
}
