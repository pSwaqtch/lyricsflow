/// Controls a Lyricsflow host from the command line, as one more paired device.
///
///     dart run tool/lyricsflow.dart help
///
/// Uses only `dart:` libraries, so it also compiles to a single program:
///
///     dart compile exe tool/lyricsflow.dart -o ~/.local/bin/lyricsflow
// ignore_for_file: avoid_print
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

const usage = '''
lyricsflow <command>

  pair CODE [ADDRESS]   Pair once. On the Mac: Devices > This player > Pair a device
  status                What is playing
  play [SONG]           Resume, or search for SONG and play the first result
  pause | next | prev
  seek SECONDS          Jump to a position (or 1:30)
  volume [0-100]        Show or set the volume
  search TEXT           List matching songs
  queue                 List the next songs
  add SONG              Put the first match for SONG at the end of the queue
  playnext SONG         Put it right after the current song
  lyrics                Print the lyrics of the current song
  speakers [on|off]     Play on several speakers, or show how that is going
''';

class Failure implements Exception {
  const Failure(this.message);
  final String message;
}

final _file =
    File('${Platform.environment['HOME']}/.config/lyricsflow/cli.json');
final _http = HttpClient()..connectionTimeout = const Duration(seconds: 5);

Future<Map<String, dynamic>> _post(String address, String path, Object body,
    [String? token]) async {
  try {
    final request = await _http.postUrl(Uri.parse('http://$address$path'));
    if (token != null) request.headers.set('Authorization', 'Bearer $token');
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(body));
    // Starting the speakers takes a while.
    final response = await request.close().timeout(const Duration(seconds: 40));
    final text = await utf8.decodeStream(response);
    final data = jsonDecode(text) as Map<String, dynamic>;
    if (response.statusCode != 200) throw Failure('${data['error']}');
    return data;
  } on SocketException {
    throw Failure('Lyricsflow does not answer at $address. Open it there and '
        'turn on "Control from other devices".');
  } on TimeoutException {
    throw const Failure('Lyricsflow took too long to answer.');
  }
}

Future<void> _pair(String code, String address) async {
  final host = address.contains(':') ? address : '$address:7490';
  final data = await _post(host, '/r1/pair',
      {'code': code.replaceAll(' ', ''), 'name': 'Command line'});
  await _file.parent.create(recursive: true);
  // The token is a login: only this user may read it, from the first byte.
  await _file.writeAsString('');
  if ((await Process.run('chmod', ['600', _file.path])).exitCode != 0) {
    throw Failure('Could not protect ${_file.path}.');
  }
  await _file
      .writeAsString(jsonEncode({'address': host, 'token': data['token']}));
  print('Paired with ${data['name']}.');
}

Future<dynamic> _call(String method,
    [Map<String, Object?> args = const {}]) async {
  if (!_file.existsSync()) {
    throw const Failure('Not paired yet. Run: lyricsflow pair CODE');
  }
  final saved = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
  final data = await _post(saved['address'] as String, '/r1/call',
      {'method': method, ...args}, saved['token'] as String);
  return data['result'];
}

String _time(num ms) =>
    '${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}';

String _song(Map<String, dynamic> t) =>
    '${t['title']} - ${t['artist']} (${_time(t['durationMs'] as num)})';

Future<List<Map<String, dynamic>>> _search(String text) async =>
    ((await _call('search', {'query': text})) as List).cast();

Future<Map<String, dynamic>> _first(String text) async {
  if (text.isEmpty) throw const Failure('Which song?');
  final found = await _search(text);
  if (found.isEmpty) throw Failure('Nothing found for "$text".');
  return found.first;
}

Future<void> _status() async {
  final now = ((await _call('state')) as Map)['now'] as Map<String, dynamic>?;
  if (now == null) return print('Nothing is playing.');
  print('${now['isPlaying'] == true ? 'Playing' : 'Paused'}: ${_song(now)}');
  print('At ${_time(now['progressMs'] as num)}, '
      'volume ${now['volumePercent'] ?? 'unknown'}');
}

int _number(String? text, String what) =>
    int.tryParse(text ?? '') ?? (throw Failure('Give $what as a number.'));

int _position(String? text) {
  final parts = (text ?? '').split(':');
  return parts.length == 2
      ? _number(parts[0], 'the minutes') * 60 + _number(parts[1], 'the seconds')
      : _number(text, 'the position');
}

Future<void> _run(String command, List<String> rest) async {
  final text = rest.join(' ');
  switch (command) {
    case 'pair':
      if (rest.isEmpty) throw const Failure('Give the code shown on the Mac.');
      await _pair(rest.first, rest.length > 1 ? rest[1] : 'localhost');
    case 'status':
      await _status();
    case 'play' when text.isEmpty:
      await _call('play');
    case 'play':
      final song = await _first(text);
      await _call('playTrack', {'uri': song['uri']});
      print('Playing: ${_song(song)}');
    case 'pause' || 'next':
      await _call(command);
    case 'prev':
      await _call('previous');
    case 'seek':
      await _call('seek', {'positionMs': _position(text) * 1000});
    case 'volume' when text.isEmpty:
      await _status();
    case 'volume':
      await _call('volume', {'percent': _number(text, 'the volume')});
    case 'search':
      (await _search(text)).map(_song).forEach(print);
    case 'queue':
      final next = ((await _call('queue')) as Map)['upNext'] as List;
      if (next.isEmpty) print('Nothing is up next.');
      next.cast<Map<String, dynamic>>().map(_song).forEach(print);
    case 'add' || 'playnext':
      final song = await _first(text);
      await _call(
          'enqueue', {'uri': song['uri'], 'next': command == 'playnext'});
      print('Added: ${_song(song)}');
    case 'lyrics':
      final lines = ((await _call('lyrics')) as Map)['lines'] as List;
      if (lines.isEmpty) print('No lyrics found.');
      for (final line in lines) {
        print((line as Map)['text']);
      }
    case 'speakers':
      if (!const ['', 'on', 'off'].contains(text)) {
        throw const Failure('Use: speakers on, or speakers off.');
      }
      final s =
          (await _call('speakers', {'on': text.isEmpty ? null : text == 'on'}))
              as Map;
      print('Several speakers: ${s['phase']}');
      if (s['message'] != null) print(s['message']);
      final others = s['speakers'] as List;
      if (s['phase'] == 'on') {
        print(
            'Also playing on: ${others.isEmpty ? 'none yet' : others.join(', ')}');
        print(
            'Connect a Snapcast app to: ${(s['addresses'] as List).join(' or ')}');
      }
    case 'help' || '-h' || '--help':
      stdout.write(usage);
    default:
      throw Failure('Unknown command "$command".\n\n$usage');
  }
}

Future<void> main(List<String> args) async {
  try {
    await _run(args.isEmpty ? 'help' : args.first, args.skip(1).toList());
  } on Failure catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
  } finally {
    _http.close(force: true);
  }
}
