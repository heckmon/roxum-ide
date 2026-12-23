import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:code_forge/code_forge/controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_archive/flutter_archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:roxum/utils/constants.dart';
import 'package:roxum/utils/functions.dart';

class ExtensionManager {
  final GlobalKey<ScaffoldMessengerState> messengerKey;
  final Map<String, int> extensionSubscriptions = {};
  Future<void> Function(String path)? openFileHandler;
  Future<void> Function(String id)? closeEditorHandler;
  bool applyingEdit = false;
  String? _lastActiveId;
  Set<String> _lastOpenIds = {};

  final Completer<void> _ready = Completer<void>();
  Future<void> _writeChain = Future.value();
  List<ActiveEditor>? activeEditors;
  String? currentProjectRoot;

  Process? _process;
  bool _isReady = false;
  
  new({
    required this.messengerKey
  });

  Future<void> start() async {
    messengerKey.currentState?.showSnackBar(
      SnackBar(
        shape: RoundedRectangleBorder(borderRadius: .circular(5)),
        content: Row(
          spacing: 5,
          children: [
            Icon(Icons.info_outline, color: Colors.blue, size: 16.5),
            const Text("Starting extension server..."),
          ],
        )
      )
    );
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

    extensionSubscriptions.clear();

    await send({
      'type': 'initialize',
      'protocolVersion': 1,
      'editors': editorSnapshot(),
      'workspaceFolders': _folders(),
    });

    try {
      await _ready.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => throw TimeoutException('Extension runtime did not become ready'),
      );
    } catch (e) {
      _process?.kill(ProcessSignal.sigterm);
      _process = null;
      rethrow;
    }

    _isReady = true;
    publishEditorState();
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

  List<Map<String, dynamic>> editorSnapshot() {
    final editors = activeEditors ?? const [];
    return [
      for (final e in editors)
        { 
          'id': e.file.path,
          'fileName': e.file.path,
          'languageId': e.languageDetails.name,
          'isActive': e.isActive,
          'lineCount': e.controller.lineCount,
        }
    ];
  }

  void setProject(String? root) {
    final previous = currentProjectRoot;
    if (previous == root) return;
    currentProjectRoot = root;

    if (_isReady) {
      send({
        'type': 'event',
        'event': 'workspace.foldersChanged',
        'data': {'folders': _folders()},
      });
    }

    unawaited(emitEvent('workspace.onDidChangeWorkspaceFolders', {
      'added': root == null ? <Map<String, dynamic>>[] : [_folder(root)],
      'removed': previous == null ? <Map<String, dynamic>>[] : [_folder(previous)],
    }));
  }

  void publishEditorState() {
    final snapshot = editorSnapshot();
    final openIds = {for (final e in snapshot) e['id'] as String};
    final activeId = snapshot.firstWhere(
      (e) => e['isActive'] == true, orElse: () => <String, dynamic>{}
    )['id'] as String?;

    if (_isReady) {
      send({
        'type': 'event',
        'event': 'workspace.editorsChanged',
        'data': {'editors': snapshot},
      });
    }

    for (final id in openIds.difference(_lastOpenIds)) {
      unawaited(emitEvent('workspace.onDidOpenTextDocument', {'id': id}));
    }
    for (final id in _lastOpenIds.difference(openIds)) {
      unawaited(emitEvent('workspace.onDidCloseTextDocument', {'id': id}));
    }
    if (activeId != _lastActiveId) {
      _lastActiveId = activeId;
      unawaited(emitEvent('workspace.onDidChangeActiveTextEditor', {'id': activeId}));
    }
    _lastOpenIds = openIds;
  }

  CodeForgeController ctrlFor(String path) {
    final editor = _editorById(path);
    if (editor == null) throw StateError('Editor not open: $path');
    return editor.controller;
  }

  ActiveEditor? _editorById(String id) {
    for (final e in activeEditors ?? const <ActiveEditor>[]) {
      if (e.file.path == id) return e;
    }
    return null;
  }

  List<Map<String, dynamic>> _folders() {
    final root = currentProjectRoot;
    return root == null ? const [] : [_folder(root)];
  }

  Map<String, dynamic> _folder(String root) => {
    'name': path.basename(root),
    'path': root,
  };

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

  void _showMessage(String message, Color backgroundColor, Icon icon) {
    final messenger = messengerKey.currentState;
    if (messenger == null) {
      debugPrint('[Roxum] No ScaffoldMessenger yet, dropped: $message');
      return;
    }

    debugPrint('[Roxum] $message');

    messenger.showSnackBar(
      SnackBar(
        content: Center(
          child: Row(
            spacing: 8,
            children: [
              icon,
              Text(message, style: TextStyle(
                fontWeight: .w600
              ))
            ],
          ),
        ),
        backgroundColor: backgroundColor,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: .circular(8)
        ),
      ),
    );
  }

  Future<dynamic> _dispatch(String method, Map<String, dynamic> params) {
    final dot = method.indexOf('.');
    if (dot < 0) throw UnsupportedError('Malformed method: $method');

    final api = method.substring(0, dot);
    final name = method.substring(dot + 1);

    switch (api) {
      case 'events':
        return _dispatchEvents(name, params);
      case 'window':
        return _dispatchWindow(name, params);
      case 'editor':
        return _dispatchEditor(name, params);
      case 'workspace':
        return _dispatchWorkspace(name, params);
      case 'env':
        return _dispatchEnv(name, params);
      default:
        throw UnsupportedError('Unknown Roxum API: $method');
    }
  }

  Future<dynamic> _dispatchEvents(String name, Map<String, dynamic> p) async {
    final event = p['event'] as String;
    switch (name) {
      case 'subscribe':
        extensionSubscriptions[event] = (extensionSubscriptions[event] ?? 0) + 1;
        return null;
      case 'unsubscribe':
        final count = (extensionSubscriptions[event] ?? 1) - 1;
        if (count <= 0) {
          extensionSubscriptions.remove(event);
        } else {
          extensionSubscriptions[event] = count;
        }
        return null;
      default:
        throw UnsupportedError('Unknown events method: $name');
    }
  }

  Future<dynamic> _dispatchEnv(String name, Map<String, dynamic> p) async{
    switch (name) {
      case 'getClipboard':
        return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      case 'setClipboard':
        final String? text = p['text'];
        if(text == null) return;
        await Clipboard.setData(ClipboardData(text: text));
        return null;
    }
  }

  Future<dynamic> _dispatchWorkspace(String name, Map<String, dynamic> p) async{
    switch (name) {
      case 'openTextDocument':
        await openFileHandler?.call(p['path'] as String);
        return null;

      case 'closeEditor':
        await closeEditorHandler?.call(p['id'] as String);
        return null;

      case 'getWorkspaceItems':
        if(currentProjectRoot!= null) {
          final items = [];
          final entities = Directory(currentProjectRoot!).listSync();
          for(final entity in entities) {
            if(entity is File) {
              items.add(
                {
                  "type": "file",
                  "name": path.basename(entity.path),
                  "path": entity.path,
                  "size": entity.statSync().size,
                }
              );
            } else if (entity is Directory) {
              items.add(
                {
                  "type": "folder",
                  "name": path.basename(entity.path),
                  "path": entity.path,
                  "size": entity.statSync().size,
                  "filesCount": entity.listSync().length
                }
              );
            }
          }
          return items;
        }
        return null;

        case 'listDirectory':
          final items = [];
          final dirPath = p['path'];
          if(dirPath == null) return null;
          final entities = Directory(dirPath!).listSync();
          for(final entity in entities) {
            if(entity is File) {
              items.add(
                {
                  "type": "file",
                  "name": path.basename(entity.path),
                  "path": entity.path,
                  "size": entity.statSync().size,
                }
              );
            } else if (entity is Directory) {
              items.add(
                {
                  "type": "folder",
                  "name": path.basename(entity.path),
                  "path": entity.path,
                  "size": entity.statSync().size,
                  "filesCount": entity.listSync().length
                }
              );
            }
          }
          return items;
    }

  }

  Future<dynamic> _dispatchWindow(String name, Map<String, dynamic> p) async {
    switch (name) {
      case 'showInformationMessage':
        _showMessage(
          p['message']?.toString() ?? '',
          const Color(0xFF323232),
          Icon(Icons.info_outline, color: Colors.blue)
        );
        return null;

      case 'showWarningMessage':
        _showMessage(
          p['message']?.toString() ?? '',
          Colors.amber.withAlpha(40),
          Icon(Icons.warning_amber_outlined, color: Colors.amber)
        );
        return null;

      case 'showErrorMessage':
        _showMessage(
          p['message']?.toString() ?? '',
          Colors.red.shade800.withAlpha(100),
          Icon(Icons.error_outline, color: Colors.red)
        );
        return null;

      default:
        throw UnsupportedError('Unknown window method: $name');
    }
  }

  Future<dynamic> _dispatchEditor(String name, Map<String, dynamic> p) async {
    final ctrl = ctrlFor(p['editorId'] as String);

    int offset(int line, int ch) => ctrl.getLineStartOffset(line) + ch;

    switch (name) {
      case 'getText': {
        final r = p['range'] as Map?;
        if (r == null) return ctrl.text;
        return ctrl.text.substring(
          offset(r['startLine'] as int, r['startCharacter'] as int),
          offset(r['endLine'] as int, r['endCharacter'] as int),
        );
      }

      case 'setText': {
        final sel = ctrl.selection;
        applyingEdit = true;
        try {
          ctrl.text = p['text'] as String;
          ctrl.setSelectionSilently(sel);
        } finally {
          applyingEdit = false;
        }
        return null;
      }

      case 'lineAt': return ctrl.getLineText(p['line'] as int);

      case 'applyEdits': {
        final edits = (p['edits'] as List).cast<Map>();
        final ranges = [
          for (final e in edits)
            (
              start: offset(e['startLine'] as int, e['startCharacter'] as int),
              end: offset(e['endLine'] as int, e['endCharacter'] as int),
              text: e['text'] as String,
            ),
        ]..sort((a, b) => b.start.compareTo(a.start));

        applyingEdit = true;
        try {
          for (final r in ranges) {
            ctrl.replaceRange(r.start, r.end, r.text);
          }
        } finally {
          applyingEdit = false;
        }
        return null;
      }

      case 'getSelection': {
        final s = ctrl.selection;
        Map<String, int> pos(int off) {
          final line = ctrl.getLineAtOffset(off);
          return {'line': line, 'character': off - ctrl.getLineStartOffset(line)};
        }
        return {'start': pos(s.start), 'end': pos(s.end)};
      }

      case 'setSelection': {
        final s = p['start'] as Map;
        final e = p['end'] as Map;
        ctrl.selection = TextSelection(
          baseOffset: offset(s['line'] as int, s['character'] as int),
          extentOffset: offset(e['line'] as int, e['character'] as int),
        );
        return null;
      }

      case 'revealLine':
        ctrl.scrollToLine(p['line'] as int);
        return null;

      case 'save':
        ctrl.saveFile();
        return null;

      default:
        throw UnsupportedError('Unknown editor method: $name');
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

  bool hasSubscribers(String event) => (extensionSubscriptions[event] ?? 0) > 0;

  Future<void> emitEvent(String event, dynamic data) async {
    if (!hasSubscribers(event)) return;
    if (!_isReady) return;
    await send({'type': 'event', 'event': event, 'data': data});
  }

  Future<void> stop() async {
    extensionSubscriptions.clear();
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

class Extension {
  final int id;
  final String name, description, author, category, repoUrl, website;

  new({
    required this.id,
    required this.name,
    required this.description,
    required this.author,
    required this.category,
    required this.repoUrl,
    required this.website
  });
}