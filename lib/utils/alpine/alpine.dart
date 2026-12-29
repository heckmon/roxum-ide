import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stream_channel/stream_channel.dart';

import '../constants.dart';
import '../functions.dart';

part 'lsp_session.dart';

const _magic = 0xA5;
const _tOpen = 0x4F;
const _tData = 0x44;
const _tResize = 0x52;
const _tClose = 0x58;
const _tPoweroff = 0x50;
const _tStdioEof = 0x45;
const _tSpawnExit= 0x51;

const _initialDiskBytes = 5 << 30;
const _diskWarnRatio = 0.15;
const _diskWarnBytes = 256 << 20;

class DiskUsage {
  const DiskUsage(this.totalBytes, this.freeBytes);
  final int totalBytes, freeBytes;
  double get freeRatio => freeBytes / totalBytes;
}

class AlpineSession {
  final int id;
  final Stream<Uint8List> output;
  final Future<int?> exitCode;

  AlpineSession._(this.id, this.output, this.exitCode);

  void write(Uint8List data) => Alpine._send(_tData, id, data);
  void resize(int cols, int rows) => Alpine._send(_tResize, id, _u16x2(cols, rows));
  void close() => Alpine._closeSession(id);
}

class Alpine {
  static const maxDiskBytes = 16 << 30;
  static const expandStepBytes = 2 << 30;
  static const minHostFreeBytes = 4 << 30;
  static const _tHello = 0x48;
  static const _tSpawn    = 0x53;
  static const _tStdio    = 0x49;
  static const _knownFromGuest = {0x44, 0x58, 0x48, 0x49, 0x45, 0x51};
  static final _sessions = <int, StreamController<Uint8List>>{};
  static final _lspChannels = <int, AlpineLspSession>{};
  static final _rx = BytesBuilder(copy: false);
  static final _diskLow = StreamController<DiskUsage>.broadcast();
  static final Map<String, String> _extensionEnv = {};
  static String? getExtensionEnv(String key) => _extensionEnv[key];
  static Map<String, String> _mergedEnv(Map<String, String>? perCall) => {..._extensionEnv, ...?perCall};
  static Completer<void>? _ready;
  static Process? _process;
  static Future<Process>? _pending;
  static Timer? _diskTimer;

  static Stream<DiskUsage> get diskLow => _diskLow.stream;
  static bool get isRunning => _process != null;

  static void setExtensionEnv(String key, String value) {
    if (key.isEmpty || key.contains('=') || key.contains('\x00')) return;
    if (value.contains('\x00')) return;
    _extensionEnv[key] = value;
  }

  static Future<Process> ensureStarted() {
    final running = _process;
    if (running != null) return Future.value(running);
    return _pending ??= _start().whenComplete(() => _pending = null);
  }

  static Future<void> install() async {
    final alpineFile = File("$alpineRoot/alpine.ext4");
    await alpineFile.create(recursive: true);
    final fileSystem = await rootBundle.load('assets/alpine/alpine.ext4.zip');
    final bytes = fileSystem.buffer.asUint8List(
      fileSystem.offsetInBytes,
      fileSystem.lengthInBytes,
    );
    final outFile = File("$alpineRoot/alpine.ext4");
    final archive = ZipDecoder().decodeBytes(bytes);
    await outFile.writeAsBytes(archive.first.content);
  }

  static final _exitCompleters = <int, Completer<int?>>{};

  static Future<AlpineSession> openSession({
    int cols = 80,
    int rows = 24,
    Map<String, String>? env,
    String? cwd,
    String? command,
  }) async {
    await ensureStarted();
    final ready = _ready;
    if (ready != null) {
      await ready.future.timeout(
        const Duration(seconds: 90),
        onTimeout: () => throw StateError('Alpine did not start within 90 seconds'),
      );
    }

    final merged = _mergedEnv(env);
    final sid = _freeSid();
    final ctrl = StreamController<Uint8List>();
    final completer = Completer<int?>();
    _sessions[sid] = ctrl;
    _exitCompleters[sid] = completer;

    final payload = BytesBuilder();
    payload.add(_u16x2(cols, rows));
    if (merged.isNotEmpty || cwd != null) {
      payload.add(utf8.encode(cwd ?? ''));
      payload.addByte(0);
      if (env != null) {
        for (final e in merged.entries) {
          payload.add(utf8.encode('${e.key}=${e.value}'));
          payload.addByte(0);
        }
      }
      payload.addByte(0);
      if (command != null) {
        payload.add(utf8.encode(command));
        payload.addByte(0);
      }
    }

    _send(_tOpen, sid, payload.toBytes());
    return AlpineSession._(sid, ctrl.stream, completer.future);
  }

  static Future<Map<String, dynamic>> runCommand(
    String command, {
    String? cwd,
    Map<String, String>? env,
    Duration timeout = const Duration(minutes: 5),
  }) async {
    final session = await AlpineLspSession.spawn(
      argv: ['sh', '-c', command],
      cwd: cwd ?? '/mnt/roxum/root/home',
      env: env,
      captureRaw: true,
    );

    int? code = -1;
    try {
      code = await session.exitCode.timeout(timeout);
    } on TimeoutException {
      code = -1;
    }

    await Future.delayed(const Duration(milliseconds: 50));
    final raw = session.takeRaw();
    session.dispose();

    return {
      'exitCode': code,
      'stdout': utf8.decode(raw, allowMalformed: true),
    };
  }

  static Future<void> shutdown({
    Duration grace = const Duration(seconds: 20),
  }) async {
    final p = _process;
    if (p == null) return;
    _closeAllSessions();
    _send(_tPoweroff, 0);
    try {
      await p.exitCode.timeout(grace);
    } on TimeoutException {
      p.kill(ProcessSignal.sigkill);
      await p.exitCode;
    }
    await _killLeftoverNetwork();
  }

  static Future<void> expandDisk(int addBytes) async {
    await shutdown();
    await _extendImage(addBytes);
    await ensureStarted();
    final ready = _ready;
    if (ready != null) {
      await ready.future.timeout(
        const Duration(seconds: 90),
        onTimeout: () => throw StateError('Alpine did not restart within 90s'),
      );
    }
  }

  static Future<DiskUsage> readDiskUsage() async {
    final raf = await File('$alpineRoot/alpine.ext4').open();
    try {
      await raf.setPosition(1024);
      final sb = ByteData.sublistView(Uint8List.fromList(await raf.read(1024)));
      final blockSize = 1024 << sb.getUint32(0x18, Endian.little);
      final blocks = sb.getUint32(0x04, Endian.little);
      final free = sb.getUint32(0x0C, Endian.little);
      return DiskUsage(blocks * blockSize, free * blockSize);
    } finally {
      await raf.close();
    }
  }

  static Future<Process> _start() async {
    final running = _process;
    if (running != null) return running;

    await _killLeftoverNetwork();

    final sharedPath = await NativeChannel.getLibraryPath();
    final umnetPath  = '$sharedPath/libumnet.so';

    final img = File('$alpineRoot/alpine.ext4');
    final size = await img.length();
    if (size < _initialDiskBytes) {
      await _extendImage(_initialDiskBytes - size);
    }

    _rx.takeBytes();
    _ready = Completer<void>();
    _ready!.future.ignore();

    final process = await Process.start(
      umnetPath,
      [
        '--passt', '$sharedPath/libpasst-bionic.so',
        '--addr',  '10.0.2.100',
        '--mask',  '24',
        '--gw',    '10.0.2.2',
        '--dns',   '8.8.8.8',
        '--',
        '$sharedPath/liblinux.so',
        'mem=512M',
        'ubd0=$alpineRoot/alpine.ext4',
        'root=/dev/ubda',
        'rw',
        'init=/sbin/roxum-init',
        'con=null',
        'con0=fd:0,fd:1',
        'seccomp=on',
        'stub_exe=$sharedPath/libstub_exe.so',
        'panic=-1',
      ],
    );

    _process = process;

    process.stdout.listen(
      _onStdout,
      onError: (e) => debugPrint('[UML] stdout error: $e'),
    );
    process.stderr
      .transform(utf8.decoder)
      .listen((d) => debugPrint('[UML ERROR] $d'));

    process.exitCode.then((code) {
      debugPrint('[UML] Exited with code $code');
      _rx.takeBytes();
      final r = _ready;
      _ready = null;
      if (r != null && !r.isCompleted) {
        r.completeError(StateError('Alpine exited during boot'));
      }
      if (identical(_process, process)) _process = null;
      _closeAllSessions();
      _diskTimer?.cancel();
      _diskTimer = null;
      unawaited(_killLeftoverNetwork());
    });

    _diskTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _checkDisk(),
    );
    return process;
  }

  static Future<int> imageFileBytes() async => File('$alpineRoot/alpine.ext4').length();

  static Future<int> hostFreeBytes() async {
    final r = await Process.run('df', ['-k', appDir]);
    final cols = (r.stdout as String).trim().split('\n').last.split(RegExp(r'\s+'));
    return int.parse(cols[3]) * 1024;
  }

  static Future<String?> expansionBlocker() async {
    if (await imageFileBytes() >= maxDiskBytes) {
      return 'The disk is already at the ${maxDiskBytes >> 30} GB limit.';
    }
    if (await hostFreeBytes() < minHostFreeBytes) {
      return 'Less than ${minHostFreeBytes >> 30} GB is free on the device.';
    }
    return null;
  }

  static void _onStdout(List<int> chunk) {
    _rx.add(chunk);
    final b = _rx.takeBytes();
    var off = 0;
    while (b.length - off >= 5) {
      if (b[off] != _magic || !_knownFromGuest.contains(b[off + 1])) {
        off++;
        continue;
      }
      final len = (b[off + 3] << 8) | b[off + 4];
      if (b.length - off < 5 + len) break;
      final type = b[off + 1];
      final sid = b[off + 2];
      final payload = Uint8List.fromList(
        b.sublist(off + 5, off + 5 + len),
      );
      _dispatch(type, sid, payload);
      off += 5 + len;
    }
    if (off < b.length) _rx.add(Uint8List.fromList(b.sublist(off)));
  }

  static void _dispatch(int type, int sid, Uint8List payload) {
    if (type == _tHello) {
      final r = _ready;
      if (r != null && !r.isCompleted) r.complete();
      return;
    }

    if (type == _tStdio) {
      if (payload.isEmpty) return;
      final ch = payload[0];
      final data = Uint8List.sublistView(payload, 1);
      final s = _lspChannels[ch];
      if (s != null) {
        if (s.captureRaw) s._rawChunks.add(data);
        if (!s._in.isClosed) s._in.add(data);
      }
      return;
    }

    if (type == _tStdioEof) {
      if (payload.isEmpty) return;
      final s = _lspChannels[payload[0]];
      if (s != null) {
        if (!s._in.isClosed) s._in.close();
        if (!s._jsonIn.isClosed) s._jsonIn.close();
      }
      return;
    }

    if (type == _tSpawnExit) {
      if (payload.length < 5) return;
      final ch = payload[0];
      final code = ByteData.sublistView(payload).getInt32(1, Endian.big);
      final s = _lspChannels.remove(ch);
      if (s != null) {
        if (!s._in.isClosed) s._in.close();
        if (!s._out.isClosed) s._out.close();
        if (!s._exit.isCompleted) s._exit.complete(code);
      }
      return;
    }

    if (type == _tData) {
      final ctrl = _sessions[sid];
      if (ctrl != null && !ctrl.isClosed) ctrl.add(payload);
    } else if (type == _tClose) {
      int? code;
      if (payload.length >= 4) {
        code = ByteData.sublistView(payload).getInt32(0, Endian.big);
      }
      final completer = _exitCompleters.remove(sid);
      if (completer != null && !completer.isCompleted) completer.complete(code);
      final ctrl = _sessions.remove(sid);
      ctrl?.close();
    }
  }

  static void _send(int type, int sid, [Uint8List? payload]) {
    final p = payload ?? Uint8List(0);
    var off = 0;
    do {
      final n = min(p.length - off, 0xFFFF);
      final frame = Uint8List(5 + n);
      frame[0] = _magic;
      frame[1] = type;
      frame[2] = sid;
      frame[3] = n >> 8;
      frame[4] = n & 0xff;
      frame.setRange(5, 5 + n, p, off);
      _process?.stdin.add(frame);
      off += n;
    } while (off < p.length);
  }

  static void _closeSession(int sid) {
    final ctrl = _sessions.remove(sid);
    if (ctrl == null) return;
    _send(_tClose, sid);
    ctrl.close();
  }

  static void _closeAllLspChannels() {
    for (final s in _lspChannels.values.toList()) {
      if (!s._in.isClosed) s._in.close();
      if (!s._out.isClosed) s._out.close();
      if (!s._exit.isCompleted) s._exit.complete(null);
    }
    _lspChannels.clear();
  }

  static void _closeAllSessions() {
    for (final sid in _sessions.keys.toList()) {
      _closeSession(sid);
    }
    _closeAllLspChannels();
  }

  static int _freeSid() {
    for (var i = 1; i < 256; i++) {
      if (!_sessions.containsKey(i)) return i;
    }
    throw StateError('No free Alpine session slots');
  }

  static int _allocLspChannel() {
    for (var i = 0; i < 64; i++) {
      if (!_lspChannels.containsKey(i)) return i;
    }
    throw StateError('No free LSP channels');
  }

  static Future<void> _checkDisk() async {
    if (_process == null) return;
    try {
      final u = await readDiskUsage();
      if (u.freeRatio < _diskWarnRatio || u.freeBytes < _diskWarnBytes) {
        _diskLow.add(u);
      }
    } catch (e) {
      debugPrint('Disk check failed: $e');
    }
  }

  static Future<void> _extendImage(int addBytes) async {
    final file = File('$alpineRoot/alpine.ext4');
    final raf = await file.open(mode: FileMode.append);
    try {
      final newLength = await raf.length() + addBytes;
      await raf.truncate(newLength);
    } finally {
      await raf.close();
    }
  }

  static Future<void> _killLeftoverNetwork() async {
    try {
      await Process.run('sh', [
        '-c',
        'pkill -9 -f liblinux.so 2>/dev/null; '
        'pkill -9 -f libumnet.so 2>/dev/null; '
        'pkill -9 -f libpasst_bionic.so 2>/dev/null; '
        'pkill -9 -f passt-bionic 2>/dev/null; '
        'true',
      ]);
    } catch (_) {}
    await Future.delayed(const Duration(milliseconds: 300));
  }
}

Uint8List _u16x2(int a, int b) => Uint8List.fromList([a >> 8, a & 0xff, b >> 8, b & 0xff]);