/// Makes this phone one of the speakers of the device it joined.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lyricsflow_musickit/lyricsflow_musickit.dart';

import '../playback/music_client.dart';
import '../remote/remote_client.dart';

class SpeakerHere extends ChangeNotifier {
  SpeakerHere(
      {required RemoteClient? Function() joined, required String deviceName})
      : _joined = joined,
        _name = deviceName;

  /// The joined device, or null while another music source is chosen.
  final RemoteClient? Function() _joined;
  final String _name;
  static const _checkInterval = Duration(seconds: 2);

  Timer? _timer;
  bool _on = false, _busy = false, _connected = false, _disposed = false;
  String? _error;

  bool get available => _on || _joined()?.host != null;
  bool get on => _on;
  bool get busy => _busy;
  bool get connected => _connected;
  String? get error => _error;

  Future<void> setOn(bool value) async {
    if (_busy || value == _on) return;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      value ? await _start() : await _stop();
    } on MusicControlException catch (e) {
      _error = e.message;
    } on MusicAuthException catch (e) {
      _error = e.message;
    } on PlatformException catch (e) {
      _error = e.message ?? 'This phone could not start playing.';
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _start() async {
    final client = _joined();
    if (client == null) return;
    await client.startSpeakers();
    await musicKitChannel.invokeMethod<void>(
        'speakerStart', {'host': client.host!.address, 'name': _name});
    _on = true;
    _timer = Timer.periodic(_checkInterval, (_) => unawaited(_check()));
  }

  /// The host goes back to its own sound once its last extra speaker left.
  Future<void> _stop() async {
    _timer?.cancel();
    _on = _connected = false;
    await musicKitChannel.invokeMethod<void>('speakerStop');
  }

  Future<void> _check() async {
    final now =
        await musicKitChannel.invokeMethod<bool>('speakerConnected') ?? false;
    if (_disposed || !_on || now == _connected) return;
    _connected = now;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_on) unawaited(_stop());
    super.dispose();
  }
}
