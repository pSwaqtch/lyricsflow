/// Searches the Apple catalog and starts a selected song through the active provider.
library;

import 'package:flutter/material.dart';
import '../playback/models.dart';
import '../playback/music_client.dart';

class CatalogSearch extends StatefulWidget {
  const CatalogSearch(
      {super.key, required this.client, required this.onPlayed});
  final SearchClient client;
  final VoidCallback onPlayed;

  @override
  State<CatalogSearch> createState() => _CatalogSearchState();
}

class _CatalogSearchState extends State<CatalogSearch> {
  final _query = TextEditingController();
  List<TrackSummary> _results = const [];
  bool _busy = false;
  String? _error;
  bool _searched = false;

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

  Future<void> _play(TrackSummary track) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.client.playTrack(track.uri);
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

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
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
                  child: ListView.builder(
                      itemCount: _results.length,
                      itemBuilder: (context, index) {
                        final track = _results[index];
                        return ListTile(
                            title: Text(track.title),
                            subtitle: Text(track.artist),
                            trailing: const Icon(Icons.play_arrow_rounded),
                            enabled: !_busy,
                            onTap: () => _play(track));
                      })),
            ])),
        actions: [
          TextButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              child: const Text('Close'))
        ],
      ));
}
