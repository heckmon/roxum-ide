import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:code_forge/code_forge/controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:roxum/utils/constants.dart';
import 'package:roxum/utils/functions.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../bloc/ui_bloc/ui_bloc.dart';
import 'alpine/alpine.dart';
import 'dev_bridge.dart';
import 'languages.dart';

class ExtensionManager {
  static final messengerKey = GlobalKey<ScaffoldMessengerState>();
  static const _installBoxName = 'installedExtensions';
  static const _alpineHome = '/mnt/roxum/root/home';
  static const _alpinePath =
    '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
    ':/mnt/roxum/root/home/.local/bin:/mnt/roxum/root/home/.cargo/bin';

  static BuildContext? _context;
  static ExtensionManager? _instance;
  final Map<String, Future<void>> _lspInstalls = {};
  final Map<String, int> extensionSubscriptions = {};
  final Map<String, String> _viewerHtml = {}, _extensionEnv = {}, _devDirs = {};
  final Map<String, ValueNotifier<List<String>>> _installLogs = {};
  final Set<String> _lspUninstalling = {};
  final ValueNotifier<List<SidebarPanel>> sidebarPanels = ValueNotifier(const []);
  final ValueNotifier<List<LlmProviderContribution>> llmProviders = ValueNotifier(const []);
  final ValueNotifier<Set<String>> installedIds = ValueNotifier(const {}),  busyIds = ValueNotifier(const {});
  final ValueNotifier<Map<String, String>> installedCommits = ValueNotifier(const {});
  final Map<String, String> _viewerIcons = {};
  final Map<String, Completer<dynamic>> _pendingCommands = {};
  final Map<String, StreamController<dynamic>> _webviewStreams = {};
  final Completer<void> _ready = Completer<void>();
  late final devBridge = DevBridge(
    onInstall: installDevExtension,
    onUnload: unloadDevExtension,
    onDisconnected: unloadAllDevExtensions,
  );
  String? viewerHtmlPath(String viewType) => _viewerHtml[viewType];
  Future<void> Function(String path)? openFileHandler;
  Future<void> Function(String id)? closeEditorHandler;
  bool applyingEdit = false;
  List<ActiveEditor>? activeEditors;
  String? currentProjectRoot;
  List<FileContextAction> fileActions = const [];
  Map<String, String> get _lspEnv => {'HOME': _alpineHome, 'PATH': _alpinePath};
  Future<void> Function(String viewType, String filePath, String? title, String? iconPath)? webviewOpenHandler;
  int _commandSeq = 0;
  String? _lastActiveId;
  Set<String> _lastOpenIds = {};
  Future<void> _writeChain = Future.value();
  Process? _process;
  bool _isReady = false;
  ValueNotifier<List<String>> installLogFor(String id) {
    return _installLogs.putIfAbsent(id, () => ValueNotifier(const []));
  }

  static ExtensionManager get instance {
    final i = _instance;
    if (i == null) {
      throw StateError('ExtensionManager.instance accessed before construction');
    }
    return i;
  }

  new() {
    _instance = this;
  }

  set context(BuildContext ctx) {
    _context = ctx;
  }
  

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

  static Future<String?> fetchReadme(Extension ext) async {
    try {
      final pkgUrl = ext.jsonUrl;
      final dir = pkgUrl.substring(0, pkgUrl.lastIndexOf('/'));
      const candidates = ['README.md', 'readme.md', 'Readme.md', 'README.MD'];
      for (final name in candidates) {
        try {
          final res = await http.get(Uri.parse('$dir/$name'))
              .timeout(const Duration(seconds: 15));
          if (res.statusCode == 200 && res.body.trim().isNotEmpty) {
            return res.body;
          }
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[Roxum] readme fetch failed: $e');
    }
    return null;
  }

  static Future<Map<String, dynamic>?> fetchManifest(Extension ext) async {
  try {
    final res = await http
      .get(Uri.parse(ext.jsonUrl))
      .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      debugPrint('[Roxum] manifest fetch HTTP ${res.statusCode}');
      return null;
    }
    final data = jsonDecode(res.body);
    return data is Map<String, dynamic> ? data : null;
  } catch (e) {
    debugPrint('[Roxum] manifest fetch failed: $e');
    return null;
  }
}

  static const List<String> requiredManifestFields = [
    'displayName',
    'name',
    'version',
    'main',
  ];

  static String? validateManifest(Map<String, dynamic>? manifest) {
    if (manifest == null) {
      return 'could not fetch package.json';
    }
    final missing = requiredManifestFields
      .where((f) {
        final v = manifest[f];
        return v == null || v.toString().trim().isEmpty;
      })
      .toList();
    if (missing.isNotEmpty) {
      return 'package.json is missing: ${missing.join(', ')}';
    }
    return null;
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

    await _refreshInstalledIds();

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

  Future<Box<dynamic>> _openInstallBox() async {
    if (!Hive.isBoxOpen(_installBoxName)) {
      await Hive.openBox(_installBoxName);
    }
    return Hive.box(_installBoxName);
  }

  Future<void> _refreshInstalledIds() async {
    final box = await _openInstallBox();
    installedIds.value = box.keys.map((k) => k.toString()).toSet();
    installedCommits.value = {
      for (final k in box.keys) 
        k.toString(): ((box.get(k) as Map?)?['commit'] as String?) ?? '',
    };
  }

  bool hasUpdate(Extension ext) {
    final installed = installedCommits.value[ext.id];
    return installed != null && installed.isNotEmpty && installed != ext.latestCommit;
  }

  static String shortCommit(String commit) => commit.length > 7 ? commit.substring(0, 7) : commit;

  void _setBusy(String id, bool on) {
    final next = {...busyIds.value};
    if (on) {
      next.add(id);
    } else {
      next.remove(id);
    }
    busyIds.value = next;
  }

  Future<Map<String, List<int>>> _downloadExtension(Extension ext) async {
    final url = '${ext.repoUrl.replaceFirst('github.com', 'codeload.github.com')}/tar.gz/${ext.latestCommit}';
    final response = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) {
      throw StateError('download failed (HTTP ${response.statusCode})');
    }

    final tarBytes = GZipDecoder().decodeBytes(response.bodyBytes);
    final archive = TarDecoder().decodeBytes(tarBytes);

    final sub = ext.subPath.replaceAll(RegExp(r'^/+|/+$'), '');
    final prefix = sub.isEmpty ? '' : '$sub/';

    final files = <String, List<int>>{};
    for (final entry in archive.files) {
      if (!entry.isFile) continue;

      final parts = entry.name.split('/');
      if (parts.length < 2) continue;
      final rel = parts.sublist(1).join('/');

      if (!rel.startsWith(prefix)) continue;
      final inside = rel.substring(prefix.length);
      if (inside.isEmpty || inside.split('/').contains('..')) continue;

      files[inside] = entry.content as List<int>;
    }
    return files;
  }

  Future<void> installExtension(Extension ext) async {
    if (!_isReady) throw StateError('Extension runtime is not running');

    final id = ext.id;
    _setBusy(id, true);
    String? stagedDir;
    var loaded = false;
    try {
      final files = await _downloadExtension(ext);
      final manifestBytes = files['package.json'];
      if (manifestBytes == null) {
        throw StateError('package.json not found in ${ext.subPath}');
      }
      final manifest = jsonDecode(utf8.decode(manifestBytes)) as Map<String, dynamic>;

      if (manifest['name'] != ext.name) {
        throw StateError(
          'package.json name "${manifest['name']}" does not match registry name "${ext.name}"',
        );
      }

      final main = manifest['main'] as String?;
      if (main != null && !files.containsKey(main)) {
        throw StateError('"main" is set to $main, but the package does not contain it');
      }

      final box = await _openInstallBox();
      final previous = box.get(id) as Map?;
      if (previous != null) {
        await _hostCall({'type': 'hostUnload', 'extId': id});
        final oldDir = previous['dir'] as String?;
        if (oldDir != null && Directory(oldDir).existsSync()) {
          Directory(oldDir).deleteSync(recursive: true);
        }
      }

      final dir = path.join(extensionDir, '$id@${ext.latestCommit}');
      stagedDir = dir;
      if (Directory(dir).existsSync()) Directory(dir).deleteSync(recursive: true);

      for (final entry in files.entries) {
        final target = _safeAsset(dir, entry.key);
        if (target == null) throw ArgumentError('Unsafe path in package: ${entry.key}');
        final file = File(target);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(entry.value);
      }

      if (main != null) {
        await _hostCall({'type': 'hostLoad', 'extId': id, 'dir': dir, 'main': main});
      }
      loaded = main != null;

      final lspInstall = _lspInstalls.remove(id);
      if (lspInstall != null) await lspInstall;

      await box.put(id, {
        'id': id,
        'name': ext.name,
        'author': ext.author,
        'commit': ext.latestCommit,
        'dir': dir,
        'main': main,
        'installedAt': DateTime.now().toIso8601String(),
      });

      await _refreshInstalledIds();
      _loadContributions();
      debugPrint('[Roxum] installed $id@${ext.latestCommit}');
    } catch (e) {
      _lspInstalls.remove(id);
      if (loaded && _isReady) {
        try {
          await _hostCall({'type': 'hostUnload', 'extId': id});
        } catch (_) {}
      }
      if (stagedDir != null) {
        final d = Directory(stagedDir);
        if (d.existsSync()) d.deleteSync(recursive: true);
      }
      rethrow;
    } finally {
      _setBusy(id, false);
    }
  }

  Future<void> uninstallExtension(String id) async {
    _setBusy(id, true);
    try {
      final box = await _openInstallBox();
      final entry = box.get(id) as Map?;

      if (_isReady) {
        await _hostCall({'type': 'hostUnload', 'extId': id});
      }

      await _unregisterLsp(id);

      final dir = entry?['dir'] as String?;
      if (dir != null && Directory(dir).existsSync()) {
        Directory(dir).deleteSync(recursive: true);
      }

      await box.delete(id);
      final referenced = <String>[];
      for (final p in llmProviders.value.where((p) => p.extensionId == id)) {
        final prefs = await SharedPreferences.getInstance();
        final aiConfig = jsonDecode(prefs.getString('aiConfig') ?? '{}') as Map;
        aiConfig.forEach((modelId, cfg) {
          if ((cfg as Map)['provider'] == p.displayName) {
            referenced.add(modelId.toString());
          }
        });
      }
      if (referenced.isNotEmpty) {
        showWarningMessage(
          "Uninstalled $id — ${referenced.length} saved model(s) now point at a missing provider",
        );
      }
      await _refreshInstalledIds();
      _loadContributions();
      debugPrint('[Roxum] uninstalled $id');
    } finally {
      _setBusy(id, false);
    }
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

    if (main != null) {
      await _hostCall({'type': 'hostLoad', 'extId': id, 'dir': dir, 'main': main});
    }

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

    if (dir != null) {
      await _restoreInstalled(id);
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

  Future<void> unloadAllDevExtensions() async {
    for (final id in _devDirs.keys.toList()) {
      try {
        await unloadDevExtension(id);
      } catch (e) {
        debugPrint('[Roxum] failed to unload dev extension $id: $e');
      }
    }
  }

  Future<void> _restoreInstalled(String id) async {
    final box = await _openInstallBox();
    final entry = box.get(id) as Map?;
    final dir = entry?['dir'] as String?;
    final main = entry?['main'] as String?;
    if (dir == null || !Directory(dir).existsSync()) return;
    if (main == null) return;
    await _hostCall({'type': 'hostLoad', 'extId': id, 'dir': dir, 'main': main});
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

  Future<void> _installLspServer({
    required String extId,
    required String command,
    required String install,
    required String uninstall,
    required List<String> args,
    required Map<String, String>? env,
    required List<LanguageSpec> langs,
  }) async {
    final bin = command.trim().split(RegExp(r'\s+')).first;
    final log = installLogFor(extId);
    log.value = [];

    final session = await AlpineLspSession.spawn(
      argv: ['sh', '-c', '$install 2>&1'],
      cwd: _alpineHome,
      env: _lspEnv,
    );

    final logSub = _captureLogs(session, log);

    try {
      final code = await session.exitCode.timeout(const Duration(minutes: 10));
      if (code != 0) {
        throw StateError('LSP install exited with code $code');
      }
    } on TimeoutException {
      throw StateError('LSP install timed out after 10 minutes');
    } finally {
      await logSub.cancel();
      session.dispose();
    }

    final check = await Alpine.runCommand(
      'command -v $bin',
      cwd: _alpineHome,
      env: _lspEnv,
      timeout: const Duration(seconds: 30),
    );
    if (check['exitCode'] != 0) {
      throw StateError('"$bin" is not on PATH after install');
    }

    final box = Hive.box('extensionRegistery');
    await box.put(extId, {
      'command': command,
      'args': args,
      'install': install,
      'uninstall': uninstall,
      'env': env,
    });

    for (final lang in langs) {
      lang.lspExecutable = command;
      lang.args = args;
    }
    debugPrint('[Roxum] LSP $bin ready for $extId');
  }

  Future<void> _unregisterLsp(String extensionId) async {
    if (_lspUninstalling.contains(extensionId)) return;
    _lspUninstalling.add(extensionId);

    try {
      final lspRegisteryBox = Hive.box('extensionRegistery');
      final raw = lspRegisteryBox.get(extensionId);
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

      await lspRegisteryBox.delete(extensionId);

      if (uninstall == null || uninstall.trim().isEmpty) return;

      await _runLspUninstallCommand(extensionId, uninstall);
    } finally {
      _lspUninstalling.remove(extensionId);
    }
  }

  Future<void> _runLspUninstallCommand(String extensionId, String uninstall) async {
    final log = installLogFor(extensionId);
    log.value = [];
    final session = await AlpineLspSession.spawn(
      argv: ['sh', '-c', '$uninstall 2>&1'],
      cwd: '/mnt/roxum/root/home',
      env: {
        'HOME': '/mnt/roxum/root/home',
        'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
                ':/mnt/roxum/root/home/.local/bin'
                ':/mnt/roxum/root/home/.cargo/bin',
      },
    );

    final logSub = _captureLogs(session, log);

    showMessage(
      "Uninstalling $extensionId",
      Icon(Icons.info_outline, color: Colors.blue),
      isLoading: true,
      isPersisting: true,
    );

    try {
      final code = await session.exitCode.timeout(const Duration(minutes: 10));
      messengerKey.currentState?.clearSnackBars();
      if (code != 0) {
        showErrorMessage("Failed to uninstall $extensionId: $code");
      } else {
        showInfoMessage("Uninstalled $extensionId");
      }
    } on TimeoutException {
      messengerKey.currentState?.clearSnackBars();
      showErrorMessage("Failed to uninstall $extensionId");
    } catch (e) {
      debugPrint("Failed to uninstall LSP server: $e");
    } finally {
      await logSub.cancel();
      session.dispose();
    }
  }

  StreamSubscription<Uint8List> _captureLogs(
    AlpineLspSession session,
    ValueNotifier<List<String>> log,
  ) {
    var buf = '';
    final ansi = RegExp(r'\x1B\[[0-9;]*[A-Za-z]');

    return session.rawOutput.listen((bytes) {
      final text = utf8.decode(bytes, allowMalformed: true);
      buf += text.replaceAll(ansi, '').replaceAll('\r', '\n');
      final parts = buf.split('\n');
      buf = parts.removeLast();
      final lines = parts.where((l) => l.trim().isNotEmpty).toList();
      if (lines.isEmpty) return;
      log.value = [...log.value, ...lines];
    });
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

  static void showInfoMessage(String message) {
    showMessage(message, Icon(Icons.info_outline, color: Colors.blue));
  }

  static void showWarningMessage(String message) {
    showMessage(message, Icon(Icons.warning_amber, color: Colors.amber));
  }

  static void showErrorMessage(String message) {
    showMessage(message, Icon(Icons.error_outline_rounded, color: Colors.red.shade700));
  }

  static void showMessage(
    String message,
    Icon icon,
    {bool isLoading = false, bool isPersisting = false, double? progress}
  ) {
    final messenger = messengerKey.currentState;
    if (messenger == null) {
      debugPrint('[Roxum] No ScaffoldMessenger yet, dropped: $message');
      return;
    }

    messenger.clearSnackBars();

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

  LlmProviderContribution? resolveLlmProvider(String displayName) {
    for (final p in llmProviders.value) {
      if (p.displayName == displayName) return p;
    }
    return null;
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
    final providers = <LlmProviderContribution>[];

    final actions = <FileContextAction>[];
    for (final dir in _contributionDirs()) {
      final pkg = File(path.join(dir.path, 'package.json'));
      if (!pkg.existsSync()) continue;

      final json = jsonDecode(pkg.readAsStringSync()) as Map<String, dynamic>;
      final name = json['name'] as String? ?? '';
      final displayName = json['displayName'] as String? ?? name;
      final contributes = json['roxum']?['contributes'] as Map<String, dynamic>? ?? {};
      final base = path.basename(dir.path);
      final atIndex = base.lastIndexOf('@');
      if (atIndex <= 0) {
        debugPrint('[Roxum] unexpected extension directory name: $base');
        continue;
      }
      final extensionId = base.substring(0, atIndex);

      for (final viewer in (contributes['viewers'] as List? ?? const []).whereType<Map>()) {
        final viewType = viewer['viewType'] as String;
        final icon = _safeAsset(dir.path, viewer['icon'] as String?);
        if (icon != null) _viewerIcons[viewType] = icon;
        final html = _safeAsset(dir.path, viewer['html'] as String?);
        if (html != null) _viewerHtml[viewType] = html;
      }

      for (final entry in (contributes['fileContextMenu'] as List? ?? const []).whereType<Map>()) {
        actions.add(FileContextAction(
          extensionId: extensionId,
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

        panels.add(SidebarPanel(
          id: id,
          title: entry['title'] as String? ?? id,
          iconPath: _existingAsset(dir.path, entry['icon'] as String?),
          htmlPath: htmlPath,
          extensionId: extensionId,
        ));
      }

      for (final raw in (contributes['llmProviders'] as List? ?? const []).whereType<Map>()) {
        final id = raw['id']?.toString();
        final displayName = raw['displayName']?.toString();
        final baseUrl = raw['baseUrl']?.toString();
        if (id == null || displayName == null || baseUrl == null) {
          debugPrint('[Roxum] $extensionId: llmProvider missing id/displayName/baseUrl');
          continue;
        }

        final uri = Uri.tryParse(baseUrl);
        if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
          debugPrint('[Roxum] $extensionId: llmProvider "$id" invalid baseUrl');
          continue;
        }
        final isLocal = uri.host == 'localhost' || uri.host == '127.0.0.1';
        if (uri.scheme != 'https' && !isLocal) {
          debugPrint('[Roxum] $extensionId: llmProvider "$id" must use https');
          continue;
        }

        if (providers.any((p) => p.displayName == displayName)) {
          debugPrint('[Roxum] $extensionId: duplicate llmProvider "$displayName" skipped');
          continue;
        }

        providers.add(LlmProviderContribution(
          id: id,
          extensionId: extensionId,
          displayName: displayName,
          type: raw['type']?.toString() ?? 'openai-compatible',
          baseUrl: baseUrl,
          defaultModel: raw['defaultModel']?.toString(),
          requiresApiKey: raw['requiresApiKey'] != false,
          apiKeyLabel: raw['apiKeyLabel']?.toString() ?? 'API Key',
          vendor: raw['vendor']?.toString(),
          homepage: raw['homepage']?.toString(),
          iconPath: _existingAsset(dir.path, raw['icon']?.toString()),
        ));
      }
    }
    fileActions = actions;
    sidebarPanels.value = List.unmodifiable(panels);
    llmProviders.value = List.unmodifiable(providers);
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

    switch (name) {
      case 'register': {
        final extId = caller['id'] as String;
        final fileExtensions = (p['fileExtensions'] as List? ?? const [])
          .map((e) => e.toString())
          .toList();
        final args = (p['args'] as List? ?? const []).map((e) => e.toString()).toList();
        final command = p['command'] as String?;
        final install = p['install'] as String?;
        final uninstall = p['uninstall'] as String?;
        final env = (p['env'] as Map?) ?.map((k, v) => MapEntry(k.toString(), v.toString()));

        if (command == null || install == null || uninstall == null) {
          throw StateError('lsp.register needs command, install and uninstall');
        }

        final langs = languages.where((l) => l.extensions.any(fileExtensions.contains)).toList();
        if (langs.isEmpty) {
          throw StateError('no built-in language matches $fileExtensions');
        }

        final pending = _installLspServer(
          extId: extId,
          command: command,
          install: install,
          uninstall: uninstall,
          args: args,
          env: env,
          langs: langs,
        );
        _lspInstalls[extId] = pending;

        pending.catchError((Object e) {
          debugPrint('[Roxum] LSP install for $extId failed: $e');
        });
        return {'id': extId};
      }

      case 'unregister':
        await _unregisterLsp(caller['id'] as String);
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
        showMessage(
          p['message']?.toString() ?? '',
          Icon(Icons.info_outline, color: Colors.blue),
          isPersisting: p['persisting'] ?? false
        );
        return null;

      case 'showWarningMessage':
        showMessage(
          p['message']?.toString() ?? '',
          Icon(Icons.warning_amber_outlined, color: Colors.amber),
          isPersisting: p['persisting'] ?? false
        );
        return null;

      case 'showErrorMessage':
        showMessage(
          p['message']?.toString() ?? '',
          Icon(Icons.error_outline, color: Colors.red),
          isPersisting: p['persisting'] ?? false
        );
        return null;

      case 'showLoadingMessage':
        showMessage(
          p['message']?.toString() ?? '',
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

class LlmProviderContribution {
  final String id;
  final String extensionId;
  final String displayName;
  final String type;
  final String baseUrl;
  final String? defaultModel;
  final bool requiresApiKey;
  final String? apiKeyLabel;
  final String? vendor;
  final String? homepage;
  final String? iconPath;

  const LlmProviderContribution({
    required this.id,
    required this.extensionId,
    required this.displayName,
    required this.type,
    required this.baseUrl,
    this.defaultModel,
    this.requiresApiKey = true,
    this.apiKeyLabel,
    this.vendor,
    this.homepage,
    this.iconPath,
  });

  String get key => '$extensionId:$id';
  bool get isVerifiedExtension => false;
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
  final String id, name, description, author, latestCommit, jsonUrl;
  final String repoUrl, repoOwner, repoName, subPath;
  final String? icon;
  final ExtensionCategory category;

  const Extension({
    required this.id,
    required this.name,
    required this.description,
    required this.author,
    required this.latestCommit,
    required this.jsonUrl,
    required this.repoUrl,
    required this.repoOwner,
    required this.repoName,
    required this.subPath,
    required this.category,
    this.icon,
  });

  factory Extension.fromJson(Map<String, dynamic> json) {
    final name = json['name'] as String;
    final author = json['author'] as String;
    final repoUrl = json['repo'] as String;
    final segments = Uri.parse(repoUrl).pathSegments;

    return Extension(
      id: '$author.$name',
      name: name,
      description: json['description'] as String? ?? '',
      author: author,
      latestCommit: json['commit'] as String,
      jsonUrl: json['package_json'] as String,
      repoUrl: repoUrl,
      repoOwner: segments[0],
      repoName: segments[1].replaceAll(RegExp(r'\.git$'), ''),
      subPath: json['path'] as String? ?? '',
      category: _categoryResolver(json['category'] as String?),
      icon: json['icon'] as String?,
    );
  }

  static List<Extension> fromJsonList(List<Map<String, dynamic>> jsonList) =>
      jsonList.map(Extension.fromJson).toList();

  static ExtensionCategory _categoryResolver(String? category) {
    switch (category) {
      case 'lsp': return ExtensionCategory.lsp;
      case 'theme': return ExtensionCategory.theme;
      case 'iconTheme': return ExtensionCategory.iconTheme;
      case 'terminal': return ExtensionCategory.terminal;
      default: return ExtensionCategory.utils;
    }
  }
}

enum ExtensionCategory {
  theme,
  iconTheme,
  lsp,
  terminal,
  utils
}