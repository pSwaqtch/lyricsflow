/// Windows: the per-user Snapclient scheduled task and a supervising wrapper.
library;

import 'dart:convert';
import 'dart:io';

import 'host_manager.dart';
import 'host_models.dart';
import 'process_runner.dart';
import 'runtime_files.dart';

const windowsTaskName = 'Snapclient';
const _legacyExe = r'C:\snapcast\snapclient.exe';
const _legacyServer = 'z-mac.local';
const _legacyHostId = 'rog';

/// The legacy task ran a wrapper that spawned snapclient and exited at once,
/// so Task Scheduler never saw the client fail. The generated supervisor
/// waits for snapclient, restarts it with backoff, and stops on a flag file.
class WindowsHostManager with SerializedHost implements HostManager {
  WindowsHostManager(
      {required ProcessRunner runner,
      RuntimeLayout? layout,
      this.readyTimeout = const Duration(seconds: 10)})
      : _run = runner,
        layout = layout ?? RuntimeLayout.current();

  final ProcessRunner _run;
  final RuntimeLayout layout;
  final Duration readyTimeout;

  @override
  HostCapabilities get capabilities => const HostCapabilities(
      lifecycle: true, autostart: true, logs: true, migrate: true);

  String get _supervisor => layout.path('snapclient-supervisor.vbs');
  String get _stopFlag => layout.path('stop.flag');
  String get _log => layout.log('client.log');

  /// Task Scheduler cmdlets report language-neutral state names, unlike
  /// schtasks' localized text output.
  Future<CommandResult> _ps(String script) => _run.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        script
      ]);

  Future<CommandResult> _checked(String script, String action) async {
    final result = await _ps(script);
    if (!result.ok) {
      final text = result.stderr.trim().isEmpty ? result.stdout : result.stderr;
      throw HostFailure(HostFailureKind.command,
          '$action failed: ${text.trim().split('\n').first}');
    }
    return result;
  }

  static String _q(String s) => "'${s.replaceAll("'", "''")}'";

  Future<Map<String, dynamic>?> _task() async {
    final result = await _ps(
        "\$t = Get-ScheduledTask -TaskName ${_q(windowsTaskName)} -ErrorAction SilentlyContinue; "
        "if (\$t) { [pscustomobject]@{ state = \"\$(\$t.State)\"; "
        "execute = \$t.Actions[0].Execute; arguments = \$t.Actions[0].Arguments } | ConvertTo-Json -Compress }");
    final text = result.stdout.trim();
    return result.ok && text.isNotEmpty
        ? jsonDecode(text) as Map<String, dynamic>
        : null;
  }

  /// Managed snapclient processes only: the configured executable path.
  Future<List<int>> _clientPids(String exe) async {
    final result = await _ps(
        "Get-Process snapclient -ErrorAction SilentlyContinue | "
        "Where-Object { \$_.Path -eq ${_q(exe)} } | ForEach-Object { \$_.Id }");
    return result.stdout
        .split(RegExp(r'\s+'))
        .map(int.tryParse)
        .whereType<int>()
        .toList();
  }

  /// Executable, server, and host ID from the supervisor or the legacy
  /// wrapper the task runs; audio-sync's defaults otherwise.
  _ClientSettings _settings(Map<String, dynamic>? task) {
    final script = RegExp(r'([A-Za-z]:\\[^"]+\.vbs)')
        .firstMatch('${task?['arguments'] ?? ''}')
        ?.group(1);
    final text = script != null && File(script).existsSync()
        ? File(script).readAsStringSync()
        : '';
    final exe =
        RegExp(r'([A-Za-z]:\\[^"]*snapclient\.exe)', caseSensitive: false)
                .firstMatch(text)
                ?.group(1) ??
            _legacyExe;
    final host =
        RegExp(r'-h\s+([^\s"]+)').firstMatch(text)?.group(1) ?? _legacyServer;
    final id = RegExp(r'--hostID\s+([^\s"]+)').firstMatch(text)?.group(1) ??
        _legacyHostId;
    return _ClientSettings(exe, host, id);
  }

  @override
  Future<HostStatus> status() async {
    final task = await _task();
    if (task == null) {
      return const HostStatus(components: [
        ComponentStatus(HostComponent.client, ServiceHealth.notInstalled)
      ]);
    }
    final settings = _settings(task);
    final pids = await _clientPids(settings.exe);
    final state = task['state'] as String?;
    final health = pids.isNotEmpty
        ? ServiceHealth.running
        : state == 'Disabled'
            ? ServiceHealth.disabled
            : ServiceHealth.stopped;
    return HostStatus(
        components: [
          ComponentStatus(HostComponent.client, health,
              pid: pids.firstOrNull, detail: 'Task $state')
        ],
        autostart: state != 'Disabled',
        missingDependencies: File(settings.exe).existsSync()
            ? const []
            : [
                'Install snapclient at ${settings.exe} (see audio-sync/README.md)'
              ],
        needsMigration: !'${task['arguments']}'.contains(_supervisor),
        backupAvailable: await RuntimeBackup.latest(layout) != null,
        clientHostId: settings.hostId);
  }

  Future<void> _start() async {
    final flag = File(_stopFlag);
    if (flag.existsSync()) flag.deleteSync();
    await _checked('Start-ScheduledTask -TaskName ${_q(windowsTaskName)}',
        'Starting the Snapclient task');
  }

  /// The flag makes the supervisor exit instead of restarting the client.
  Future<void> _stop(String exe) async {
    await Directory(layout.dataDir).create(recursive: true);
    await File(_stopFlag).writeAsString('stop');
    await _ps(
        'Stop-ScheduledTask -TaskName ${_q(windowsTaskName)} -ErrorAction SilentlyContinue');
    await _ps("Get-Process snapclient -ErrorAction SilentlyContinue | "
        "Where-Object { \$_.Path -eq ${_q(exe)} } | Stop-Process -Force");
  }

  @override
  Future<void> start() => serialized(() async {
        final task = await _task() ??
            (throw const HostFailure(HostFailureKind.command,
                'The Snapclient task is not installed. Run the migration first.'));
        if ((await _clientPids(_settings(task).exe)).isEmpty) await _start();
      });

  @override
  Future<void> stop() => serialized(() async {
        await _stop(_settings(await _task()).exe);
      });

  @override
  Future<void> restart() => serialized(() async {
        final task = await _task();
        await _stop(_settings(task).exe);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await _start();
      });

  @override
  Future<void> setAutostart(bool enabled) => serialized(() async {
        await _checked(
            '${enabled ? 'Enable' : 'Disable'}-ScheduledTask -TaskName ${_q(windowsTaskName)} | Out-Null',
            enabled ? 'Enabling autostart' : 'Disabling autostart');
      });

  /// Output devices belong to snapclient's `--soundcard`; not managed yet.
  @override
  Future<void> setOutputMode(OutputMode mode, {String? speakers}) =>
      Future.error(const HostFailure(HostFailureKind.unsupported,
          'Output selection is managed on the audio server computer.'));

  @override
  Future<void> openLog(HostComponent component) async {
    final settings = _settings(await _task());
    final path = File(_log).existsSync()
        ? _log
        : File(settings.exe).parent.uri.resolve('client.log').toFilePath();
    if (!File(path).existsSync()) {
      throw HostFailure(HostFailureKind.command, 'No log yet at $path.');
    }
    await _run.run('explorer.exe', [path]);
  }

  @override
  Future<void> migrate() => serialized(() async {
        final task = await _task();
        final settings = _settings(task);
        if (!File(settings.exe).existsSync()) {
          throw HostFailure(HostFailureKind.missingDependency,
              'snapclient was not found at ${settings.exe}.');
        }
        final backup = await RuntimeBackup.create(layout);
        final exported = task == null
            ? null
            : (await _ps(
                    'Export-ScheduledTask -TaskName ${_q(windowsTaskName)}'))
                .stdout;
        await backup.save([
          _supervisor
        ], extra: {
          if (exported != null && exported.trim().isNotEmpty)
            'task.xml': exported
        });
        try {
          await Directory(layout.dataDir).create(recursive: true);
          await Directory(layout.logsDir).create(recursive: true);
          await File(_supervisor).writeAsString(renderSupervisor(
              exe: settings.exe,
              server: settings.server,
              hostId: settings.hostId,
              logPath: _log,
              stopFlag: _stopFlag));
          final xml = layout.path('task.xml');
          await File(xml).writeAsString(renderTask(_supervisor));
          await _stop(settings.exe);
          await _checked(
              'Register-ScheduledTask -TaskName ${_q(windowsTaskName)} '
                  '-Xml (Get-Content -Raw ${_q(xml)}) -Force | Out-Null',
              'Registering the Snapclient task');
          await _start();
          await _waitRunning(settings.exe);
        } on Exception catch (error) {
          final restored = await _restore(backup, settings.exe);
          throw HostFailure(
              HostFailureKind.migration,
              'Migration failed ($error). '
              '${restored ? 'The previous task was restored.' : 'Restoring the previous task also failed; see ${backup.dir}.'}');
        }
      });

  Future<void> _waitRunning(String exe) async {
    final deadline = DateTime.now().add(readyTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if ((await _clientPids(exe)).isNotEmpty) return;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw const HostFailure(
        HostFailureKind.migration, 'snapclient did not start in time.');
  }

  Future<bool> _restore(RuntimeBackup backup, String exe) async {
    try {
      await _stop(exe);
      await backup.restoreFiles();
      final xml = backup.extraPath('task.xml');
      if (File(xml).existsSync()) {
        await _checked(
            'Register-ScheduledTask -TaskName ${_q(windowsTaskName)} '
                '-Xml (Get-Content -Raw ${_q(xml)}) -Force | Out-Null',
            'Restoring the Snapclient task');
        await _start();
      } else {
        await _ps(
            'Unregister-ScheduledTask -TaskName ${_q(windowsTaskName)} -Confirm:\$false -ErrorAction SilentlyContinue');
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
        if (!await _restore(backup, _settings(await _task()).exe)) {
          throw HostFailure(HostFailureKind.rollback,
              'The previous task could not be restored; see ${backup.dir}.');
        }
      });
}

class _ClientSettings {
  const _ClientSettings(this.exe, this.server, this.hostId);
  final String exe, server, hostId;
}

String _vbs(String s) => '"${s.replaceAll('"', '""')}"';

/// Runs hidden, waits for snapclient, and restarts it with backoff (2 s up
/// to 60 s, reset after a minute of healthy running) until the stop flag
/// appears.
String renderSupervisor(
    {required String exe,
    required String server,
    required String hostId,
    required String logPath,
    required String stopFlag}) {
  final command =
      'cmd /c ""$exe" -h $server --hostID $hostId >> "$logPath" 2>&1"';
  return '''
' Generated by Lyricsflow: keeps snapclient running for the $windowsTaskName task.
Set sh = CreateObject("WScript.Shell")
Set fs = CreateObject("Scripting.FileSystemObject")
stopFlag = ${_vbs(stopFlag)}
delay = 2
Do
  If fs.FileExists(stopFlag) Then WScript.Quit 0
  started = Timer
  sh.Run ${_vbs(command)}, 0, True
  If fs.FileExists(stopFlag) Then WScript.Quit 0
  If Timer - started > 60 Then
    delay = 2
  Else
    delay = delay * 2
    If delay > 60 Then delay = 60
  End If
  WScript.Sleep delay * 1000
Loop
''';
}

/// Same trigger and session as audio-sync's task, without elevation (the
/// interactive user's audio session is all snapclient needs).
String renderTask(String supervisor) => '''
<?xml version="1.0"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Snapcast client, supervised by Lyricsflow. Logs in the Lyricsflow audio-sync logs folder.</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger><Enabled>true</Enabled></LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <Priority>5</Priority>
    <RestartOnFailure>
      <Interval>PT1M</Interval>
      <Count>999</Count>
    </RestartOnFailure>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>wscript.exe</Command>
      <Arguments>"${supervisor.replaceAll('&', '&amp;')}"</Arguments>
    </Exec>
  </Actions>
</Task>
''';
