import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'web_site.dart';

/// The website refused or could not reach a server (its reason, for the
/// owner).
class RelayRefused implements Exception {
  const RelayRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// HomeOps Web (1.7.0): an SSH connection from the browser. Browsers cannot
/// open TCP connections, so the bytes go in a WebSocket to the core on C1,
/// which passes them to the server. SSH itself (keys, host key check,
/// encryption) stays here in the browser: the core sees only ciphertext.
class RelaySocket implements SSHSocket {
  RelaySocket._(this._ch) {
    _ch.stream.listen(
      (m) {
        _got = true;
        if (_in.isClosed) return;
        if (m is Uint8List) {
          _in.add(m);
        } else if (m is List<int>) {
          _in.add(Uint8List.fromList(m));
        } else if (m is String) {
          _in.add(Uint8List.fromList(utf8.encode(m)));
        }
      },
      onDone: () {
        final code = _ch.closeCode;
        // The core's own refusals (4403, 4502, 4503) before any SSH byte.
        if (!_got && code != null && code >= 4000 && !_in.isClosed) {
          _in.addError(RelayRefused(_ch.closeReason?.isNotEmpty == true ? _ch.closeReason! : 'The website closed the connection ($code).'));
        }
        _finish();
      },
      onError: (Object e) {
        if (!_in.isClosed) _in.addError(e);
        _finish();
      },
      cancelOnError: true,
    );
  }

  final WebSocketChannel _ch;
  final _in = StreamController<Uint8List>();
  final _done = Completer<void>();
  bool _got = false;
  late final _OutSink _out = _OutSink(_ch);

  static Future<SSHSocket> connect(WebSite site, String host, int port, Duration timeout) async {
    final ch = site.openSocket(site.relay(host, port));
    try {
      await ch.ready.timeout(timeout);
    } on TimeoutException {
      unawaited(ch.sink.close());
      throw const RelayRefused('The website did not answer in time.');
    } catch (e) {
      throw const RelayRefused('The website refused the connection: you may be signed out. Reload the page.');
    }
    return RelaySocket._(ch);
  }

  void _finish() {
    if (!_in.isClosed) unawaited(_in.close());
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Stream<Uint8List> get stream => _in.stream;

  @override
  StreamSink<List<int>> get sink => _out;

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> close() async {
    await _ch.sink.close();
    _finish();
  }

  @override
  void destroy() {
    unawaited(_ch.sink.close());
    _finish();
  }

  @override
  Future<void> flush() async {}
}

/// SSH writes bytes; the WebSocket sends each piece as a binary message.
class _OutSink implements StreamSink<List<int>> {
  _OutSink(this._ch);
  final WebSocketChannel _ch;

  @override
  void add(List<int> data) => _ch.sink.add(data is Uint8List ? data : Uint8List.fromList(data));

  @override
  void addError(Object error, [StackTrace? stackTrace]) => _ch.sink.addError(error, stackTrace);

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.forEach(add);

  @override
  Future<void> close() => _ch.sink.close();

  @override
  Future<void> get done => _ch.sink.done;
}
