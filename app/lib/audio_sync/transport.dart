/// Carries bounded newline-delimited Snapcast messages over a cancellable TCP socket.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'endpoint.dart';
import 'failures.dart';

abstract interface class SnapcastTransport {
  Stream<String> get messages;
  void send(String message);
  Future<void> close();
}

typedef SnapcastTransportFactory = Future<SnapcastTransport> Function(
    SnapcastEndpoint endpoint);

class TcpSnapcastTransport implements SnapcastTransport {
  TcpSnapcastTransport._(this._socket);
  static const connectTimeout = Duration(seconds: 5);
  // Status includes base64 artwork even though the control models discard it.
  // The live AirPlay source already produces 3.7 MB snapshots; keep a bounded
  // allowance for several streams rather than rejecting ordinary album art.
  static const maximumFrameBytes = 16 * 1024 * 1024;
  static const newlineByte = 10;
  final Socket _socket;

  static Future<SnapcastTransport> connect(SnapcastEndpoint endpoint) async {
    try {
      final socket = await Socket.connect(endpoint.host, endpoint.controlPort,
          timeout: connectTimeout);
      socket.setOption(SocketOption.tcpNoDelay, true);
      return TcpSnapcastTransport._(socket);
    } on Exception {
      throw const AudioSyncFailure(AudioSyncFailureKind.connection,
          'Could not reach the audio server. Check its address and network access.');
    }
  }

  @override
  Stream<String> get messages async* {
    final frame = BytesBuilder(copy: false);
    await for (final chunk in _socket) {
      var start = 0;
      for (var index = 0; index < chunk.length; index++) {
        if (chunk[index] != newlineByte) continue;
        if (frame.length + index - start > maximumFrameBytes) {
          throw const FormatException(
              'Snapcast message exceeds the size limit.');
        }
        frame.add(chunk.sublist(start, index));
        final line = utf8.decode(frame.takeBytes()).trim();
        if (line.isNotEmpty) yield line;
        start = index + 1;
      }
      if (frame.length + chunk.length - start > maximumFrameBytes) {
        throw const FormatException('Snapcast message exceeds the size limit.');
      }
      frame.add(chunk.sublist(start));
    }
    if (frame.isNotEmpty) {
      throw const FormatException(
          'Snapcast closed with an incomplete message.');
    }
  }

  @override
  void send(String message) {
    final bytes = utf8.encode('$message\n');
    if (bytes.length > maximumFrameBytes) {
      throw const AudioSyncFailure(AudioSyncFailureKind.protocol,
          'The audio-server request exceeds the size limit.');
    }
    _socket.add(bytes);
  }

  @override
  Future<void> close() async => _socket.destroy();
}
