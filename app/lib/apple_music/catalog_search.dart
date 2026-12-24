/// Finds music in the active provider: search songs, queue them, or start one
/// of the user's playlists and recommendations.
library;

import 'package:flutter/material.dart';
import '../playback/models.dart';
import '../playback/music_client.dart';

class CatalogSearch extends StatefulWidget {
  const CatalogSearch(
      {super.key, required this.client, required this.onPlayed});
  final SearchClient client;

  /// Called when playback or the queue changed.
  final VoidCallback onPlayed;

  @override
  State<CatalogSearch> createState() => _CatalogSearchState();
}

class _CatalogSearchState extends State<CatalogSearch> {
  final _query = TextEditingController();
  List<TrackSummary> _results = const [];
  List<MusicCollection> _collections = const [];
  final _queued = <String>{};
  bool _busy = false;
  String? _error;
  bool _searched = false;

  LibraryClient? get _library =>
      widget.client is LibraryClient ? widget.client as LibraryClient : null;
  QueueEditClient? get _queue => widget.client is QueueEditClient
      ? widget.client as QueueEditClient
      : null;

  @override
  void initState() {
    super.initState();
    if (_library != null) _browse();
  }

  /// Loads alongside searching; browsing never blocks the search field.
  Future<void> _browse() async {
    try {
      final found = await _library!.collections();
      if (mounted) setState(() => _collections = found);
    } catch (error) {
      if (mounted && !_searched) setState(() => _error = '$error');
    }
  }

  Future<void> _search() async {
    if (_busy || _query.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.client.search(_query.text);
      if (mounted) {
        setState(() {
          _results = result;
          _searched = true;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _play(Future<void> Function() start) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await start();
      if (!mounted) return;
      setState(() => _busy = false);
      // Re-enable route dismissal before closing. Switching sources while a
      // play request is pending could otherwise start audio in the old player.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      widget.onPlayed();
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = '$error';
          _busy = false;
        });
      }
    }
  }

  Future<void> _enqueue(TrackSummary track, {required bool next}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _queue!.enqueue(track.uri, next: next);
      if (!mounted) return;
      _queued.add(track.uri);
      widget.onPlayed();
    } catch (error) {
      if (mounted) _error = '$error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Widget _song(TrackSummary track) => ListTile(
      title: Text(track.title),
      subtitle: Text(track.artist),
      trailing: _queue == null
          ? const Icon(Icons.play_arrow_rounded)
          : _queued.contains(track.uri)
              ? const Icon(Icons.check, semanticLabel: 'In the queue')
              : PopupMenuButton<bool>(
                  tooltip: 'Add to queue',
                  icon: const Icon(Icons.playlist_add_rounded),
                  enabled: !_busy,
                  onSelected: (next) => _enqueue(track, next: next),
                  itemBuilder: (_) => const [
                        PopupMenuItem(value: true, child: Text('Play next')),
                        PopupMenuItem(value: false, child: Text('Play last')),
                      ]),
      enabled: !_busy,
      onTap: () => _play(() => widget.client.playTrack(track.uri)));

  Widget _collection(int i) {
    final c = _collections[i];
    final tile = ListTile(
        title: Text(c.title),
        subtitle: c.subtitle == null ? null : Text(c.subtitle!),
        trailing: const Icon(Icons.play_arrow_rounded),
        enabled: !_busy,
        onTap: () => _play(() => _library!.playCollection(c.id)));
    if (i > 0 && _collections[i - 1].section == c.section) return tile;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(c.section,
              style: const TextStyle(
                  color: Colors.white70, fontWeight: FontWeight.w700))),
      tile
    ]);
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('Search Apple Music'),
        content: SizedBox(
            width: 560,
            height: 400,
            child: Column(children: [
              TextField(
                  controller: _query,
                  autofocus: true,
                  enabled: !_busy,
                  onSubmitted: (_) => _search(),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                      labelText: 'Song or artist',
                      suffixIcon: IconButton(
                          tooltip: 'Search',
                          onPressed: _busy ? null : _search,
                          icon: const Icon(Icons.search)))),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(_error!,
                        style: const TextStyle(color: Color(0xFFFFB4A9)))),
              if (_searched && _results.isEmpty && !_busy)
                const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No songs found.')),
              Expanded(
                  child: Material(
                      type: MaterialType.transparency,
                      child: _searched
                          ? ListView.builder(
                              itemCount: _results.length,
                              itemBuilder: (_, i) => _song(_results[i]))
                          : ListView.builder(
                              itemCount: _collections.length,
                              itemBuilder: (_, i) => _collection(i)))),
            ])),
        actions: [
          TextButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              child: const Text('Close'))
        ],
      ));
}
