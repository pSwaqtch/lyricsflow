/// Edits and validates a saved audio server without moving bindings across hosts.
library;

import 'package:flutter/material.dart';
import '../audio_sync.dart';
import 'devices_controller.dart';
import 'section_widgets.dart';

class ServerForm extends StatefulWidget {
  const ServerForm({super.key, required this.controller});
  final DevicesController controller;

  @override
  State<ServerForm> createState() => _ServerFormState();
}

class _ServerFormState extends State<ServerForm> {
  late final _saved = widget.controller.backend.configuration;
  late final _address =
      TextEditingController(text: _saved?.endpoint.controlUri.authority ?? '');
  late final _web =
      TextEditingController(text: _saved?.endpoint.webUri.toString() ?? '');
  late bool _autoConnect = _saved?.autoConnect ?? true;
  String? _error;

  Future<void> _save() async {
    setState(() => _error = null);
    try {
      final endpoint = SnapcastEndpoint.parse(_address.text,
          webUri:
              _web.text.trim().isEmpty ? null : Uri.parse(_web.text.trim()));
      final configuration = AudioSyncConfiguration(
          endpoint: endpoint,
          autoConnect: _autoConnect,
          spotifyRoutes: _saved?.endpoint.controlUri == endpoint.controlUri
              ? _saved!.spotifyRoutes
              : const {});
      final saved = await widget.controller.run(() async {
        await widget.controller.backend.configure(configuration);
        if (!_autoConnect) await widget.controller.backend.connect();
      });
      if (!mounted) return;
      if (saved) {
        Navigator.of(context).pop();
      } else {
        setState(() => _error = widget.controller.message);
      }
    } on Exception catch (error) {
      setState(() => _error = '$error');
    }
  }

  @override
  void dispose() {
    _address.dispose();
    _web.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => AlertDialog(
          title: const Text('Audio server'),
          content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                          'Connect to the Mac or computer running Snapcast.',
                          style: devicesMutedText),
                      const SizedBox(height: 20),
                      TextField(
                          controller: _address,
                          autofocus: true,
                          enabled: !widget.controller.busy,
                          autocorrect: false,
                          decoration: const InputDecoration(
                              labelText: 'Server address',
                              hintText: 'z-mac.local:1705',
                              border: OutlineInputBorder()),
                          onSubmitted: (_) {
                            if (!widget.controller.busy) _save();
                          }),
                      const SizedBox(height: 16),
                      TextField(
                          controller: _web,
                          enabled: !widget.controller.busy,
                          autocorrect: false,
                          decoration: const InputDecoration(
                              labelText: 'Snapweb address (optional)',
                              hintText: 'http://z-mac.local:1780',
                              helperText:
                                  'Leave empty to use the server’s default web address.',
                              helperMaxLines: 2,
                              border: OutlineInputBorder())),
                      const SizedBox(height: 12),
                      SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Connect when Lyricsflow opens'),
                          value: _autoConnect,
                          onChanged: widget.controller.busy
                              ? null
                              : (value) =>
                                  setState(() => _autoConnect = value)),
                      if (_error != null) DevicesNotice(_error!, error: true),
                    ]),
              )),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: widget.controller.busy ? null : _save,
                child: Text(
                    widget.controller.busy ? 'Connecting…' : 'Save & connect')),
          ],
        ),
      );
}
