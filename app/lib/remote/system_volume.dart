/// This Mac's own volume, for players without a volume control of their own.
library;

import '../audio_sync/host/process_runner.dart';

class SystemVolume {
  SystemVolume({ProcessRunner runner = const SystemProcessRunner()})
      : _run = runner;
  final ProcessRunner _run;
  static const _maxAge = Duration(seconds: 5);
  int? _value;
  DateTime _readAt = DateTime(0);

  Future<CommandResult> _script(String source) =>
      _run.run('/usr/bin/osascript', ['-e', source]);

  /// Null when the output has no adjustable volume (some displays, HDMI).
  Future<int?> read() async {
    if (DateTime.now().difference(_readAt) < _maxAge) return _value;
    _readAt = DateTime.now();
    final result = await _script('output volume of (get volume settings)');
    return _value = result.ok ? int.tryParse(result.stdout.trim()) : null;
  }

  Future<void> write(int percent) async {
    await _script('set volume output volume ${percent.clamp(0, 100)}');
    _value = percent.clamp(0, 100);
    _readAt = DateTime.now();
  }
}
