/// macOS: launchd agents for snapserver/snapclient and the system output device.
library;

import 'dart:async';
import 'dart:io';

import 'host_manager.dart';
import 'host_models.dart';
import 'process_runner.dart';
import 'runtime_files.dart';

/// Labels of the agents audio-sync installed; kept so migration replaces
/// them in place instead of adding duplicate jobs.
const macServerLabel = 'com.audiosync.server';
const macClientLabel = 'com.audiosync.client';
const blackHoleDevice = blackHoleOutput;

const _binDirs = ['/opt/homebrew/bin', '/usr/local/bin'];
const _dependencies = {
  'snapserver': 'brew install snapcast',
  'snapclient': 'brew install snapcast',
  'sox': 'brew install sox',
  'librespot': 'brew install librespot',
  'shairport-sync': 'brew install shairport-sync',
  'SwitchAudioSource': 'brew install switchaudio-osx',
};

class MacHostManager with SerializedHost implements HostManager {
  MacHostManager(
      {required ProcessRunner runner,
      RuntimeLayout? layout,
      String? home,
      this.readyTimeout = const Duration(seconds: 15)})
      : _run = runner,
        layout = layout ?? RuntimeLayout.current(),
        _home = home ?? Platform.environment['HOME'] ?? '';

  final ProcessRunner _run;
  final RuntimeLayout layout;
  final String _home;
  final Duration readyTimeout;
  String? _uid;

  @override
  HostCapabilities get capabilities => const HostCapabilities(
      lifecycle: true,
      autostart: true,
      outputDevice: true,
      outputMode: true,
      logs: true,
      migrate: true);

  String get _agentsDir => '$_home/Library/LaunchAgents';
  String _plist(String label) => '$_agentsDir/$label.plist';
  String get _conf => layout.path('snapserver.conf');

  Future<String> _domain() async {
    _uid ??= (await _run.run('/usr/bin/id', ['-u'])).stdout.trim();
    return 'gui/$_uid';
  }

  String? _binary(String name) {
    for (final dir in _binDirs) {
      if (File('$dir/$name').existsSync()) return '$dir/$name';
    }
    return null;
  }

  List<String> _missing() => {
        for (final e in _dependencies.entries)
          if (_binary(e.key) == null) e.value
      }.toList();

  Future<CommandResult> _launchctl(List<String> args) =>
      _run.run('/bin/launchctl', args);

  Future<CommandResult> _checked(String exe, List<String> args) async {
    final result = await _run.run(exe, args);
    if (!result.ok) {
      throw HostFailure(HostFailureKind.command,
          '${exe.split('/').last} ${args.first} failed: ${_firstLine(result)}');
    }
    return result;
  }

  // --- status ---

  Future<bool> _loaded(String label) async =>
      (await _launchctl(['print', '${await _domain()}/$label'])).ok;

  Future<Set<String>> _disabled() async {
    final out = (await _launchctl(['print-disabled', await _domain()])).stdout;
    return {
      for (final m
          in RegExp(r'"([^"]+)"\s*=>\s*(true|disabled)').allMatches(out))
        m.group(1)!
    };
  }

  Future<ComponentStatus> _component(
      HostComponent component, String label, Set<String> disabled) async {
    if (!File(_plist(label)).existsSync()) {
      return ComponentStatus(component, ServiceHealth.notInstalled);
    }
    final printed = await _launchctl(['print', '${await _domain()}/$label']);
    if (!printed.ok) {
      return ComponentStatus(
          component,
          disabled.contains(label)
              ? ServiceHealth.disabled
              : ServiceHealth.stopped,
          detail: 'Not loaded');
    }
    final running = RegExp(r'state = running').hasMatch(printed.stdout);
    final pid = int.tryParse(
        RegExp(r'\bpid = (\d+)').firstMatch(printed.stdout)?.group(1) ?? '');
    final exit = RegExp(r'last exit code = (.+)').firstMatch(printed.stdout);
    return ComponentStatus(
        component, running ? ServiceHealth.running : ServiceHealth.stopped,
        pid: pid,
        detail: running
            ? null
            : 'Loaded · last exit ${exit?.group(1) ?? 'unknown'}');
  }

  Future<String?> _output() async {
    final exe = _binary('SwitchAudioSource');
    if (exe == null) return null;
    final result = await _run.run(exe, ['-c', '-t', 'output']);
    return result.ok ? result.stdout.trim() : null;
  }

  @override
  Future<HostStatus> status() async {
    final disabled = await _disabled();
    final server =
        await _component(HostComponent.server, macServerLabel, disabled);
    final client =
        await _component(HostComponent.client, macClientLabel, disabled);
    final output = await _output();
    final exe = _binary('SwitchAudioSource');
    final devices = exe == null
        ? const <String>[]
        : (await _run.run(exe, ['-a', '-t', 'output']))
            .stdout
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList();
    final serverPlist = _readText(_plist(macServerLabel));
    final clientArgs = _programArguments(_readText(_plist(macClientLabel)));
    final hostIdAt = clientArgs.indexOf('--hostID');
    return HostStatus(
        components: [server, client],
        autostart: server.health == ServiceHealth.notInstalled
            ? null
            : !disabled.contains(macServerLabel),
        outputDevice: output,
        outputDevices: devices,
        mode: output == null
            ? null
            : output == blackHoleDevice
                ? OutputMode.systemCapture
                : OutputMode.speakers,
        missingDependencies: _missing(),
        needsMigration: serverPlist != null && !serverPlist.contains(_conf),
        backupAvailable: await RuntimeBackup.latest(layout) != null,
        clientHostId: hostIdAt >= 0 && hostIdAt + 1 < clientArgs.length
            ? clientArgs[hostIdAt + 1]
            : null);
  }

  // --- lifecycle ---

  /// Loads an agent, or restarts its process when already loaded.
  Future<void> _up(String label, {bool kill = false}) async {
    final domain = await _domain();
    if (await _loaded(label)) {
      await _checked(
          '/bin/launchctl', ['kickstart', if (kill) '-k', '$domain/$label']);
    } else {
      if (!File(_plist(label)).existsSync()) {
        throw HostFailure(HostFailureKind.command,
            '$label is not installed. Run the migration first.');
      }
      await _checked('/bin/launchctl', ['bootstrap', domain, _plist(label)]);
    }
  }

  /// bootout, not kill: KeepAlive would respawn a merely killed process.
  Future<void> _down(String label) async {
    if (await _loaded(label)) {
      await _checked(
          '/bin/launchctl', ['bootout', '${await _domain()}/$label']);
    }
  }

  /// The local receiver stays stopped while system audio is captured, or it
  /// would play back into the capture and double on every other room.
  Future<bool> _clientAllowed() async => await _output() != blackHoleDevice;

  @override
  Future<void> start() => serialized(() async {
        _requireDependencies();
        await _up(macServerLabel);
        if (await _clientAllowed()) await _up(macClientLabel);
      });

  @override
  Future<void> stop() => serialized(() async {
        await _down(macClientLabel);
        await _down(macServerLabel);
      });

  @override
  Future<void> restart() => serialized(() async {
        _requireDependencies();
        await _up(macServerLabel, kill: true);
        if (await _clientAllowed()) {
          await _up(macClientLabel, kill: true);
        } else {
          await _down(macClientLabel);
        }
      });

  @override
  Future<void> setAutostart(bool enabled) => serialized(() async {
        final domain = await _domain();
        for (final label in [macServerLabel, macClientLabel]) {
          await _checked('/bin/launchctl',
              [enabled ? 'enable' : 'disable', '$domain/$label']);
        }
      });

  void _requireDependencies() {
    final missing = _missing();
    if (missing.isNotEmpty) {
      throw HostFailure(HostFailureKind.missingDependency,
          'Missing audio tools. Install them with: ${missing.join('; ')}');
    }
  }

  // --- output device ---

  Future<void> _setOutput(String device) async {
    final exe = _binary('SwitchAudioSource') ??
        (throw const HostFailure(HostFailureKind.missingDependency,
            'Install SwitchAudioSource: brew install switchaudio-osx'));
    await _checked(exe, ['-s', device, '-t', 'output']);
  }

  @override
  Future<void> setOutputMode(OutputMode mode, {String? speakers}) =>
      serialized(() async {
        final previous = await _output();
        final target = switch (mode) {
          OutputMode.systemCapture => blackHoleDevice,
          OutputMode.speakers => speakers ??
              (previous != null && previous != blackHoleDevice
                  ? previous
                  : throw const HostFailure(HostFailureKind.command,
                      'Choose the speakers to play through.')),
        };
        final clientWasLoaded = await _loaded(macClientLabel);
        try {
          if (mode == OutputMode.systemCapture) {
            // Stop the receiver before routing into the capture.
            await _down(macClientLabel);
            await _setOutput(target);
          } else {
            await _setOutput(target);
            await _up(macClientLabel);
          }
        } on Exception {
          // Undo only what this call changed: if the user picked another
          // output meanwhile, keep their choice.
          if (previous != null && await _output() == target) {
            await _run.run(_binary('SwitchAudioSource')!,
                ['-s', previous, '-t', 'output']);
          }
          if (clientWasLoaded && previous != blackHoleDevice) {
            await _up(macClientLabel).catchError((_) {});
          }
          rethrow;
        }
      });

  @override
  Future<void> openLog(HostComponent component) async {
    final label =
        component == HostComponent.server ? macServerLabel : macClientLabel;
    final path = RegExp(
                r'<key>StandardOutPath</key>\s*<string>([^<]+)</string>')
            .firstMatch(_readText(_plist(label)) ?? '')
            ?.group(1) ??
        '/tmp/${component == HostComponent.server ? 'snapserver' : 'snapclient'}.log';
    if (!File(path).existsSync()) {
      throw HostFailure(HostFailureKind.command, 'No log yet at $path.');
    }
    await _checked('/usr/bin/open', ['-a', 'Console', path]);
  }

  // --- migration ---

  @override
  Future<void> migrate() => serialized(() async {
        _requireDependencies();
        final serverPlist = _readText(_plist(macServerLabel));
        final clientPlist = _readText(_plist(macClientLabel));
        final serverArgs = _programArguments(serverPlist);
        final confAt = serverArgs.indexOf('-c');
        final oldConf = confAt >= 0 && confAt + 1 < serverArgs.length
            ? serverArgs[confAt + 1]
            : null;
        final oldDir = oldConf == null ? null : File(oldConf).parent.path;
        final clientWasLoaded = await _loaded(macClientLabel);

        final backup = await RuntimeBackup.create(layout);
        await backup.save([
          _plist(macServerLabel),
          _plist(macClientLabel),
          _conf,
        ]);

        try {
          await Directory(layout.dataDir).create(recursive: true);
          await Directory(layout.logsDir).create(recursive: true);
          await _writeConfig(oldConf, oldDir);
          await File(_plist(macServerLabel)).writeAsString(renderLaunchAgent(
              label: macServerLabel,
              arguments: [_binary('snapserver')!, '-c', _conf],
              workingDirectory: layout.dataDir,
              logPath: layout.log('snapserver.log')));
          await File(_plist(macClientLabel)).writeAsString(renderLaunchAgent(
              label: macClientLabel,
              arguments: _clientArguments(_programArguments(clientPlist)),
              logPath: layout.log('snapclient.log')));

          await _down(macClientLabel);
          await _down(macServerLabel);
          await _up(macServerLabel);
          if (clientWasLoaded || clientPlist == null) {
            await _up(macClientLabel);
          }
          await _waitReady(client: clientWasLoaded || clientPlist == null);
        } on Exception catch (error) {
          final restored = await _restore(backup);
          throw HostFailure(
              HostFailureKind.migration,
              'Migration failed ($error). '
              '${restored ? 'The previous setup was restored.' : 'Restoring the previous setup also failed; see ${backup.dir}.'}');
        }
      });

  Future<void> _writeConfig(String? oldConf, String? oldDir) async {
    String text;
    final snapweb = layout.path('snapweb');
    if (oldConf != null && File(oldConf).existsSync()) {
      if (oldDir != null && Directory('$oldDir/snapweb').existsSync()) {
        await copyDirectory(Directory('$oldDir/snapweb'), Directory(snapweb));
      }
      // Keep every tuned setting; only paths into the old checkout move.
      text = await File(oldConf).readAsString();
      if (oldDir != null) text = text.replaceAll(oldDir, layout.dataDir);
    } else {
      text = renderServerConfig(
          binDir: File(_binary('snapserver')!).parent.path,
          home: _home,
          snapwebDir: Directory(snapweb).existsSync() ? snapweb : null);
    }
    await File(_conf).writeAsString(text);
  }

  /// Keeps the receiver's host ID and latency trim; resolves the binary.
  List<String> _clientArguments(List<String> old) {
    final exe = _binary('snapclient')!;
    if (old.isEmpty) {
      return [exe, '-h', '127.0.0.1', '--hostID', 'mac-local'];
    }
    return [exe, ...old.skip(1)];
  }

  Future<void> _waitReady({required bool client}) async {
    final deadline = DateTime.now().add(readyTimeout);
    while (DateTime.now().isBefore(deadline)) {
      final disabled = <String>{};
      final server =
          await _component(HostComponent.server, macServerLabel, disabled);
      final receiver =
          await _component(HostComponent.client, macClientLabel, disabled);
      if (server.health == ServiceHealth.running &&
          (!client || receiver.health == ServiceHealth.running) &&
          await _controlPortOpen()) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw const HostFailure(HostFailureKind.migration,
        'The audio server did not become ready in time.');
  }

  Future<bool> _controlPortOpen() async {
    try {
      final socket = await Socket.connect('127.0.0.1', 1705,
          timeout: const Duration(seconds: 2));
      socket.destroy();
      return true;
    } on SocketException {
      return false;
    }
  }

  Future<bool> _restore(RuntimeBackup backup) async {
    try {
      await _launchctl(['bootout', '${await _domain()}/$macClientLabel']);
      await _launchctl(['bootout', '${await _domain()}/$macServerLabel']);
      await backup.restoreFiles();
      for (final label in [macServerLabel, macClientLabel]) {
        if (File(_plist(label)).existsSync()) await _up(label);
      }
      return true;
    } on Exception {
      return false;
    }
  }

  @override
  Future<void> rollback() => serialized(() async {
        final backup = await RuntimeBackup.latest(layout) ??
            (throw const HostFailure(
                HostFailureKind.rollback, 'No backup to restore.'));
        if (!await _restore(backup)) {
          throw HostFailure(HostFailureKind.rollback,
              'The previous setup could not be restored; see ${backup.dir}.');
        }
      });
}

String? _readText(String path) {
  final file = File(path);
  return file.existsSync() ? file.readAsStringSync() : null;
}

String _firstLine(CommandResult r) {
  final text = (r.stderr.trim().isNotEmpty ? r.stderr : r.stdout).trim();
  return text.isEmpty ? 'exit ${r.exitCode}' : text.split('\n').first;
}

String _xml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _unxml(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&amp;', '&');

List<String> _programArguments(String? plist) {
  final array = RegExp(r'<key>ProgramArguments</key>\s*<array>(.*?)</array>',
          dotAll: true)
      .firstMatch(plist ?? '')
      ?.group(1);
  if (array == null) return const [];
  return RegExp(r'<string>(.*?)</string>', dotAll: true)
      .allMatches(array)
      .map((m) => _unxml(m.group(1)!))
      .toList();
}

/// Agents with KeepAlive so a crashed process comes back, and RunAtLoad so
/// audio starts at login without Lyricsflow running.
String renderLaunchAgent(
        {required String label,
        required List<String> arguments,
        String? workingDirectory,
        required String logPath}) =>
    '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<!-- Generated by Lyricsflow. -->
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${_xml(label)}</string>
  <key>ProgramArguments</key>
  <array>
${arguments.map((a) => '    <string>${_xml(a)}</string>').join('\n')}
  </array>
${workingDirectory == null ? '' : '  <key>WorkingDirectory</key>\n  <string>${_xml(workingDirectory)}</string>\n'}  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>${_xml(logPath)}</string>
  <key>StandardErrorPath</key>
  <string>${_xml(logPath)}</string>
</dict>
</plist>
''';

/// A fresh server configuration matching audio-sync's tuned setup; see
/// audio-sync/snapserver.conf for why each value is what it is.
String renderServerConfig(
        {required String binDir, required String home, String? snapwebDir}) =>
    '''
# Generated by Lyricsflow.
[stream]
# Whole-system capture: set macOS output to $blackHoleDevice first.
source = process://$binDir/sox?name=Mac&sampleformat=48000:16:2&idle_threshold=30000&log_stderr=true&params=-q -t coreaudio "$blackHoleDevice" -t raw -r 48000 -b 16 -e signed-integer -c 2 -
# Spotify Connect receiver; its credential stays in librespot's own cache.
source = librespot://$binDir/librespot?name=Spotify&devicename=Snapcast&bitrate=320&killall=true&disable_audio_cache=true&params=--system-cache $home/.cache/librespot
# AirPlay receiver for Apple Music; port 5001 avoids macOS AirPlay Receiver.
source = airplay://$binDir/shairport-sync?name=AppleMusic&devicename=Snapcast%20AirPlay&port=5001
buffer = 400
codec = flac

[http]
enabled = true
bind_to_address = 0.0.0.0
port = 1780
${snapwebDir == null ? '' : 'doc_root = $snapwebDir\n'}
[server]
''';
