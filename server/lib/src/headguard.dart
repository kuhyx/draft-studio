/// Reads each request head before `dart:io` does.
///
/// `dart:io` keeps only the last `Host` and resolves dot segments (`..`,
/// `%2e%2e`) before a route sees the path. Python does neither, so without this
/// a foreign first `Host` passes and `drafts/a/%2e%2e/b` reaches draft `b`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// The longest head looked at; `dart:io` refuses longer ones itself.
const int maxHead = 1 << 20;

const _lf = 10;

enum _State { head, body, chunkSize, chunkData, chunkEnd, trailer, raw }

final RegExp _dots = RegExp(r'^(?:\.|%2e){1,2}$', caseSensitive: false);
final RegExp _dot = RegExp(r'\.|%2e', caseSensitive: false);

final RegExp _slashes = RegExp('^//+');

// A dot segment is encoded twice, so it stays the plain text Python saw.
String _keepDots(String requestLine) {
  final parts = requestLine.split(' ');
  if (parts.length < 2) return requestLine;
  final query = parts[1].indexOf('?');
  final end = query < 0 ? parts[1].length : query;
  final path = parts[1]
      .substring(0, end)
      // As Python's http.server does; `Uri` would read `//api` as a host.
      .replaceFirst(_slashes, '/')
      .split('/')
      .map((s) => _dots.hasMatch(s) ? s.replaceAll(_dot, '%252E') : s)
      .join('/');
  parts[1] = '$path${parts[1].substring(end)}';
  return parts.join(' ');
}

/// Follows one connection's requests and rewrites their heads.
final class HeadScanner {
  _State _state = _State.head;
  // The head, or the chunk framing line, read so far.
  final _held = <int>[];
  var _lineStart = 0;
  var _left = 0;

  /// The bytes to hand on for [data].
  Uint8List add(List<int> data) {
    final out = BytesBuilder();
    var i = 0;
    while (i < data.length) {
      switch (_state) {
        case _State.raw:
          out.add(data.sublist(i));
          i = data.length;
        case _State.body || _State.chunkData:
          final take = min(_left, data.length - i);
          out.add(data.sublist(i, i + take));
          i += take;
          _left -= take;
          if (_left == 0) {
            _state = _state == _State.body ? _State.head : _State.chunkEnd;
          }
        case _State.head:
          final byte = data[i++];
          _held.add(byte);
          if (byte == _lf) {
            final line = _held.length - _lineStart;
            _lineStart = _held.length;
            // An empty line (`\n` or `\r\n`) ends the head.
            if (line <= 2) out.add(_head());
          } else if (_held.length > maxHead) {
            out.add(flush());
            _state = _State.raw;
          }
        case _State.chunkSize || _State.chunkEnd || _State.trailer:
          final byte = data[i++];
          out.addByte(byte);
          if (byte != _lf) {
            if (_held.length <= maxHead) _held.add(byte);
          } else {
            _framing(latin1.decode(_held).trim());
            _held.clear();
          }
      }
    }
    return out.takeBytes();
  }

  /// What is still held back, for a connection that ends mid-head.
  Uint8List flush() {
    final rest = Uint8List.fromList(_held);
    _held.clear();
    _lineStart = 0;
    return rest;
  }

  void _framing(String line) {
    switch (_state) {
      case _State.chunkSize:
        final size = int.tryParse(line.split(';').first.trim(), radix: 16);
        if (size == null || size < 0) {
          _state = _State.raw;
        } else if (size == 0) {
          _state = _State.trailer;
        } else {
          _left = size;
          _state = _State.chunkData;
        }
      case _State.chunkEnd:
        _state = _State.chunkSize;
      case _:
        if (line.isEmpty) _state = _State.head;
    }
  }

  List<int> _head() {
    final lines = latin1.decode(flush()).split('\n');
    final hosts = <String>{};
    var chunked = false;
    var length = 0;
    for (final line in lines.skip(1)) {
      final colon = line.indexOf(':');
      if (colon < 0) continue;
      final name = line.substring(0, colon).trim().toLowerCase();
      final value = line.substring(colon + 1).trim();
      if (name == 'host') hosts.add(value);
      if (name == 'content-length') length = int.tryParse(value) ?? 0;
      if (name == 'transfer-encoding') {
        chunked = value.split(',').last.trim().toLowerCase() == 'chunked';
      }
    }
    if (chunked) {
      _state = _State.chunkSize;
    } else if (length > 0) {
      _left = length;
      _state = _State.body;
    }
    lines[0] = _keepDots(lines[0]);
    // Two different hosts: put one that is never allowed last, where dart:io
    // reads it. `lines` ends with the empty line and what follows its `\n`.
    if (hosts.length > 1) lines.insert(lines.length - 2, 'Host: *\r');
    return latin1.encode(lines.join('\n'));
  }
}

final class _Guarded extends Stream<Uint8List> implements Socket {
  new(this._socket);

  final Socket _socket;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final scanner = HeadScanner();
    void pass(Uint8List bytes, EventSink<Uint8List> sink) {
      if (bytes.isNotEmpty) sink.add(bytes);
    }

    return _socket
        .transform(
          StreamTransformer<Uint8List, Uint8List>.fromHandlers(
            handleData: (data, sink) => pass(scanner.add(data), sink),
            handleDone: (sink) {
              pass(scanner.flush(), sink);
              sink.close();
            },
          ),
        )
        .listen(
          onData,
          onError: onError,
          onDone: onDone,
          cancelOnError: cancelOnError,
        );
  }

  @override
  Encoding get encoding => _socket.encoding;

  @override
  set encoding(Encoding value) => _socket.encoding = value;

  @override
  void add(List<int> data) => _socket.add(data);

  @override
  void write(Object? object) => _socket.write(object);

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _socket.writeAll(objects, separator);

  @override
  void writeln([Object? object = '']) => _socket.writeln(object);

  @override
  void writeCharCode(int charCode) => _socket.writeCharCode(charCode);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _socket.addError(error, stackTrace);

  @override
  Future<dynamic> addStream(Stream<List<int>> stream) =>
      _socket.addStream(stream);

  @override
  Future<dynamic> flush() => _socket.flush();

  @override
  Future<dynamic> close() => _socket.close();

  @override
  Future<dynamic> get done => _socket.done;

  @override
  void destroy() => _socket.destroy();

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);

  @override
  Uint8List getRawOption(RawSocketOption option) =>
      _socket.getRawOption(option);

  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);

  @override
  int get port => _socket.port;

  @override
  int get remotePort => _socket.remotePort;

  @override
  InternetAddress get address => _socket.address;

  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;
}

/// A server socket whose connections go through a [HeadScanner].
final class GuardedServerSocket extends Stream<Socket> implements ServerSocket {
  /// Guards what [_server] accepts.
  new(this._server);

  final ServerSocket _server;

  @override
  StreamSubscription<Socket> listen(
    void Function(Socket)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _server
      .map<Socket>(_Guarded.new)
      .listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  int get port => _server.port;

  @override
  InternetAddress get address => _server.address;

  @override
  Future<ServerSocket> close() => _server.close();
}
