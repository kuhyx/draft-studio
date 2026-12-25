/// The WebSocket under the DevTools session: text out, text in one at a time,
/// so that the reader decides when the next event happens.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

/// The peer closed the connection or broke the protocol.
class WsClosed implements Exception {
  /// Closed because of [message].
  const new(this.message);

  /// What happened.
  final String message;

  @override
  String toString() => message;
}

/// A connected client socket.
abstract interface class Wire {
  /// Send one text message; throws when the socket is closed.
  void send(String text);

  /// The next message, or null when none came within [wait]. Throws
  /// [WsClosed] once everything that arrived was read and the peer is gone.
  Future<String?> next(Duration wait);

  /// Drop the socket (no waiting for a close handshake: chromium is killed
  /// right after).
  void close();
}

/// Opens ws://host:port/path. No proxy, no compression, no Origin header,
/// which chromium accepts.
Future<Wire> connect(String url, Duration timeout) async {
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..findProxy = (_) => 'DIRECT';
  try {
    final socket = await WebSocket.connect(
      url,
      compression: CompressionOptions.compressionOff,
      customClient: client,
    ).timeout(timeout);
    return _SocketWire(socket);
  } on Object catch (e) {
    throw WsClosed('handshake: $e');
  } finally {
    // The upgraded socket is detached from the client and lives on.
    client.close(force: true);
  }
}

class _SocketWire implements Wire {
  new(this._socket) {
    _socket.listen(
      (data) {
        try {
          _inbox.add(data is String ? data : utf8.decode(data as List<int>));
        } on FormatException catch (e) {
          _end(e);
        }
        _wake();
      },
      onError: _end,
      onDone: () => _end('eof'),
    );
  }

  final WebSocket _socket;
  final Queue<String> _inbox = Queue<String>();
  Completer<void>? _arrived;
  String? _closed;

  void _wake() {
    _arrived?.complete();
    _arrived = null;
  }

  void _end(Object why) {
    _closed ??= '$why';
    _wake();
  }

  @override
  void send(String text) {
    if (_closed case final why?) throw WsClosed(why);
    _socket.add(text);
  }

  @override
  Future<String?> next(Duration wait) async {
    if (_inbox.isEmpty && _closed == null) {
      final arrived = _arrived = Completer<void>();
      final timer = Timer(wait, _wake);
      await arrived.future;
      timer.cancel();
    }
    if (_inbox.isNotEmpty) return _inbox.removeFirst();
    if (_closed case final why?) throw WsClosed(why);
    return null;
  }

  @override
  void close() {
    _end('closed');
    unawaited(_socket.close());
  }
}
