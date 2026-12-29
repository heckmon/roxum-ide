import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:code_forge/code_forge/controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:roxum/utils/constants.dart';
import 'package:roxum/utils/functions.dart';

import '../bloc/ui_bloc/ui_bloc.dart';
import 'alpine/alpine.dart';
import 'languages.dart';

class ExtensionManager {
  static const registeryUrl = "https://github.com/heckmon/roxum-extensions";
  static const registeryJson = "https://raw.githubusercontent.com/heckmon/roxum-extensions/refs/heads/main/extensions.json";
  final GlobalKey<ScaffoldMessengerState> messengerKey;
  final Map<String, int> extensionSubscriptions = {};
  final Map<String, String> _viewerHtml = {}, _extensionEnv = {}, _devDirs = {};
  final ValueNotifier<List<SidebarPanel>> sidebarPanels = ValueNotifier(const []);
  String? viewerHtmlPath(String viewType) => _viewerHtml[viewType];
  Future<void> Function(String path)? openFileHandler;
  Future<void> Function(String id)? closeEditorHandler;
  bool applyingEdit = false;
  List<ActiveEditor>? activeEditors;
  String? currentProjectRoot;
  List<FileContextAction> fileActions = const [];

  Future<void> Function(String viewType, String filePath, String? title, String? iconPath)? webviewOpenHandler;

  final Completer<void> _ready = Completer<void>();
  final Map<String, String> _viewerIcons = {};
  final Map<String, Completer<dynamic>> _pendingCommands = {};
  final Map<String, StreamController<dynamic>> _webviewStreams = {};
  int _commandSeq = 0;
  BuildContext? _context;
  String? _lastActiveId;
  Set<String> _lastOpenIds = {};
  Future<void> _writeChain = Future.value();
  Process? _process;
  bool _isReady = false;

  set context(BuildContext ctx) {
    _context = ctx;
  }
  
  new({
    required this.messengerKey,
  });

  static Future<String?> fetchRegistry() async {
    try {
      final response = await http.get(Uri.parse(registeryJson));
      if(response.statusCode != 200) {
        debugPrint("Request failed with the status code ${response.statusCode}");
        return null;
      }
      return response.body;
    } catch (e) {
      debugPrint("Failed to fetch extension registry: $e");
      return null;
    }
  }

  Future<void> start() async {
    _loadContributions();
    if(_process != null) {
      messengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text("Failed to start extension server:\nTxiki JS already running!")
        )
      );
    }

    final process = await Process.start(
      "$binDir/tjs",
      ['run', '$extServerDir/extension_host.js'],
    );

    _process = process;

    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      _onStdoutLine(line);
    });

    process.stderr.listen((data) => debugPrint(utf8.decode(data)));
    
    process.exitCode.then((exitCode) {
      debugPrint('[Roxum] TxikiJS exited: $exitCode');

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

  List<FileContextAction> actionsFor(File file) {
    final ext = path.extension(file.path).toLowerCase();
    return fileActions.where((a) => a.extensions.contains(ext)).toList();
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

  Future<dynamic> executeCommand(String command, List<dynamic> args) {
    final id = 'c${++_commandSeq}';
    final completer = Completer<dynamic>();
    _pendingCommands[id] = completer;
    send({'type': 'command', 'id': id, 'command': command, 'args': args});
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _pendingCommands.remove(id);
        throw TimeoutException('Command timed out: $command');
      },
    );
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

  Future<void> installDevExtension(String id, List<Map<String, dynamic>> files) async {
    if (!_isReady) throw StateError('Extension runtime is not running');

    final manifestEntry = files.where((f) => f['path'] == 'package.json');
    if (manifestEntry.isEmpty) throw ArgumentError('package.json is missing');
    final manifest = jsonDecode(manifestEntry.first['content'] as String) as Map<String, dynamic>;
    final declaredId = '${manifest['publisher'] ?? 'unknown'}.${manifest['name']}';
    if (declaredId != id) {
      throw ArgumentError('package.json declares $declaredId, but the CLI sent $id');
    }

    final main = manifest['main'] as String?;
    if (main == null || main.isEmpty) throw ArgumentError('package.json has no "main"');
    final version = DateTime.now().millisecondsSinceEpoch;
    final dir = path.join(devExtensionDir, '$id@$version');

    for (final f in files) {
      final rel = f['path'] as String;
      final target = _safeAsset(dir, rel);
      if (target == null) throw ArgumentError('Unsafe path: $rel');
      final content = f['content'] as String;
      final file = File(target);
      await file.parent.create(recursive: true);
      if (f['encoding'] == 'base64') {
        await file.writeAsBytes(base64Decode(content));
      } else {
        await file.writeAsString(content);
      }
    }

    await _hostCall({
      'type': 'hostLoad',
      'extId': id,
      'dir': dir,
      'main': main,
    });

    _devDirs[id] = dir;
    _loadContributions();
    await _pruneDevVersions(id, keep: dir, count: 3);
    debugPrint('[Roxum] dev extension $id loaded from $dir');
  }

  Future<void> unloadDevExtension(String id) async {
    final dir = _devDirs.remove(id);

    if (_isReady) {
      await _hostCall({'type': 'hostUnload', 'extId': id});
    }

    _loadContributions();

    if (dir != null) {
      try {
        await Directory(dir).delete(recursive: true);
      } catch (e) {
        debugPrint('[Roxum] could not delete $dir: $e');
      }
    }
  }

  Future<void> _pruneDevVersions(String id, {required String keep, required int count}) async {
    final root = Directory(devExtensionDir);
    if (!root.existsSync()) return;

    int stamp(Directory d) => int.tryParse(path.basename(d.path).split('@').last) ?? 0;

    final versions = root
      .listSync()
      .whereType<Directory>()
      .where((d) => path.basename(d.path).startsWith('$id@'))
      .toList()
      ..sort((a, b) => stamp(b).compareTo(stamp(a)));

    for (final d in versions.skip(count)) {
      if (d.path == keep) continue;
      try {
        d.deleteSync(recursive: true);
      } catch (_) {}
    }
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

      case 'load':
        debugPrint('[Roxum] loading ${message['path']}');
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
      
      case 'commandResponse':
        final completer = _pendingCommands.remove(message['id'].toString());
        if (completer == null) break;
        if (message['error'] != null) {
          completer.completeError(StateError(message['error'].toString()));
        } else {
          completer.complete(message['result']);
        }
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
    final Map<String, dynamic>? caller = message['caller'];
    final rawParams = message['params'];
    final params = rawParams is Map
      ? Map<String, dynamic>.from(rawParams)
      : <String, dynamic>{};

    try {
      final result = await _dispatch(method, params, caller);
      debugPrint('[Roxum] ← response $id ok');
      await send({
        'type': 'response',
        'id': id,
        'result': result,
      });
    } catch (error) {
      debugPrint('[Roxum] ← response $id error: $error');
      await send({
        'type': 'response',
        'id': id,
        'error': error.toString(),
      });
      debugPrint("[ROXUM EXTENSION ERROR]: $error");
    }
  }

  Future<dynamic> _hostCall(Map<String, dynamic> message, {Duration timeout = const Duration(seconds: 15)}) {
    final id = 'h${++_commandSeq}';
    final completer = Completer<dynamic>();
    _pendingCommands[id] = completer;
    send({...message, 'id': id});
    return completer.future.timeout(timeout, onTimeout: () {
      _pendingCommands.remove(id);
      throw TimeoutException('Host did not answer ${message['type']}');
    });
  }

  void _showMessage(
    String message,
    Color backgroundColor,
    Icon icon,
    {bool isLoading = false, bool isPersisting = false, double? progress}
  ) {
    final messenger = messengerKey.currentState;
    if (messenger == null) {
      debugPrint('[Roxum] No ScaffoldMessenger yet, dropped: $message');
      return;
    }

    final appTheme = _context?.read<AppThemeCubit>().appTheme;

    debugPrint('[Roxum] $message');
    final bg = appTheme?.editorPageDrawerBg ?? Color.fromARGB(255, 49, 49, 49);
    final fg = appTheme?.selectScreenCardTextColor ?? Colors.grey;

    messenger.showSnackBar(
      SnackBar(
        persist: isPersisting,
        backgroundColor: bg,
        behavior: SnackBarBehavior.floating,
        elevation: 4,
        padding: const EdgeInsets.all(0),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        content: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    icon,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        message,
                        style: TextStyle(
                          fontSize: 14,
                          color: fg,
                          fontWeight: FontWeight.w500,
                          height: 1.4,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (isLoading)
                LinearProgressIndicator(
                  minHeight: 3,
                  value: progress == null ? null : progress / 100,
                  backgroundColor: Colors.white.withValues(alpha: 0.12),
                  color: Colors.blue,
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Directory> _contributionDirs() {
    final dirs = <Directory>[];
    final root = Directory(extensionDir);
    if (root.existsSync()) {
      dirs.addAll(root.listSync().whereType<Directory>());
    }
    dirs.addAll(_devDirs.values.map(Directory.new));
    return dirs;
  }

  void _loadContributions() {
    _viewerHtml.clear();
    _viewerIcons.clear();
    final panels = <SidebarPanel>[];

    final actions = <FileContextAction>[];
    for (final dir in _contributionDirs()) {
      final pkg = File(path.join(dir.path, 'package.json'));
      if (!pkg.existsSync()) continue;

      final json = jsonDecode(pkg.readAsStringSync()) as Map<String, dynamic>;
      final publisher = json['publisher'] as String? ?? 'unknown';
      final name = json['name'] as String? ?? '';
      final extensionId = '$publisher.$name';
      final displayName = json['displayName'] as String? ?? name;
      final contributes = json['roxum']?['contributes'] as Map<String, dynamic>? ?? {};

      for (final viewer in (contributes['viewers'] as List? ?? const []).whereType<Map>()) {
        final viewType = viewer['viewType'] as String;
        final icon = _safeAsset(dir.path, viewer['icon'] as String?);
        if (icon != null) _viewerIcons[viewType] = icon;
        final html = _safeAsset(dir.path, viewer['html'] as String?);
        if (html != null) _viewerHtml[viewType] = html;
      }

      for (final entry in (contributes['fileContextMenu'] as List? ?? const []).whereType<Map>()) {
        actions.add(FileContextAction(
          extensionId: '$publisher.$name',
          extensionName: displayName,
          title: entry['title'] as String,
          command: entry['command'] as String,
          iconPath: _safeAsset(dir.path, entry['icon'] as String?),
          extensions: ((entry['when'] as Map?)?['extensions'] as List? ?? const []).cast<String>(),
        ));
      }

      for (final entry in (contributes['sidebarPanels'] as List? ?? const []).whereType<Map>()) {
        final id = entry['id'] as String?;
        final htmlPath = _safeAsset(dir.path, entry['html'] as String?);
        if (id == null || htmlPath == null) {
          debugPrint('[Roxum] $extensionId: sidebar panel needs id and html');
          continue;
        }
        if (panels.any((p) => p.id == id) || _viewerHtml.containsKey(id)) {
          debugPrint('[Roxum] $extensionId: duplicate panel id $id, skipped');
          continue;
        }

        debugPrint('[Roxum] $extensionId: sidebar panel $id -> $htmlPath');
        panels.add(SidebarPanel(
          id: id,
          title: entry['title'] as String? ?? id,
          iconPath: _existingAsset(dir.path, entry['icon'] as String?),
          htmlPath: htmlPath,
          extensionId: extensionId,
        ));
      }
    }
    fileActions = actions;
    sidebarPanels.value = List.unmodifiable(panels);
  }

  String? _existingAsset(String baseDir, String? rel) {
    final abs = _safeAsset(baseDir, rel);
    return abs != null && File(abs).existsSync() ? abs : null;
  }

  Future<dynamic> _dispatch(String method, Map<String, dynamic> params, Map<String, dynamic>? caller) async {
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
      case 'lsp':
        return _dispatchLsp(name, params, caller);
      case 'alpine':
        return _dispatchAlpine(name, params);
      case 'webview':
        return _dispatchWebview(name, params);
      default:
        throw UnsupportedError('Unknown Roxum API: $method');
    }
  }

  Stream<dynamic> webviewOutbound(String key) => _webviewStreams.putIfAbsent(key, () => StreamController.broadcast()).stream;

  void webviewMessageFromPane(String key, String message) {
    unawaited(emitEvent('webview.message', {'key': key, 'message': message}));
  }

  String? _safeAsset(String baseDir, String? rel) {
    if (rel == null || rel.isEmpty) return null;
    final abs = path.normalize(path.join(baseDir, rel));
    return path.isWithin(baseDir, abs) ? abs : null;
  }

  String _inlineAssets(String html, String baseDir) {
    final styleTag = RegExp(
      r'<link\b[^>]*\brel="stylesheet"[^>]*\bhref="([^"]+)"[^>]*>',
      caseSensitive: false,
    );
    final scriptTag = RegExp(
      r'<script\b[^>]*\bsrc="([^"]+)"[^>]*>\s*</script>',
      caseSensitive: false,
    );

    html = html.replaceAllMapped(styleTag, (m) {
      final file = _safeAsset(baseDir, m.group(1));
      if (file == null) return '';
      return '<style>${File(file).readAsStringSync()}</style>';
    });

    html = html.replaceAllMapped(scriptTag, (m) {
      final file = _safeAsset(baseDir, m.group(1));
      if (file == null) return '';
      final source = File(file).readAsStringSync().replaceAll('</script', r'<\/script');
      return '<script>$source</script>';
    });

    return html;
  }
  String _injectCsp(String html) {
    const meta = '<meta http-equiv="Content-Security-Policy" content="'
      "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:;"
      '">';
    return html.contains('<head>')
      ? html.replaceFirst('<head>', '<head>$meta')
      : '$meta$html';
  }

  void closeWebview(String key) {
    _webviewStreams.remove(key)?.close();
    unawaited(emitEvent('webview.disposed', {'key': key}));
  }


Future<void> loadExtensionEnv() async {
  if (!Hive.isBoxOpen('extensionEnv')) {
    await Hive.openBox('extensionEnv');
  }
  final box = Hive.box('extensionEnv');
  for (final k in box.keys) {
    _extensionEnv[k.toString()] = box.get(k).toString();
  }
}

void setExtensionEnv(String key, String value) {
  if (key.isEmpty || key.contains('=') || key.contains('\x00')) return;
  if (value.contains('\x00')) return;
  _extensionEnv[key] = value;
  if (Hive.isBoxOpen('extensionEnv')) {
    Hive.box('extensionEnv').put(key, value);
  }
}

Future<dynamic> _dispatchAlpine(String name, Map<String, dynamic> p) async {
  switch (name) {
    case 'setVariable': {
      final key = p['key'] as String?;
      if (key == null) return null;
      Alpine.setExtensionEnv(key, (p['value'] as String?) ?? '');
      return null;
    }
    case 'getVariable': {
      final key = p['key'] as String?;
      if (key == null) return null;
      return Alpine.getExtensionEnv(key);
    }
    case 'runCommand': {
      final command = p['command'] as String?;
      if (command == null || command.isEmpty) return null;
      return Alpine.runCommand(command);
    }
    default:
      throw UnsupportedError('Unknown alpine method: $name');
  }
}

  Future<dynamic> _dispatchWebview(String name, Map<String, dynamic> p) async {
    switch (name) {
      case 'post':
        _webviewStreams[p['key']]?.add(p['message']);
        return null;
      default:
        throw UnsupportedError('Unknown webview method: $name');
    }
  }

  Future<dynamic> _dispatchLsp(String name, Map<String, dynamic> p, Map<String, dynamic>? caller) async{
    if(caller == null || caller['id'] == null || caller['path'] == null) {
      debugPrint("[LSP] Caller is null");
      return;
    }

    final lspRegisteryBox = Hive.box('extensionRegistery');

    switch (name) {
      case 'register':
        final fileExtensions = (p['fileExtensions'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
        final args = (p['args'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
        final String? command = p['command'];
        final String? install = p['install'];
        final String? uninstall = p['uninstall'];
        final Map<String, String>? env = p['env'];
        if(command == null || install == null || uninstall == null ) return;

        final langs = languages.where(
          (lang) => lang.extensions.any((ext) => fileExtensions.contains(ext))
        ).toList();

        if(langs.isEmpty || fileExtensions.isEmpty) return;

        if(lspRegisteryBox.containsKey(caller['id'])) {
          final extConfig = Map<String, dynamic>.from(lspRegisteryBox.get(caller['id']));
          final cmd = extConfig['command'];
          if(cmd == null) return;
          final savedArgs = (extConfig['args'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
          for (final lang in langs) {
            lang.lspExecutable = cmd;
            lang.args = savedArgs;
          }
          return;
        }

        unawaited((() async{
          final session = await AlpineLspSession.spawn(
            argv: ['sh', '-c', install],
            cwd: '/mnt/roxum/root/home',
              env: {
              'HOME': '/mnt/roxum/root/home',
              'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
                      ':/mnt/roxum/root/home/.local/bin'
                      ':/mnt/roxum/root/home/.cargo/bin',
              
            }
          );
          _showMessage("Installing ${caller['id']}", Colors.blue, Icon(Icons.info_outline, color: Colors.blue), isLoading: true, isPersisting: true);

          try {
            final code = await session.exitCode.timeout(Duration(minutes: 10));
            messengerKey.currentState?.clearSnackBars();
            if (code != 0) {
              _showMessage("Installation command returned an exitcode: $code", Colors.red, Icon(Icons.error_outline, color: Colors.red));
            } else {
              _showMessage("Successfully Installed ${caller['id']}", Colors.blue, Icon(Icons.info_outline, color: Colors.blue));
            }
          } on TimeoutException {
            messengerKey.currentState?.clearSnackBars();
            _showMessage("Installation failed: ${caller['id']}", Colors.red, Icon(Icons.error_outline, color: Colors.red));
          } catch(e) {
            debugPrint("Failed to install LSP server: $e");
          } finally {
            session.dispose();
          }

          await lspRegisteryBox.put(caller['id'], {
            "path": caller['path'],
            "command": command,
            "args": args,
            "install": install,
            "uninstall": uninstall,
            "env": env
          });

          for (final lang in langs) {
            lang.lspExecutable = command;
            lang.args = args;
          }
        })());

        return {'id': caller['id']};

      case 'unregister':
        // TODO: RUN SAME ON UNINSTALL
        final raw = lspRegisteryBox.get(caller['id']);
        if (raw == null) return;
        final cfg = Map<String, dynamic>.from(raw);
        final command = cfg['command'] as String?;
        final uninstall = cfg['uninstall'] as String?;
        
        for (final lang in languages) {
          if (lang.lspExecutable == command) {
            lang.lspExecutable = null;
            lang.args = const [];
          }
        }

        if(uninstall == null) return;

        unawaited((() async {
          lspRegisteryBox.delete(caller['id']);
          final session = await AlpineLspSession.spawn(
            argv: ['sh', '-c', uninstall],
            cwd: '/mnt/roxum/root/home',
            env: {
              'HOME': '/mnt/roxum/root/home',
              'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
                      ':/mnt/roxum/root/home/.local/bin'
                      ':/mnt/roxum/root/home/.cargo/bin',
              
            }
          );
          messengerKey.currentState?.clearSnackBars();
          _showMessage("Uninstalling ${caller['id']}", Colors.blue, Icon(Icons.info_outline, color: Colors.blue), isLoading: true, isPersisting: true);

          try {
            final code = await session.exitCode.timeout(Duration(minutes: 10));
            messengerKey.currentState?.clearSnackBars();
            if (code != 0) {
              _showMessage("Failed to uninstall ${caller['id']}: $code", Colors.red, Icon(Icons.error_outline, color: Colors.red));
            } else {
              _showMessage("Uninstalled ${caller['id']}", Colors.blue, Icon(Icons.info_outline, color: Colors.blue));
            }
          } on TimeoutException {
            messengerKey.currentState?.clearSnackBars();
            _showMessage("Failed to uninstall ${caller['id']}", Colors.red, Icon(Icons.error_outline, color: Colors.red));
          } catch(e) {
            debugPrint("Failed to uninstall LSP server: $e");
          } finally {
            session.dispose();
          }
        })());
        
        return {'id': caller['id']};
      default:
        throw UnsupportedError('Unknown events method: $name');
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
      case 'readTextFile':
        final filePath = p['path'] as String;
        final root = currentProjectRoot;
        if (root == null || !path.isWithin(root, filePath)) {
          throw StateError('Path is outside the workspace: $filePath');
        }
        final file = File(filePath);
        if (await file.length() > 20 * 1024 * 1024) {
          throw StateError('File is too large to preview (over 20 MB)');
        }
        return file.readAsString();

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
      default:
        throw UnsupportedError('Unknown workspace method: $name');
    }
  }

  Future<dynamic> _dispatchWindow(String name, Map<String, dynamic> p) async {
    switch (name) {
      case 'showInformationMessage':
        _showMessage(
          p['message']?.toString() ?? '',
          const Color(0xFF323232),
          Icon(Icons.info_outline, color: Colors.blue),
          isPersisting: p['persisting'] ?? false
        );
        return null;

      case 'showWarningMessage':
        _showMessage(
          p['message']?.toString() ?? '',
          Colors.amber.withAlpha(40),
          Icon(Icons.warning_amber_outlined, color: Colors.amber),
          isPersisting: p['persisting'] ?? false
        );
        return null;

      case 'showErrorMessage':
        _showMessage(
          p['message']?.toString() ?? '',
          Colors.red.shade800.withAlpha(100),
          Icon(Icons.error_outline, color: Colors.red),
          isPersisting: p['persisting'] ?? false
        );
        return null;

      case 'showLoadingMessage':
        _showMessage(
          p['message']?.toString() ?? '',
          const Color(0xFF323232),
          Icon(Icons.info_outline, color: Colors.blue),
          isLoading: true,
          isPersisting: true,
          progress: p['progress']
        );
        return null;

      case 'openWebview':
        await webviewOpenHandler?.call(
          p['viewType'] as String,
          p['filePath'] as String,
          p['title'] as String?,
          _viewerIcons[p['viewType'] as String],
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

  bool hasSubscribers(String event) => (extensionSubscriptions[event] ?? 0) > 0;

  Future<String> loadBundledHtml(String htmlPath) async {
    final html = await File(htmlPath).readAsString();
    return _injectCsp(_inlineAssets(html, path.dirname(htmlPath)));
  }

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

class SidebarPanel {
  final String id;
  final String title;
  final String? iconPath;
  final String htmlPath;
  final String extensionId;
  const SidebarPanel({
    required this.id,
    required this.title,
    required this.iconPath,
    required this.htmlPath,
    required this.extensionId,
  });
}

class FileContextAction {
  final String extensionId;
  final String extensionName;
  final String title;
  final String command;
  final String? iconPath;
  final List<String> extensions;

  const FileContextAction({
    required this.extensionId,
    required this.extensionName,
    required this.title,
    required this.command,
    this.iconPath,
    required this.extensions,
  });
}

class Extension {
  final String id;
  final String name, description, author, category, repoUrl, website;
  final bool isActive;

  new({
    required this.id,
    required this.name,
    required this.description,
    required this.author,
    required this.category,
    required this.repoUrl,
    required this.website,
    this.isActive = false
  });

  Future<String> install(String name) async {
    //TODO: Installation, call hive open box also
    final path = "$extensionDir/name";
    final hiveBox = Hive.box('extensionBox');
    await hiveBox.put(id, path);
    return id;
  }

  Future<void> uninstall(String id) async {
    //TODO: check the lspRegistery and run uninstall command
  }
}

// TODO add more
enum ExtenstionType {
  editorTheme,
  iconTheme,
  languageServer,
}