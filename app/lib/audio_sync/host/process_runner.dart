/// Runs host commands with a bounded timeout; injectable so adapters stay testable.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class CommandResult {
  const CommandResult(this.exitCode, this.stdout, this.stderr);
  final int exitCode;
  final String stdout, stderr;
  bool get ok => exitCode == 0;
}

abstract interface class ProcessRunner {
  Future<CommandResult> run(String executable, List<String> arguments,
      {Duration timeout});
}

class SystemProcessRunner implements ProcessRunner {
  const SystemProcessRunner();
  static const defaultTimeout = Duration(seconds: 10);

  @override
  Future<CommandResult> run(String executable, List<String> arguments,
      {Duration timeout = defaultTimeout}) async {
    final process = await Process.start(executable, arguments);
    final out = process.stdout.transform(utf8.decoder).join();
    final err = process.stderr.transform(utf8.decoder).join();
    try {
      final code = await process.exitCode.timeout(timeout);
      return CommandResult(code, await out, await err);
    } on TimeoutException {
      process.kill();
      return CommandResult(
          -1, await out, 'Timed out after ${timeout.inSeconds} s.');
    }
  }
}
