/// Similar songs from services that aren't tied to a streaming app.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../lyrics.dart' show decodeHtmlEntities;

class SongRef {
  const SongRef({required this.title, required this.artist, this.durationMs});
  final String title, artist;
  final int? durationMs;
  @override
  String toString() => '$title — $artist';
}

class SuggestionFailure implements Exception {
  const SuggestionFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract interface class SuggestionSource {
  /// Songs like [seed], best first. Empty when the service doesn't know it.
  Future<List<SongRef>> similar(SongRef seed);
}

const _timeout = Duration(seconds: 20);
const _headers = {
  'User-Agent': 'lyricsflow (https://github.com/pSwaqtch/lyricsflow)'
};

Future<Object?> _get(http.Client client, Uri uri, String service) async {
  try {
    final response = await client.get(uri, headers: _headers).timeout(_timeout);
    if (response.statusCode == 200) {
      return jsonDecode(utf8.decode(response.bodyBytes));
    }
    // Last.fm explains a bad key in the body of its 4xx replies.
    if (service == 'Last.fm' && response.statusCode == 403) {
      throw const SuggestionFailure('Last.fm refused the API key.');
    }
    throw SuggestionFailure('$service answered ${response.statusCode}.');
  } on TimeoutException {
    throw SuggestionFailure('$service did not answer in time.');
  } on http.ClientException {
    throw SuggestionFailure('Can’t reach $service.');
  } on FormatException {
    throw SuggestionFailure('$service sent an unreadable reply.');
  }
}

/// ListenBrainz's experimental similarity data, built from what people play in
/// one sitting. Needs no account.
class ListenBrainzSource implements SuggestionSource {
  ListenBrainzSource({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;
  static const _host = 'labs.api.listenbrainz.org';
  static const _algorithm = 'session_based_days_7500_session_300_'
      'contribution_5_threshold_15_limit_50_skip_30';

  /// A song has several recordings and only some carry similarity data.
  static const _recordings = 3;

  @override
  Future<List<SongRef>> similar(SongRef seed) async {
    final found = await _get(
        _client,
        Uri.https(_host, '/recording-search/json',
            {'query': '${seed.artist} ${seed.title}'}),
        'ListenBrainz');
    if (found is! List) return const [];
    final ids = found
        .whereType<Map<String, dynamic>>()
        .map((r) => r['recording_mbid'])
        .whereType<String>()
        .take(_recordings);
    for (final id in ids) {
      final data = await _get(
          _client,
          Uri.https(_host, '/similar-recordings/json',
              {'recording_mbids': id, 'algorithm': _algorithm}),
          'ListenBrainz');
      final songs = [
        if (data is List)
          for (final r in data.whereType<Map<String, dynamic>>())
            if (r['recording_name'] is String &&
                r['artist_credit_name'] is String)
              SongRef(
                  title: r['recording_name'] as String,
                  artist: r['artist_credit_name'] as String)
      ];
      if (songs.isNotEmpty) return songs;
    }
    return const [];
  }
}

/// Last.fm's similar tracks; needs the user's own free API key.
class LastFmSource implements SuggestionSource {
  LastFmSource(this.apiKey, {http.Client? client})
      : _client = client ?? http.Client();
  final String apiKey;
  final http.Client _client;

  @override
  Future<List<SongRef>> similar(SongRef seed) async {
    final data = await _get(
        _client,
        Uri.https('ws.audioscrobbler.com', '/2.0/', {
          'method': 'track.getSimilar',
          'artist': seed.artist,
          'track': seed.title,
          'autocorrect': '1',
          'limit': '50',
          'format': 'json',
          'api_key': apiKey,
        }),
        'Last.fm');
    if (data is! Map<String, dynamic>) return const [];
    // Error 6 only means the song is unknown.
    if (data['error'] != null && data['error'] != 6) {
      throw SuggestionFailure('Last.fm: ${data['message']}');
    }
    final tracks = (data['similartracks'] as Map?)?['track'];
    return [
      if (tracks is List)
        for (final t in tracks.whereType<Map<String, dynamic>>())
          if (t['name'] is String && (t['artist'] as Map?)?['name'] is String)
            SongRef(
                title: decodeHtmlEntities(t['name'] as String),
                artist:
                    decodeHtmlEntities((t['artist'] as Map)['name'] as String),
                durationMs: switch (t['duration']) {
                  final num s when s > 0 => (s * 1000).round(),
                  _ => null
                })
    ];
  }
}
