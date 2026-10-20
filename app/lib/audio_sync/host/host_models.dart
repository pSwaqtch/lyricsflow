/// Typed health, capabilities, and failures for audio services on this computer.
library;

enum HostComponent { server, client }

/// The virtual device macOS output is routed to for whole-system capture.
const blackHoleOutput = 'BlackHole 2ch';

/// A loaded job, a running process, and a connected client are different
/// facts; connection comes from the audio server, not from the host.
enum ServiceHealth {
  notInstalled,
  disabled,
  stopped,
  running,
  unknown,
}

class ComponentStatus {
  const ComponentStatus(this.component, this.health, {this.pid, this.detail});
  final HostComponent component;
  final ServiceHealth health;
  final int? pid;
  final String? detail;
}

/// What this computer's audio stream is fed from.
enum OutputMode {
  /// Spotify / AirPlay streams; this computer's receiver plays through
  /// its speakers.
  speakers,

  /// Whole-system capture through BlackHole; this computer's receiver is
  /// stopped so it cannot play back into the capture.
  systemCapture,
}

class HostCapabilities {
  const HostCapabilities(
      {this.lifecycle = false,
      this.autostart = false,
      this.outputDevice = false,
      this.outputMode = false,
      this.logs = false,
      this.migrate = false});
  final bool lifecycle, autostart, outputDevice, outputMode, logs, migrate;
  static const none = HostCapabilities();
}

class HostStatus {
  const HostStatus(
      {required this.components,
      this.autostart,
      this.outputDevice,
      this.outputDevices = const [],
      this.mode,
      this.missingDependencies = const [],
      this.needsMigration = false,
      this.backupAvailable = false,
      this.clientHostId});
  final List<ComponentStatus> components;
  final bool? autostart;
  final String? outputDevice;
  final List<String> outputDevices;
  final OutputMode? mode;

  /// Install hints such as `brew install snapcast`, empty when complete.
  final List<String> missingDependencies;

  /// Installed services still point at the standalone checkout.
  final bool needsMigration, backupAvailable;

  /// Snapcast ID of this computer's receiver, to match its connection.
  final String? clientHostId;

  ComponentStatus? of(HostComponent component) =>
      components.where((c) => c.component == component).firstOrNull;
}

enum HostFailureKind {
  unsupported,
  missingDependency,
  command,
  migration,
  rollback,
  busy,
}

class HostFailure implements Exception {
  const HostFailure(this.kind, this.message);
  final HostFailureKind kind;
  final String message;
  @override
  String toString() => message;
}

const unsupportedHostFailure = HostFailure(HostFailureKind.unsupported,
    'Managing audio services is not supported on this device.');
