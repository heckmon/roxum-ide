import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_archive/flutter_archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roxum/utils/constants.dart';
import 'package:roxum/utils/functions.dart';

class ExtensionManager {
  final BuildContext context;
  final GlobalKey<ScaffoldMessengerState> messengerKey;
  final Completer<void> _ready = Completer<void>();

  Future<void> _writeChain = Future.value();
  List<ActiveEditor>? activeEditors;
  ActiveEditor? _currentEditor;

  Process? _process;
  bool _isReady = false;
  
  new({
    required this.context,
    required this.messengerKey
  }) {
    _currentEditor = activeEditors?.singleWhere((editor) => editor.isActive);
  }

  Future<void> start() async {
    if(_process != null) {
      messengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text("Failed to start extension server:\nQuick JS already running!")
        )
      );
    }

    final process = await Process.start(
      "$binDir/qjs",
      [
        '-m',
        '$extServerDir/extension_host.js'
      ]
    );

    _process = process;

    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      _onStdoutLine(line);
    });

    process.stderr.listen((data) => debugPrint(utf8.decode(data)));
    
    process.exitCode.then((exitCode) {
      debugPrint('[Roxum] QuickJS exited: $exitCode');

      _isReady = false;
      _process = null;
    });

    await send({
      'type': 'initialize',
      'protocolVersion': 1,
    });

    await _ready.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => throw TimeoutException('Extension runtime did not become ready'),
    );

    _isReady = true;
    debugPrint('[Roxum] Extension runtime is ready');
  }

  Future<void> send(Map<String, dynamic> message) {
    final process = _process;
    if (process == null) {
      debugPrint('[Roxum] send dropped, runtime not running: ${message['type']}');
      return Future.value();
    }

    final bytes = utf8.encode('${jsonEncode(message)}\n');

    _writeChain = _writeChain.then((_) async {
      process.stdin.add(bytes);
      await process.stdin.flush();
    }).catchError((Object e) {
      debugPrint('[Roxum] write failed: $e');
    });

    return _writeChain;
  }

  void _onStdoutLine(String line) {
    if (line.trim().isEmpty) return;

    final Map<String, dynamic> message;
    try {
      message = jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      debugPrint('[Roxum] non-protocol stdout: $line');
      return;
    }

    switch (message['type']) {
      case 'initialized':
        debugPrint('[Roxum] handshake ok');
        break;

      case 'ready':
        debugPrint('[Roxum] ready: ${message['activeExtensions']} extension(s)');
        if (!_ready.isCompleted) _ready.complete();
        break;

      case 'fatal':
        debugPrint('[Roxum] fatal: ${message['error']}');
        if (!_ready.isCompleted) {
          _ready.completeError(StateError(message['error'].toString()));
        }
        break;

      case 'request':
        _handleRequest(message);
        break;

      default:
        debugPrint('[Roxum] unknown message: $line');
    }
  }

  Future<void> _handleRequest(
    Map<String, dynamic> message,
  ) async {
    final id = message['id'];
    final method = message['method']?.toString() ?? '';
    final rawParams = message['params'];
    final params = rawParams is Map
      ? Map<String, dynamic>.from(rawParams)
      : <String, dynamic>{};

    try {
      final result = await _dispatch(method, params);

      await send({
        'type': 'response',
        'id': id,
        'result': result,
      });
    } catch (error) {
      await send({
        'type': 'response',
        'id': id,
        'error': error.toString(),
      });
    }
  }

  void _showMessage(String message, Color backgroundColor) {
    final messenger = messengerKey.currentState;
    if (messenger == null) {
      debugPrint('[Roxum] No ScaffoldMessenger yet, dropped: $message');
      return;
    }

    debugPrint('[Roxum] $message');

    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: backgroundColor,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<dynamic> _dispatch(
    String method,
    Map<String, dynamic> params,
  ) async {
    final api = method.substring(0, method.indexOf('.'));
    final apiMethod = method.substring(method.indexOf('.') + 1);
    switch (api) {
      case 'window':
        switch(apiMethod) {
          case 'showInformationMessage':
            _showMessage(
              params['message']?.toString() ?? '',
              const Color(0xFF323232),
            );
            return null;

          case 'showWarningMessage':
            _showMessage(
              params['message']?.toString() ?? '',
              Colors.orange.shade800,
            );
            return null;

          case 'showErrorMessage':
            _showMessage(
              params['message']?.toString() ?? '',
              Colors.red.shade800,
            );
            return null;
        }

      case 'workspace':
        switch(apiMethod) {

        }

      case 'commands':
        switch(apiMethod) {
          case 'executeCommand':
            throw UnsupportedError(
              'Flutter command execution is not implemented yet: '
              '${params['command']}',
            );
        }

      case 'editor':
        final editor = _currentEditor;
        if (editor == null) {
          throw StateError('No active editor for $method');
        }
        final controller = editor.controller;
        switch(apiMethod) {
          case 'getText': return controller.text;
          case 'setText':
            controller.text = params['text']?.toString() ?? '';
            return null;

          default: throw UnsupportedError('Unknown Roxum API method: $method');
        }
    }
  }

  static Future<void> extractExtension(File zipFile) async{
    try {
      ZipFile.extractToDirectory(
        zipFile: zipFile,
        destinationDir: Directory(extensionDir)
      );
    } catch (e) {
      debugPrint(e.toString());
    }
  }

  Future<void> emitEvent(
    String event,
    dynamic data,
  ) async {
    if (!_isReady) {
      throw StateError(
        'Cannot emit events before the runtime is ready',
      );
    }

    await send({
      'type': 'event',
      'event': event,
      'data': data,
    });
  }

  Future<void> stop() async {
    final process = _process;

    if (process == null) {
      return;
    }

    try {
      await send({
        'type': 'shutdown',
      });

      await process.exitCode.timeout(
        const Duration(seconds: 3),
        onTimeout: () {
          process.kill(ProcessSignal.sigterm);
          return -1;
        },
      );
    } catch (error) {
      debugPrint('[Roxum] Error stopping runtime: $error');
      process.kill(ProcessSignal.sigterm);
    }

    _isReady = false;
    _process = null;
  }

}