/// Local audio-service management: one adapter per desktop platform.
library;

import 'dart:async';
import 'dart:io';

import 'host_models.dart';
import 'mac_host.dart';
import 'process_runner.dart';
import 'windows_host.dart';

/// Manages services on this computer only. Remote hosts are controlled
/// through Snapcast room commands, which cannot start a stopped client.
abstract class HostManager {
  HostCapabilities get capabilities;
  Future<HostStatus> status();
  Future<void> start();
  Future<void> stop();
  Future<void> restart();
  Future<void> setAutostart(bool enabled);
  Future<void> setOutputMode(OutputMode mode, {String? speakers});
  Future<void> openLog(HostComponent component);

  /// Moves installed services to generated configuration, keeping a backup.
  Future<void> migrate();

  /// Restores the services and configuration saved by the last [migrate].
  Future<void> rollback();
}

HostManager createHostManager(
    {ProcessRunner runner = const SystemProcessRunner()}) {
  if (Platform.isMacOS) return MacHostManager(runner: runner);
  if (Platform.isWindows) return WindowsHostManager(runner: runner);
  return UnsupportedHostManager();
}

/// Host mutations run one at a time, so repeated clicks cannot interleave
/// start, stop, and migration steps.
mixin SerializedHost {
  Future<void> _tail = Future.value();

  Future<T> serialized<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }
}

class UnsupportedHostManager implements HostManager {
  @override
  HostCapabilities get capabilities => HostCapabilities.none;
  @override
  Future<HostStatus> status() async => const HostStatus(components: []);
  @override
  Future<void> start() => Future.error(unsupportedHostFailure);
  @override
  Future<void> stop() => Future.error(unsupportedHostFailure);
  @override
  Future<void> restart() => Future.error(unsupportedHostFailure);
  @override
  Future<void> setAutostart(bool enabled) =>
      Future.error(unsupportedHostFailure);
  @override
  Future<void> setOutputMode(OutputMode mode, {String? speakers}) =>
      Future.error(unsupportedHostFailure);
  @override
  Future<void> openLog(HostComponent component) =>
      Future.error(unsupportedHostFailure);
  @override
  Future<void> migrate() => Future.error(unsupportedHostFailure);
  @override
  Future<void> rollback() => Future.error(unsupportedHostFailure);
}
