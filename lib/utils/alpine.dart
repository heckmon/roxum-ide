import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../utils/constants.dart';
import '../utils/functions.dart';

class Alpine {
  static Process? _process;
  static Future<Process>? _pending;

  static final _output = StreamController<List<int>>.broadcast();
  static final _exits = StreamController<int>.broadcast();

  static Stream<List<int>> get output => _output.stream;
  static Stream<int> get onExit => _exits.stream;
  static bool get isRunning => _process != null;

  static Future<Process> ensureStarted() {
    final running = _process;
    if (running != null) return Future.value(running);
    return _pending ??= start().whenComplete(() => _pending = null);
  }

  static Future<Process> start() async {
    final running = _process;
    if (running != null) return running;

    await _killLeftoverUml();

    final sharedPath = await NativeChannel.getLibraryPath();

    final process = await Process.start(
      '$sharedPath/liblinux.so',
      [
        'mem=512M',
        'ubd0=$alpineRoot/alpine.ext4',
        'root=/dev/ubda',
        'rw',
        'init=/bin/sh',
        'con=null',
        'seccomp=on',
        'con0=fd:0,fd:1',
        'stub_exe=$sharedPath/libstub_exe.so',
      ],
    );

    _process = process;

    // Guest console lives on stdout. Pass raw bytes to the terminal.
    process.stdout.listen(
      _output.add,
      onError: (e) => debugPrint('[UML] stdout error: $e'),
    );

    // Host-side UML diagnostics go to stderr. Log only.
    process.stderr
      .transform(utf8.decoder)
      .listen((data) => debugPrint('[UML ERROR] $data'));

    process.exitCode.then((code) {
      debugPrint('[UML] Exited with code $code');
      if (identical(_process, process)) _process = null;
      _exits.add(code);
    });

    return process;
  }

  static Future<void> stop() async {
    final process = _process;
    if (process == null) return;

    process.kill(ProcessSignal.sigterm);

    try {
      await process.exitCode.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
    }

    if (identical(_process, process)) _process = null;
  }

  static Future<void> _killLeftoverUml() async {
    try {
      await Process.run('pkill', ['-9', '-f', 'liblinux.so']);
    } catch (_) {}
    await Future.delayed(const Duration(milliseconds: 500));
  }
}