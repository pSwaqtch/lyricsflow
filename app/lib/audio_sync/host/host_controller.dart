/// Presents this computer's audio services: status, actions, and their outcome.
library;

import 'package:flutter/foundation.dart';

import 'host_manager.dart';
import 'host_models.dart';

/// One manager per app, so host mutations stay serialized across dialogs.
final HostManager localHost = createHostManager();

class HostController extends ChangeNotifier {
  HostController({HostManager? manager}) : manager = manager ?? localHost;

  final HostManager manager;
  HostStatus? _status;
  bool _busy = false, _disposed = false;
  String? message;
  bool messageIsError = false;

  HostStatus? get status => _status;
  bool get busy => _busy;
  HostCapabilities get capabilities => manager.capabilities;
  bool get supported => capabilities.lifecycle;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> refresh() async {
    if (!supported) return;
    try {
      _status = await manager.status();
    } on Exception catch (error) {
      message = '$error';
      messageIsError = true;
    }
    _changed();
  }

  Future<void> run(Future<void> Function() action, {String? success}) async {
    if (_busy || _disposed) return;
    _busy = true;
    message = null;
    _changed();
    try {
      await action();
      message = success;
      messageIsError = false;
    } on Exception catch (error) {
      message = '$error';
      messageIsError = true;
    } finally {
      _busy = false;
      await refresh();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
