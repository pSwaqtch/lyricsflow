/// Pairs this device with one that plays music: pick it, then type its code.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../playback/music_client.dart';
import '../../soft_widgets.dart';
import '../discovery.dart';
import '../protocol.dart';
import '../remote_client.dart';

/// "192.168.1.20", "mac.local" or "192.168.1.20:7490", with or without http://.
({String host, int port})? parseHostAddress(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  final uri =
      Uri.tryParse(trimmed.contains('://') ? trimmed : 'http://$trimmed');
  if (uri == null || uri.host.isEmpty || uri.host.contains(' ')) return null;
  return (host: uri.host, port: uri.hasPort ? uri.port : remotePort);
}

String thisDeviceName() => switch (Platform.operatingSystem) {
      'ios' => 'iPhone',
      'android' => 'Android phone',
      _ => Platform.localHostname.replaceAll('.local', ''),
    };

class JoinHost extends StatefulWidget {
  const JoinHost({super.key, required this.client, required this.onJoined});
  final RemoteClient client;
  final VoidCallback onJoined;

  @override
  State<JoinHost> createState() => _JoinHostState();
}

class _JoinHostState extends State<JoinHost> {
  final _address = TextEditingController(), _code = TextEditingController();
  StreamSubscription<List<FoundHost>>? _search;
  List<FoundHost> _found = const [];
  FoundHost? _picked;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _search = widget.client.discovery.hosts().listen((hosts) {
      if (mounted) setState(() => _found = hosts);
    }, onError: (Object _) {
      // Typing the address still works.
    });
  }

  @override
  void dispose() {
    _search?.cancel();
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final picked = _picked;
    final target = picked != null
        ? (host: picked.address, port: picked.port)
        : parseHostAddress(_address.text);
    if (target == null) {
      setState(() => _error = 'Choose a device or type its address.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.client.pair(
          address: target.host,
          port: target.port,
          code: _code.text,
          deviceName: thisDeviceName());
      if (mounted) widget.onJoined();
    } on MusicControlException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              _found.isEmpty
                  ? 'Looking for devices on this network…'
                  : 'Devices on this network',
              style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 8),
          if (_found.isNotEmpty)
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final host in _found)
                ChoiceChip(
                    label: Text(host.name),
                    selected: _picked?.id == host.id,
                    onSelected: _busy
                        ? null
                        : (on) => setState(() => _picked = on ? host : null)),
            ]),
          if (_picked == null)
            TextField(
                controller: _address,
                enabled: !_busy,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                    labelText: 'Or type its address',
                    hintText: '192.168.1.20')),
          const SizedBox(height: 8),
          TextField(
              controller: _code,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6)
              ],
              onSubmitted: (_) => _join(),
              decoration: const InputDecoration(
                  labelText: 'Pairing code',
                  helperText: 'On the other device: Devices → This player → '
                      'Pair a device',
                  helperMaxLines: 2)),
          if (_error != null)
            Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!,
                    style: const TextStyle(color: Color(0xFFFFB4A9)))),
          const SizedBox(height: 14),
          Center(
              child: SoftTextButton(
                  label: _busy ? 'Joining…' : 'Join',
                  icon: Icons.link_rounded,
                  onTap: _busy ? null : _join)),
        ],
      );
}
