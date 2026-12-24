/// Announces a host on the local network and finds others (Bonjour / mDNS).
library;

import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';

import 'protocol.dart';

class FoundHost {
  const FoundHost(
      {required this.id,
      required this.name,
      required this.address,
      required this.port});
  final String id, name, address;
  final int port;
}

abstract interface class HostDiscovery {
  Future<void> announce(
      {required String id, required String name, required int port});
  Future<void> stopAnnouncing();

  /// Every host known so far, each time the list changes. Searching stops when
  /// the subscription is cancelled.
  Stream<List<FoundHost>> hosts();
}

/// The address a remembered host has now, if it answers within [timeout].
Future<FoundHost?> findHost(HostDiscovery discovery, String id,
    {Duration timeout = const Duration(seconds: 6)}) async {
  try {
    final list = await discovery
        .hosts()
        .firstWhere((list) => list.any((h) => h.id == id))
        .timeout(timeout);
    return list.firstWhere((h) => h.id == id);
  } on Exception {
    return null;
  } on StateError {
    return null; // the search ended without a match
  }
}

class BonjourDiscovery implements HostDiscovery {
  BonsoirBroadcast? _broadcast;

  @override
  Future<void> announce(
      {required String id, required String name, required int port}) async {
    await stopAnnouncing();
    final broadcast = _broadcast = BonsoirBroadcast(
        service: BonsoirService(
            name: name,
            type: remoteServiceType,
            port: port,
            attributes: {'id': id}));
    await broadcast.initialize();
    await broadcast.start();
  }

  @override
  Future<void> stopAnnouncing() async {
    final broadcast = _broadcast;
    _broadcast = null;
    await broadcast?.stop();
  }

  @override
  Stream<List<FoundHost>> hosts() {
    final found = <String, FoundHost>{};
    BonsoirDiscovery? discovery;
    StreamSubscription<BonsoirDiscoveryEvent>? events;
    var cancelled = false;
    late final StreamController<List<FoundHost>> out;
    Future<void> start() async {
      final search = discovery = BonsoirDiscovery(type: remoteServiceType);
      try {
        await search.initialize();
        if (cancelled) return;
        events = search.eventStream!.listen((event) {
          final service = event.service;
          if (event is BonsoirDiscoveryServiceFoundEvent) {
            unawaited(service!.resolve(search.serviceResolver));
          } else if (event is BonsoirDiscoveryServiceResolvedEvent ||
              event is BonsoirDiscoveryServiceUpdatedEvent) {
            final id = service!.attributes['id'];
            // The host listens on IPv4 only.
            final address = service.hostAddresses
                .where((a) =>
                    InternetAddress.tryParse(a)?.type ==
                    InternetAddressType.IPv4)
                .firstOrNull;
            if (id == null || address == null) return;
            found[service.name] = FoundHost(
                id: id,
                name: service.name,
                address: address,
                port: service.port);
            out.add(found.values.toList());
          } else if (event is BonsoirDiscoveryServiceLostEvent) {
            if (found.remove(service!.name) != null) {
              out.add(found.values.toList());
            }
          }
        });
        await search.start();
      } on Exception catch (e) {
        debugPrint('host discovery unavailable: $e');
        if (!cancelled) out.addError(e);
      }
    }

    out = StreamController(
        onListen: start,
        onCancel: () async {
          cancelled = true;
          await events?.cancel();
          await discovery?.stop();
        });
    return out.stream;
  }
}
