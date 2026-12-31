part of 'alpine.dart';

class AlpineLspSession {
  final int channelId;
  final bool captureRaw;

  late final StreamChannel<Uint8List> channel;
  late final StreamChannel<String> jsonChannel;

  final StreamController<Uint8List> _in = StreamController();
  final StreamController<Uint8List> _out = StreamController();
  final StreamController<Uint8List> _rawOut = StreamController.broadcast();
  final StreamController<String> _jsonIn = StreamController<String>();
  final BytesBuilder _rx = BytesBuilder(copy: false);
  final Completer<int?> _exit = Completer<int?>();
  final List<Uint8List> _rawChunks = [];

  Stream<Uint8List> get rawOutput => _rawOut.stream;
  Future<int?> get exitCode => _exit.future;

  AlpineLspSession._(this.channelId, {this.captureRaw = false}) {
    channel = StreamChannel(_in.stream, _out.sink);
    _out.stream.listen((data) {
      final payload = Uint8List(1 + data.length);
      payload[0] = channelId;
      payload.setRange(1, 1 + data.length, data);
      Alpine._send(Alpine._tStdio, 0, payload);
    });

    _in.stream.listen(_onBytes);

    final jsonSink = StreamController<String>();
    jsonSink.stream.listen((json) {
      final body = utf8.encode(json);
      final header = utf8.encode('Content-Length: ${body.length}\r\n\r\n');
      final frame = Uint8List(header.length + body.length);
      frame.setRange(0, header.length, header);
      frame.setRange(header.length, frame.length, body);
      if (!_out.isClosed) _out.add(frame);
    });
    jsonChannel = StreamChannel<String>(_jsonIn.stream, jsonSink.sink);
  }

  Uint8List takeRaw() {
    final b = BytesBuilder(copy: false);
    for (final c in _rawChunks) {
      b.add(c);
    }
    _rawChunks.clear();
    return b.takeBytes();
  }

  void _onBytes(Uint8List chunk) {
    if (!_rawOut.isClosed) _rawOut.add(chunk);
    _rx.add(chunk);
    final all = _rx.takeBytes();
    var off = 0;
    while (true) {
      final headerEnd = _findHeaderEnd(all, off);
      if (headerEnd < 0) break;

      final header = utf8.decode(all.sublist(off, headerEnd), allowMalformed: true);
      final m = RegExp(r'Content-Length:\s*(\d+)', caseSensitive: false).firstMatch(header);
      if (m == null) {
        off = headerEnd + 4;
        continue;
      }
      final len = int.parse(m.group(1)!);
      final bodyStart = headerEnd + 4;
      final bodyEnd = bodyStart + len;
      if (bodyEnd > all.length) break;

      final body = utf8.decode(all.sublist(bodyStart, bodyEnd), allowMalformed: true);
      if (!_jsonIn.isClosed) _jsonIn.add(body);
      off = bodyEnd;
    }
    if (off < all.length) _rx.add(Uint8List.sublistView(all, off));
  }

  static int _findHeaderEnd(List<int> b, int start) {
    for (var i = start; i + 3 < b.length; i++) {
      if (b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10) return i;
    }
    return -1;
  }

  static Future<AlpineLspSession> spawn({
    required List<String> argv,
    required String cwd,
    Map<String, String>? env,
    bool captureRaw = false
  }) async {
    await Alpine.ensureStarted();
    final ready = Alpine._ready;
    if (ready != null) {
      await ready.future.timeout(
        const Duration(seconds: 90),
        onTimeout: () => throw StateError('Alpine did not start within 90 seconds'),
      );
    }

    final ch = Alpine._allocLspChannel();
    final s = AlpineLspSession._(ch, captureRaw: captureRaw);
    Alpine._lspChannels[ch] = s;

    final merged = Alpine._mergedEnv(env);
    final payload = BytesBuilder();
    payload.addByte(ch);
    payload.add(utf8.encode(cwd));
    payload.addByte(0);
    for (final e in merged.entries) {
      payload.add(utf8.encode('${e.key}=${e.value}'));
      payload.addByte(0);
    }
    payload.addByte(0);
    for (final a in argv) {
      payload.add(utf8.encode(a));
      payload.addByte(0);
    }
    payload.addByte(0);

    Alpine._send(Alpine._tSpawn, 0, payload.toBytes());
    return s;
  }

  void dispose() {
    Alpine._lspChannels.remove(channelId);
    if (!_in.isClosed) _in.close();
    if (!_out.isClosed) _out.close();
    if (!_rawOut.isClosed) _rawOut.close(); 

    final frame = Uint8List(1);
    frame[0] = channelId;
    Alpine._send(Alpine._tStdio, 0, frame);

    if (!_exit.isCompleted) _exit.complete(null);
  }
}