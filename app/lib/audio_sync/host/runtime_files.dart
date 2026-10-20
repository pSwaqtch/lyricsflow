/// Generated runtime files and backups, kept in application-data directories
/// instead of the repository checkout.
library;

import 'dart:convert';
import 'dart:io';

String _join(List<String> parts) => parts.join(Platform.pathSeparator);

/// Per-user locations; nothing here embeds a user name or a repo path.
class RuntimeLayout {
  RuntimeLayout(this.dataDir, this.logsDir);

  factory RuntimeLayout.current() {
    final env = Platform.environment;
    if (Platform.isWindows) {
      final base = _join([env['LOCALAPPDATA'] ?? '', 'Lyricsflow']);
      return RuntimeLayout(
          _join([base, 'audio-sync']), _join([base, 'audio-sync', 'logs']));
    }
    final home = env['HOME'] ?? '';
    return RuntimeLayout(
        _join([
          home,
          'Library',
          'Application Support',
          'Lyricsflow',
          'audio-sync'
        ]),
        _join([home, 'Library', 'Logs', 'Lyricsflow']));
  }

  final String dataDir, logsDir;
  String path(String name) => _join([dataDir, name]);
  String log(String name) => _join([logsDir, name]);
  String get backupsDir => path('backups');
}

/// One backup per migration: copies of the files it replaced, and which
/// ones did not exist (so rollback removes them instead of restoring).
class RuntimeBackup {
  RuntimeBackup(this.dir);
  final String dir;
  static const _manifest = 'manifest.json';

  static Future<RuntimeBackup> create(RuntimeLayout layout) async {
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[:.]'), '-')
        .substring(0, 19);
    final dir = Directory(_join([layout.backupsDir, stamp]));
    await dir.create(recursive: true);
    return RuntimeBackup(dir.path);
  }

  static Future<RuntimeBackup?> latest(RuntimeLayout layout) async {
    final root = Directory(layout.backupsDir);
    if (!await root.exists()) return null;
    final dirs = await root
        .list()
        .where((e) =>
            e is Directory && File(_join([e.path, _manifest])).existsSync())
        .map((e) => e.path)
        .toList();
    if (dirs.isEmpty) return null;
    dirs.sort();
    return RuntimeBackup(dirs.last);
  }

  /// Original path -> backup copy, or null when the original was absent.
  Future<Map<String, String?>> entries() async {
    final data = jsonDecode(await File(_join([dir, _manifest])).readAsString())
        as Map<String, dynamic>;
    return {
      for (final e in (data['files'] as Map<String, dynamic>).entries)
        e.key: e.value as String?
    };
  }

  /// Copies each existing file and records the absent ones.
  Future<void> save(Iterable<String> paths,
      {Map<String, String> extra = const {}}) async {
    final files = <String, String?>{};
    var i = 0;
    for (final path in paths) {
      final file = File(path);
      if (await file.exists()) {
        final copy = _join([dir, '${i++}-${file.uri.pathSegments.last}']);
        await file.copy(copy);
        files[path] = copy;
      } else {
        files[path] = null;
      }
    }
    for (final e in extra.entries) {
      final copy = _join([dir, e.key]);
      await File(copy).writeAsString(e.value);
    }
    await File(_join([dir, _manifest])).writeAsString(jsonEncode({
      'created': DateTime.now().toIso8601String(),
      'files': files,
    }));
  }

  String extraPath(String name) => _join([dir, name]);

  /// Puts every recorded file back, removing ones that did not exist.
  Future<void> restoreFiles() async {
    for (final e in (await entries()).entries) {
      final target = File(e.key);
      if (e.value == null) {
        if (await target.exists()) await target.delete();
      } else {
        await target.parent.create(recursive: true);
        await File(e.value!).copy(e.key);
      }
    }
  }
}

Future<void> copyDirectory(Directory from, Directory to) async {
  if (await to.exists()) await to.delete(recursive: true);
  await to.create(recursive: true);
  await for (final entity in from.list(recursive: true, followLinks: false)) {
    final relative = entity.path.substring(from.path.length + 1);
    final target = _join([to.path, relative]);
    if (entity is Directory) {
      await Directory(target).create(recursive: true);
    } else if (entity is File) {
      await File(target).parent.create(recursive: true);
      await entity.copy(target);
    }
  }
}
