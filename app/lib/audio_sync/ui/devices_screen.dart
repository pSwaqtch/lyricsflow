/// Provides a responsive Devices / Rooms dialog backed by the app-owned connection.
library;

import 'dart:async';
import 'package:flutter/material.dart';
import '../../playback/source_controller.dart';
import '../agent/agent_store.dart';
import '../agent/agents_controller.dart';
import '../audio_sync.dart';
import '../host/host_controller.dart';
import 'agents_section.dart';
import 'devices_controller.dart';
import 'host_section.dart';
import 'receiver_controls.dart';
import 'room_controls.dart';
import 'section_widgets.dart';
import 'server_section.dart';
import 'spotify_devices.dart';

class DevicesScreen extends StatefulWidget {
  const DevicesScreen(
      {super.key,
      required this.backend,
      required this.sources,
      this.playerSection});

  /// Shown as the first tab when this device has a player of its own.
  final Widget? playerSection;
  final AudioSyncBackend backend;
  final SourceController sources;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen>
    with SingleTickerProviderStateMixin {
  static const _maximumWidth = 880.0,
      _maximumHeight = 760.0,
      _compactWidth = 600.0;
  late final _controller =
      DevicesController(backend: widget.backend, sources: widget.sources);
  late final _host = HostController();
  late final _agents = AgentsController(store: SecureAgentStore());
  late final _hasPlayer = widget.playerSection != null;
  late final _tabs = TabController(
      length: 3 + (_hasPlayer ? 1 : 0) + (_host.supported ? 1 : 0),
      vsync: this);
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: () {
      _controller.setVisible(false);
      _agents.stopPolling();
    }, onShow: () {
      _controller.setVisible(true);
      _agents
        ..startPolling()
        ..refresh();
      unawaited(_controller.refresh());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_controller.refresh());
        unawaited(_host.refresh());
        unawaited(_agents.load());
        _agents.startPolling();
      }
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _controller.dispose();
    _host.dispose();
    _agents.dispose();
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
        data: theme.copyWith(
          colorScheme: const ColorScheme.dark(
              primary: Colors.white,
              onPrimary: Colors.black,
              secondary: devicesActiveColor,
              surface: Color(0xFF141419),
              onSurface: Colors.white,
              error: devicesErrorColor,
              secondaryContainer: Color(0xFF293830),
              onSecondaryContainer: Color(0xFFD1E9DB)),
        ),
        child: Dialog(
          backgroundColor: const Color(0xFF101014),
          insetPadding: const EdgeInsets.all(16),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
                maxWidth: _maximumWidth, maxHeight: _maximumHeight),
            child: LayoutBuilder(builder: (context, constraints) {
              final padding =
                  constraints.maxWidth < _compactWidth ? 16.0 : 28.0;
              return ListenableBuilder(
                  listenable: _controller,
                  builder: (context, _) {
                    final message = _controller.message ??
                        widget.backend.failure?.toString();
                    return Column(children: [
                      Padding(
                          padding: EdgeInsets.fromLTRB(padding, 16, padding, 8),
                          child: Row(children: [
                            const Expanded(
                                child: Text('Devices / Rooms',
                                    style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w700))),
                            IconButton(
                                tooltip: 'Refresh devices and rooms',
                                onPressed: _controller.busy
                                    ? null
                                    : _controller.refresh,
                                icon: const Icon(Icons.refresh)),
                            IconButton(
                                tooltip: 'Close (Esc)',
                                onPressed: () => Navigator.of(context).pop(),
                                icon: const Icon(Icons.close)),
                          ])),
                      TabBar(
                          controller: _tabs,
                          dividerColor: Colors.white12,
                          isScrollable: constraints.maxWidth < _compactWidth,
                          tabs: [
                            if (_hasPlayer) const Tab(text: 'This player'),
                            const Tab(text: 'Rooms'),
                            const Tab(text: 'My devices'),
                            const Tab(text: 'Spotify devices'),
                            if (_host.supported)
                              const Tab(text: 'This computer'),
                          ]),
                      SizedBox(
                          height: 2,
                          child: _controller.busy
                              ? const LinearProgressIndicator()
                              : const SizedBox.shrink()),
                      if (message != null)
                        ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 96),
                            child: SingleChildScrollView(
                                padding:
                                    EdgeInsets.symmetric(horizontal: padding),
                                child: DevicesNotice(message,
                                    error: _controller.message != null
                                        ? _controller.messageIsError
                                        : true))),
                      Expanded(
                          child: Padding(
                              padding:
                                  EdgeInsets.symmetric(horizontal: padding),
                              child: TabBarView(controller: _tabs, children: [
                                if (_hasPlayer) widget.playerSection!,
                                _rooms(),
                                AgentsSection(controller: _agents),
                                SpotifyDevices(controller: _controller),
                                if (_host.supported)
                                  HostSection(
                                      host: _host,
                                      snapshot: widget
                                          .backend.session.state.snapshot),
                              ]))),
                    ]);
                  });
            }),
          ),
        ));
  }

  Widget _rooms() {
    final state = widget.backend.session.state;
    final groups = state.snapshot?.groups ?? const <SnapcastGroup>[];
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(child: ServerSection(controller: _controller)),
      if (state.isFresh && groups.isEmpty)
        const SliverToBoxAdapter(
            child: DevicesHeading('No rooms yet',
                detail:
                    'Start a Snapcast speaker on your Mac, PC, or phone. It will appear here when it connects.')),
      if (groups.isNotEmpty)
        const SliverToBoxAdapter(
            child: Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                    'Speaker volume controls each receiver independently of Spotify’s source volume.',
                    style: devicesMutedText))),
      for (final group in groups) ...[
        SliverToBoxAdapter(
            child: RoomControls(
                key: ValueKey(group.id),
                group: group,
                controller: _controller,
                onPairReceiver: () => _tabs.animateTo(_hasPlayer ? 3 : 2))),
        SliverList.builder(
            itemCount: group.receivers.length,
            itemBuilder: (_, index) => ReceiverControls(
                key: ValueKey(group.receivers[index].id),
                receiver: group.receivers[index],
                controller: _controller)),
        const SliverToBoxAdapter(child: Divider(color: Colors.white12)),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ]);
  }
}
