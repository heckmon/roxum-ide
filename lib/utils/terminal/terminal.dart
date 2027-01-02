import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dartssh2/dartssh2.dart';
import 'package:flterm/flterm.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:flutter_svg/svg.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roxum/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../bloc/ui_bloc/ui_bloc.dart';
import 'remote_runner.dart';
import '../alpine/alpine.dart';
import '../constants.dart';
import '../functions.dart';
import '../themes.dart';

class EmbeddedTerminal extends StatelessWidget {
  final String projectDir;
  final List<String> args;
  final bool showKeyboardMenu;
  final bool readOnly;

  const EmbeddedTerminal({
    super.key,
    required this.projectDir,
    this.args = const [],
    this.showKeyboardMenu = true,
    this.readOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    return SetupTerminal(
      projectDir: projectDir,
      args: args,
      useScaffold: false,
      showKeyboardMenu: showKeyboardMenu,
      readOnly: readOnly,
    );
  }
}

@immutable
class TerminalSessionMeta {
  final String id, title, dir;
  final DateTime createdAt;
  final bool isRunning, isTermux, isHome, hasUserInput, isBash;
  final int? sshId;

  const TerminalSessionMeta({
    required this.id,
    required this.title,
    required this.dir,
    required this.createdAt,
    required this.isRunning,
    this.sshId,
    this.isTermux = false,
    this.isHome = false,
    this.hasUserInput = false,
    this.isBash = false
  });

  TerminalSessionMeta copyWith({
    String? title,
    bool? isRunning,
    bool? hasUserInput,
    bool? isBash,
  }) {
    return TerminalSessionMeta(
      id: id,
      title: title ?? this.title,
      dir: dir,
      createdAt: createdAt,
      isRunning: isRunning ?? this.isRunning,
      sshId: sshId,
      isTermux: isTermux,
      isHome: isHome,
      isBash: isBash ?? this.isBash,
      hasUserInput: hasUserInput ?? this.hasUserInput,
    );
  }
}

@immutable
abstract class TerminalSessionEvent {}

class CreateTerminalSession extends TerminalSessionEvent {
  final String id, title, dir;
  final bool makeActive, isRunning, isHome, isTermux, isBash;
  final int? sshId;

  CreateTerminalSession({
    required this.id,
    required this.title,
    required this.dir,
    required this.makeActive,
    required this.isRunning,
    this.sshId,
    this.isTermux = false,
    this.isHome = false,
    this.isBash = false
  });
}

class MarkTerminalSessionUsed extends TerminalSessionEvent {
  final String id;
  MarkTerminalSessionUsed(this.id);
}

class SetActiveTerminalSession extends TerminalSessionEvent {
  final String id;
  SetActiveTerminalSession(this.id);
}

class DeleteTerminalSession extends TerminalSessionEvent {
  final String id;
  DeleteTerminalSession(this.id);
}

class UpdateTerminalSessionStatus extends TerminalSessionEvent {
  final String id;
  final bool isRunning;

  UpdateTerminalSessionStatus({required this.id, required this.isRunning});
}

class UpdateTerminalFontSize extends TerminalSessionEvent {
  final double fontSize;

  UpdateTerminalFontSize({required this.fontSize});
}

class TerminalSessionState {
  final List<TerminalSessionMeta> sessions;
  final String? activeSessionId;
  double fontSize;

  TerminalSessionState({
    required this.sessions,
    required this.activeSessionId,
    required this.fontSize
  });

  TerminalSessionState copyWith({
    List<TerminalSessionMeta>? sessions,
    String? activeSessionId,
    double? fontSize,
    bool clearActive = false,
  }) {
    return TerminalSessionState(
      sessions: sessions ?? this.sessions,
      activeSessionId: clearActive
        ? null
        : activeSessionId ?? this.activeSessionId,
      fontSize: fontSize ?? this.fontSize,
    );
  }
}

class TerminalSessionBloc extends Bloc<TerminalSessionEvent, TerminalSessionState> {
  final double initialFontSize;
  TerminalSessionBloc({required this.initialFontSize}) : super(TerminalSessionState(
    sessions: [],
    activeSessionId: null,
    fontSize: initialFontSize,
  )) {
    on<CreateTerminalSession>((event, emit) {
      final newSession = TerminalSessionMeta(
        id: event.id,
        title: event.title,
        dir: event.dir,
        createdAt: DateTime.now(),
        isRunning: event.isRunning,
        sshId: event.sshId,
        isTermux: event.isTermux,
        isHome: event.isHome,
        isBash: event.isBash
      );
      emit(state.copyWith(
        sessions: [newSession, ...state.sessions],
        activeSessionId: event.makeActive ? event.id : state.activeSessionId,
      ));
    });

    on<MarkTerminalSessionUsed>((event, emit) {
      emit(state.copyWith(
        sessions: state.sessions
          .map((s) => s.id == event.id ? s.copyWith(hasUserInput: true) : s)
          .toList(),
      ));
    });

    on<SetActiveTerminalSession>((event, emit) {
      emit(state.copyWith(activeSessionId: event.id));
    });

    on<DeleteTerminalSession>((event, emit) {
      final sessions = state.sessions.where((session) => session.id != event.id).toList();
      if (sessions.isEmpty) {
        emit(state.copyWith(sessions: sessions, clearActive: true));
        return;
      }
      final activeId = state.activeSessionId == event.id
        ? sessions.first.id
        : state.activeSessionId;
      emit(state.copyWith(sessions: sessions, activeSessionId: activeId));
    });

    on<UpdateTerminalSessionStatus>((event, emit) {
      final sessions = state.sessions.map((session) {
        if (session.id == event.id) {
          return session.copyWith(isRunning: event.isRunning);
        }
        return session;
      }).toList();
      emit(state.copyWith(sessions: sessions));
    });

    on<UpdateTerminalFontSize>((event, emit) {
      emit(state.copyWith(fontSize: event.fontSize));
    });
  }
}

class TerminalRuntimeRegistry {
  TerminalRuntimeRegistry._();
  static final TerminalRuntimeRegistry instance = TerminalRuntimeRegistry._();

  final Map<String, TerminalRuntime> _runtimes = {};

  Map<String, TerminalRuntime> get runtimes => _runtimes;

  TerminalRuntime? get(String id) => _runtimes[id];
  bool has(String id) => _runtimes.containsKey(id);
}

class TerminalRuntime {
  final String sessionId, title;
  final TerminalController controller;
  IOSink? umlSink;
  AlpineSession? umlSession;
  int cols = 80, rows = 24;

  Pty? pty;
  SSHSession? sshSession;
  String currentInput = '';

  final List<StreamSubscription<dynamic>> _ioSubs = [];
  bool _disposed = false;

  TerminalRuntime({
    required this.sessionId,
    required this.title,
    required this.controller,
  });

  bool get isUml => umlSession != null;
  bool get isRunning => sshSession != null || pty != null || umlSession != null;
  bool get isDisposed => _disposed;

  void trackIO(StreamSubscription<dynamic> sub) => _ioSubs.add(sub);

  void write(Uint8List data) {
    if (_disposed) return;
    controller.write(data);
  }

  void stopProcess() {
    for (final sub in _ioSubs) {
      sub.cancel();
    }
    _ioSubs.clear();

    sshSession?.kill(SSHSignal.KILL);
    final p = pty;
    if (p != null) {
      try {
        p.kill(ProcessSignal.sigint);
      } catch (_) {}
      try {
        p.kill(ProcessSignal.sigterm);
      } catch (_) {}
      try {
        p.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }
    pty = null;
    sshSession = null;
    umlSink = null;
    umlSession?.close();
    umlSession = null;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    stopProcess();
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  }
}

class SetupTerminal extends StatefulWidget {
  final String projectDir;
  final List<String> args;
  final bool useScaffold, showKeyboardMenu, readOnly;
  final bool isRun, fromHome, nativeBash;
  final int? sshId, termuxId;
  final String? commandToExecuteInSSH, remoteDir, commandToExecuteInAlpine;

  const SetupTerminal({
    super.key,
    required this.projectDir,
    this.args = const [],
    this.useScaffold = true,
    this.showKeyboardMenu = true,
    this.readOnly = false,
    this.isRun = false,
    this.fromHome = false,
    this.nativeBash = false,
    this.sshId,
    this.termuxId,
    this.commandToExecuteInSSH,
    this.commandToExecuteInAlpine,
    this.remoteDir
  });

  @override
  State<SetupTerminal> createState() => _SetupTerminalState();
}

class _SetupTerminalState extends State<SetupTerminal> {
  late final TerminalSessionBloc _sessionBloc;
  late final List<SSHInfo> sshServerList;
  late final SSHPrivateKey? termuxInfo;
  final FocusNode _terminalFocus = FocusNode();
  final ValueNotifier<Offset?> _selectionAnchor = ValueNotifier(null);
  Timer? _contextTimer;
  bool _ctrlActive = false, _altActive = false, _shiftActive = false;
  VoidCallback? _resetModifiers;
  String _sharedPath = '';

  @override
  void initState() {
    super.initState();
    _sessionBloc = context.read<TerminalSessionBloc>();
    sshServerList = context
      .read<SSHServersCubit>()
      .state
      .serverList
      .where((s) => s.isConnected)
      .toList();
    termuxInfo = context.read<TermuxCubit>().state.termInfo;
    _prepareSessions();
  }

  void _prepareSessions() {
    if (widget.isRun) {
      _bootstrapTerminalPage();
      return;
    }

    final discarded = <String>{};
    if (!widget.fromHome) {
      for (final m in _sessionBloc.state.sessions) {
        if (m.isHome && !m.hasUserInput) {
          discarded.add(m.id);
          _discardSession(m.id);
        }
      }
    }

    final sessions = _sessionBloc.state.sessions
        .where((m) => !discarded.contains(m.id))
        .toList();

    _restoreOrReattachAll(sessions);

    final owned = sessions.where((m) => _ownsSession(m) && _matchesBackend(m));
    if (owned.isNotEmpty) {
      _sessionBloc.add(SetActiveTerminalSession(owned.first.id));
    } else {
      _bootstrapTerminalPage();
    }
  }

  bool _ownsSession(TerminalSessionMeta m) {
    if (widget.fromHome) return m.isHome && m.dir == widget.projectDir;
    if (m.isHome) return m.hasUserInput;
    return m.dir == widget.projectDir;
  }

  bool _matchesBackend(TerminalSessionMeta m) {
    if (widget.termuxId != null) return m.isTermux && m.sshId == widget.termuxId;
    if (widget.sshId != null) return !m.isTermux && m.sshId == widget.sshId;
    return m.sshId == null && !m.isTermux && m.isBash == widget.nativeBash;
  }

  @override
  void dispose() {
    _terminalFocus.dispose();
    _selectionAnchor.dispose();
    super.dispose();
  }

  void _reopenKeyboard(BuildContext context) {
    if (widget.readOnly) return;
    if(!(MediaQuery.of(context).viewInsets.bottom > 0) && _terminalFocus.hasFocus) {
      _terminalFocus.unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _terminalFocus.requestFocus();
      });
    }
  }

  void _restoreOrReattachAll(List<TerminalSessionMeta> sessions) {
    for (final meta in sessions) {
      if (TerminalRuntimeRegistry.instance.has(meta.id) && meta.isRunning) {
        _reattachSession(meta.id);
      } else {
        _restoreSession(meta);
      }
    }
  }

  void _discardSession(String id) {
    final runtime = TerminalRuntimeRegistry.instance.runtimes.remove(id);
    runtime?.dispose();
    _sessionBloc.add(DeleteTerminalSession(id));
  }

  void _onModifierChanged(
    bool ctrl,
    bool alt,
    bool shift,
    VoidCallback reset,
  ) {
    _ctrlActive = ctrl;
    _altActive = alt;
    _shiftActive = shift;
    _resetModifiers = reset;
  }

  String _applyModifiers(String input) {
    final armed = _ctrlActive || _altActive || _shiftActive;
    if (!armed || input.runes.length != 1) return input;

    String output = input;
    if (_ctrlActive) {
      final code = input.toUpperCase().codeUnitAt(0);
      if (code >= 0x41 && code <= 0x5A) {
        output = String.fromCharCode(code - 0x40);
      }
    } else if (_altActive) {
      output = '\x1b$input';
    } else if (_shiftActive) {
      output = input.toUpperCase();
    }

    _ctrlActive = false;
    _altActive = false;
    _shiftActive = false;
    _resetModifiers?.call();

    return output;
  }

  void _bindIO(TerminalRuntime rt) {
    rt.controller.onOutput = (bytes) {
      if (widget.readOnly) return;

      final text = utf8.decode(bytes, allowMalformed: true);
      final data = Uint8List.fromList(utf8.encode(_applyModifiers(text)));

      if (!text.startsWith('\x1b') && text.runes.any((r) => r >= 0x20 || r == 0x0d)) {
        final meta = _sessionBloc.state.sessions
          .where((s) => s.id == rt.sessionId)
          .firstOrNull;
        if (meta != null && !meta.hasUserInput) {
          _sessionBloc.add(MarkTerminalSessionUsed(rt.sessionId));
        }
      }

      final pty = rt.pty;
      final ssh = rt.sshSession;
            final uml = rt.umlSession;
      if (pty != null) {
        pty.write(data);
      } else if (ssh != null) {
        ssh.write(data);
      } else if (uml != null) {
        uml.write(data);
      }

    };
    
    rt.controller.onResize = (cols, rows) {
      rt.cols = cols;
      rt.rows = rows;
      rt.pty?.resize(rows, cols);
      rt.sshSession?.resizeTerminal(cols, rows, 0, 0);
      rt.umlSession?.resize(cols, rows);
    };
  }

  Future<void> _bootstrapTerminalPage() async {
    _sharedPath = await NativeChannel.getLibraryPath();
    final workDir = Directory(widget.projectDir);
    if (!workDir.existsSync()) {
      await workDir.create(recursive: true);
    }
    if (!mounted) return;

    final sshId = widget.sshId;
    final termuxId = widget.termuxId;
    await _createSession(
      args: widget.args,
      makeActive: true,
      isTermux: termuxId != null,
      isBash: widget.nativeBash,
      externalServer: sshId != null
        ? sshServerList.singleWhere((s) => s.id == sshId)
        : termuxId != null
          ? termuxInfo
          : null,
    );
  }

  TerminalRuntime? _activeRuntime() {
    final activeId = _sessionBloc.state.activeSessionId;
    if (activeId == null) return null;
    return TerminalRuntimeRegistry.instance.get(activeId);
  }

  String _nextSessionTitle() {
    final count = TerminalRuntimeRegistry.instance.runtimes.length + 1;
    return AppLocalizations.of(context)!.sessionNumber(count);
  }

  Future<void> _createSession({
    List<String> args = const [],
    bool makeActive = true,
    String? title,
    bool showFeedback = false,
    SSHInfo? externalServer,
    bool isTermux = false,
    bool isBash = false,
  }) async {
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final sessionTitle = title ?? _nextSessionTitle();
    final runtime = TerminalRuntime(
      sessionId: id,
      title: sessionTitle,
      controller: TerminalController(),
    );
    TerminalRuntimeRegistry.instance.runtimes[id] = runtime;

    _sessionBloc.add(CreateTerminalSession(
      id: id,
      title: sessionTitle,
      dir: widget.projectDir,
      makeActive: makeActive,
      isRunning: false,
      sshId: externalServer?.id,
      isTermux: isTermux,
      isHome: widget.fromHome,
      isBash: isBash
    ));

    await _startShell(
      runtime,
      args: args,
      externalServer: externalServer,
      isTermux: isTermux,
      isBash: isBash
    );

    if (showFeedback && mounted) {
      final l10n = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.newSessionCreated(sessionTitle)),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _restoreSession(TerminalSessionMeta meta) async {
    final workDir = Directory(widget.projectDir);
    if (!workDir.existsSync()) {
      await workDir.create(recursive: true);
    }
    if (!mounted) return;

    final runtime = TerminalRuntime(
      sessionId: meta.id,
      title: meta.title,
      controller: TerminalController(),
    );

    final registry = TerminalRuntimeRegistry.instance.runtimes;
    final previous = registry[meta.id];
    registry[meta.id] = runtime;
    previous?.dispose();

    SSHInfo? externalServer;
    if (meta.isTermux) {
      externalServer = termuxInfo;
    } else if (meta.sshId != null) {
      externalServer = sshServerList.where((s) => s.id == meta.sshId).firstOrNull;
    }

    await _startShell(
      runtime,
      args: widget.args,
      externalServer: externalServer,
      isTermux: meta.isTermux,
      workDir: meta.dir,
      isBash: meta.isBash
    );
  }

  void _reattachSession(String id) {
    final runtime = TerminalRuntimeRegistry.instance.get(id);
    if (runtime == null) return;
    _bindIO(runtime);
  }

  Future<void> _restartSession(String sessionId) async {
    final runtime = TerminalRuntimeRegistry.instance.get(sessionId);
    if (runtime == null) return;
    final wasUml = runtime.isUml;
    runtime.stopProcess();
    runtime.currentInput = '';
    await _startShell(runtime, isTermux: false, isBash: !wasUml);
  }

  void _terminateSession(String sessionId) {
    final runtime = TerminalRuntimeRegistry.instance.get(sessionId);
    if (runtime == null || !runtime.isRunning) return;
    runtime.stopProcess();
    _sessionBloc.add(UpdateTerminalSessionStatus(id: sessionId, isRunning: false));
  }

  Future<void> _deleteSession(String sessionId) async {
    final registry = TerminalRuntimeRegistry.instance.runtimes;
    if (!registry.containsKey(sessionId)) return;

    final isLastSession = registry.length == 1;
    final runtime = registry.remove(sessionId);
    await runtime?.dispose();
    _sessionBloc.add(DeleteTerminalSession(sessionId));

    if (isLastSession) {
      if (mounted) {
        Navigator.of(context).pop();
        Navigator.of(context).pop();
      }
    }
  }

  Future<void> _ensureBashRc() async {
    try {
      final bashrc = File('$homeDir/.bashrc');
      final aliases = [
        'alias ls="ls --color=auto"',
        'alias ll="ls -ll"',
        'alias la="ls -la"',
      ];
      if (!await bashrc.exists()) {
        await bashrc.create(recursive: true);
        await bashrc.writeAsString('${aliases.join('\n')}\n', flush: true);
        return;
      }

      final existing = await bashrc.readAsString();
      final missing = aliases.where((a) => !existing.contains(a)).toList();
      if (missing.isNotEmpty) {
        await bashrc.writeAsString(
          '${existing.trimRight()}\n${missing.join('\n')}\n',
          flush: true,
        );
      }
    } catch (_) {}
  }

  Future<void> _saveTerminalFontSize(double fontSize) async {
    final configState = context.read<ConfigCubit>().state;
    final currentConfig = Map<String, dynamic>.from(configState.codeForgeConfig);
    currentConfig['terminalFontSize'] = fontSize;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('codeForgeConfig', jsonEncode(currentConfig));
    if (!mounted) return;
    context.read<ConfigCubit>().updateConfig(currentConfig);
  }

  void _onTerminalFontSizeChanged(double fontSize) {
    fontSize = fontSize.clamp(8, 32).toDouble();
    _sessionBloc.add(UpdateTerminalFontSize(fontSize: fontSize));
    _saveTerminalFontSize(fontSize);
  }

  Future<void> _startShell(
    TerminalRuntime runtime, {
    List<String> args = const [],
    SSHInfo? externalServer,
    required bool isTermux,
    required bool isBash,
    String? workDir,
  }) async {

    final registry = TerminalRuntimeRegistry.instance.runtimes;
    final rtController = runtime.controller;
    final cwd = workDir ?? widget.projectDir;

    if (externalServer != null && externalServer.client != null) {
      final startDir = widget.remoteDir ?? (isTermux ? cwd : null);
      final session = await externalServer.client!.shell(
        pty: SSHPtyConfig(width: 80, height: 24),
      );
      runtime.sshSession = session;
      _sessionBloc.add(
        UpdateTerminalSessionStatus(id: runtime.sessionId, isRunning: true),
      );

      rtController.clear();
      _bindIO(runtime);

      if (startDir != null) {
        session.write(utf8.encode('cd ${shellQuote(startDir)}\n'));
      }

      if (widget.commandToExecuteInSSH != null) {
        session.write(utf8.encode('${widget.commandToExecuteInSSH}\n'));
      }

      void pipe(Stream<Uint8List> stream) {
        stream.listen((data) {
          rtController.write(data);
        });
      }

      pipe(session.stdout.cast<Uint8List>());
      pipe(session.stderr.cast<Uint8List>());

      session.done.then((_) {
        if (runtime.isDisposed || !registry.containsKey(runtime.sessionId)) return;
        runtime.sshSession = null;
        rtController.write(Uint8List.fromList(utf8.encode(
          '\r\n\n[Program finished with exit code ${session.exitCode}]',
        )));
        _sessionBloc.add(
          UpdateTerminalSessionStatus(id: runtime.sessionId, isRunning: false),
        );
      });
      return;
    }

    if (isBash) {  
      if (_sharedPath.isEmpty) {
        _sharedPath = await NativeChannel.getLibraryPath();
      }
      await _ensureBashRc();

      final enVars = <String, String>{
        'HOME': homeDir,
        'PS1': ' \x1b[32m\\w \x1b[0m\$ ',
        'PATH': '$binDir:/bin:/usr/bin:/sbin:/usr/sbin',
        'PROMPT_DIRTRIM': '2',
        'ROXUM_SHARED_PATH': _sharedPath,
        'LD_LIBRARY_PATH': '$_sharedPath:$libDir',
        'LD_PRELOAD': '$_sharedPath/libc++_shared.so',
        'PREFIX': appDir,
        'TMPDIR': tempDir,
        'GIT_EXEC_PATH': '$binDir/git-core',
        'GIT_SSL_CAINFO': '$certDir/cacert.pem',
        'CURL_CA_BUNDLE': '$certDir/cacert.pem',
        'SSL_CERT_FILE': '$certDir/cacert.pem',
      };

      final process = Pty.start(
        'sh',
        workingDirectory: cwd,
        environment: enVars,
        rows: 24,
        columns: 80,
        arguments: args,
      );

      runtime.pty = process;
      _sessionBloc.add(
        UpdateTerminalSessionStatus(id: runtime.sessionId, isRunning: true),
      );

      _bindIO(runtime);

      runtime.trackIO(
        process.output.cast<List<int>>().listen((data) => runtime.write(Uint8List.fromList(data))),
      );

      process.exitCode.then((code) {
        if (runtime.isDisposed || !registry.containsKey(runtime.sessionId)) return;
        runtime.pty = null;
        rtController.write(Uint8List.fromList(utf8.encode(
          '\r\n\n[Program finished with exit code $code]',
        )));
        _sessionBloc.add(
          UpdateTerminalSessionStatus(id: runtime.sessionId, isRunning: false),
        );
      });
      return;
    }

    await _startUmlShell(runtime); 
  }

  void sendToPty(String sequence) {
    _activeRuntime()?.controller.sendText(sequence);
  }

  Future<void> _startUmlShell(TerminalRuntime runtime) async {
    final registry = TerminalRuntimeRegistry.instance.runtimes;

    void write(String s) => runtime.controller.write(Uint8List.fromList(utf8.encode(s.replaceAll('\n', '\r\n'))));

    write(_alpineBanner());

    AlpineSession? session;
    try {
      session = await Alpine.openSession(
        cols: runtime.cols,
        rows: runtime.rows,
        command: widget.commandToExecuteInAlpine,
        env: {
          'HOME': '/mnt/roxum/root/home',
          'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:'
            '/mnt/roxum/root/home/.local/bin:/opt/rust/cargo/bin',
          'RUSTUP_HOME': '/opt/rust/rustup',
          'CARGO_HOME': '/opt/rust/cargo',
        },
        cwd: ((){
          String cwd = widget.projectDir;
          final extern = "$externalDir/media/com.roxum";
          if (cwd.contains(extern)) {
            cwd = cwd.replaceFirst(extern, '/mnt/roxum/media');
          } else if(cwd.contains(appDir)) {
            cwd = cwd.replaceFirst(appDir, '/mnt/roxum/root');
          }
          return cwd;
        })()
      );
    } catch (e) {
      write('\n[Failed to start Alpine: $e]\n');
      _sessionBloc.add(UpdateTerminalSessionStatus(
        id: runtime.sessionId, isRunning: false,
      ));
      return;
    }

    debugPrint('[Alpine] attach session=${session.id} runtime=${runtime.sessionId} '
    'active=${_sessionBloc.state.activeSessionId}');

    if (runtime.isDisposed || !registry.containsKey(runtime.sessionId)) {
      session.close();
      return;
    }

    runtime.umlSession = session;
    _sessionBloc.add(UpdateTerminalSessionStatus(
      id: runtime.sessionId, isRunning: true,
    ));
    _bindIO(runtime);

    runtime.trackIO(session.output.listen(
      runtime.write,
      onDone: () {
        if (runtime.isDisposed || !registry.containsKey(runtime.sessionId)) return;
        runtime.umlSession = null;
        session!.exitCode.then((code) {
          write('\n\n[Program finished with exit code ${code ?? '?'}]\n');
        });
        _sessionBloc.add(UpdateTerminalSessionStatus(
          id: runtime.sessionId, isRunning: false,
        ));
      },
    ));
  }

  
  String _alpineBanner() {
    const reset = '\x1b[0m';
    const bold = '\x1b[1m';

    const List<String> colors = [
      '\x1b[38;5;45m',
      '\x1b[38;5;51m',
      '\x1b[38;5;39m',
      '\x1b[38;5;33m',
      '\x1b[38;5;75m',
      '\x1b[38;5;117m',
      '\x1b[38;5;82m',
      '\x1b[38;5;46m',
      '\x1b[38;5;41m',
      '\x1b[38;5;48m',
      '\x1b[38;5;43m',
      '\x1b[38;5;154m',
      '\x1b[38;5;226m',
      '\x1b[38;5;220m',
      '\x1b[38;5;214m',
      '\x1b[38;5;208m',
      '\x1b[38;5;202m',
      '\x1b[38;5;196m',
      '\x1b[38;5;203m',
      '\x1b[38;5;205m',
      '\x1b[38;5;213m',
      '\x1b[38;5;201m',
      '\x1b[38;5;165m',
      '\x1b[38;5;135m',
      '\x1b[38;5;141m',
      '\x1b[38;5;99m', 
      '\x1b[38;5;177m',
      '\x1b[38;5;189m',
      '\x1b[38;5;255m',
      '\x1b[38;5;250m',
      '\x1b[38;5;245m',
    ];

    const white = '\x1b[1;97m';
    const gray = '\x1b[38;5;245m';

    final random = Random();
    final logoColor = colors[random.nextInt(colors.length)];
    final accentColor = colors[random.nextInt(colors.length)];
    final art = asciiArts[random.nextInt(5)];

    return '''
$logoColor$bold$art$reset

$gray  ──────────────────────────────────────────────────$reset

  $accentColor◆$reset $white Alpine Linux 3.20$reset
  $accentColor◆$reset $white Roxum v3.0.0$reset
  $accentColor◆$reset $white Docs$reset $accentColor https://github.com/heckmon/roxum-ide$reset

$gray  ──────────────────────────────────────────────────$reset

  ╻──────────────────────────────────────────────────╻
  ┃💡 Tip: $accentColor/mnt/roxum/media$reset in alpine is             ┃
  ┃ $accentColor/storage/emulated/0/Android/media/com.roxum$reset      ┃
  ┃ in real device.                                  ┃
  ┃                                                  ┃
  ┃💡 Tip: $accentColor/mnt/roxum/root$reset in alpine is              ┃
  ┃  $accentColor/data/data/com.roxum$reset in real device.            ┃
  ╹──────────────────────────────────────────────────╹

$accentColor Build something remarkable.$reset

''';
  }


  TerminalTheme _flutermTheme(double fontSize, String? presetId, String? fontFamily) {
    return terminalThemePresetById(presetId).theme.toTheme(
      fontSize: fontSize,
      fontFamily: fontFamily
    );
  }

  Widget _buildSessionDrawer(TerminalSessionState state, AppTheme appTheme) {
    return Drawer(
      backgroundColor: appTheme.selectScreenDrawerBg,
      surfaceTintColor: Colors.transparent,
      child: Column(
        children: [
          DrawerHeader(
            decoration: BoxDecoration(color: appTheme.editorPageDrawerBg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'Terminal Sessions',
                  style: TextStyle(
                    color: appTheme.selectScreenCardTextColor,
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${state.sessions.length} active tabs',
                  style: TextStyle(
                    color: appTheme.editorPageToolColor,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: state.sessions.length,
              itemBuilder: (context, index) {
                final session = state.sessions[index];
                final isActive = session.id == state.activeSessionId;

                return ListTile(
                  leading: Icon(
                    session.isRunning ? Icons.terminal : Icons.pause_circle,
                    color: session.isRunning
                        ? appTheme.editorPageToolSelectedColor
                        : appTheme.editorPageToolColor,
                  ),
                  title: Text(
                    session.title,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: appTheme.selectScreenCardTextColor),
                  ),
                  subtitle: Text(
                    session.isRunning ? 'Running' : 'Stopped',
                    style: TextStyle(color: appTheme.editorPageToolColor),
                  ),
                  selected: isActive,
                  selectedTileColor: appTheme.editorPageToolSelectedBgColor,
                  onTap: () {
                    _sessionBloc.add(SetActiveTerminalSession(session.id));
                    Navigator.of(context).pop();
                  },
                  trailing: Wrap(
                    spacing: 2,
                    children: [
                      IconButton(
                        tooltip: 'Restart session',
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _restartSession(session.id),
                        icon: Icon(
                          Icons.refresh,
                          size: 18,
                          color: appTheme.editorPageToolColor,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Stop session',
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        onPressed: session.isRunning
                            ? () => _terminateSession(session.id)
                            : null,
                        icon: Icon(
                          Icons.stop_circle_outlined,
                          size: 18,
                          color: session.isRunning
                              ? appTheme.editorPageToolColor
                              : appTheme.editorPageToolColor
                                  .withValues(alpha: 0.45),
                        ),
                      ),
                      IconButton(
                        tooltip: AppLocalizations.of(context)!.delete,
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _deleteSession(session.id),
                        icon: Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: appTheme.editorPageToolColor,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TerminalSessionBloc, TerminalSessionState>(
      builder: (context, state) {
        final activeRuntime = _activeRuntime();
        final appTheme = context.watch<AppThemeCubit>().state.appTheme;
        final configState = context.watch<ConfigCubit>().state;
        final theme = _flutermTheme(
          state.fontSize,
          configState.codeForgeConfig['terminalTheme']?.toString(),
          configState.codeForgeConfig['fontFamily']?.toString(),
        );

        final terminalContent = activeRuntime == null
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (_) {
                          _selectionAnchor.value = null;
                          _reopenKeyboard(context);
                        },
                        onPointerMove: (event) {
                          _contextTimer?.cancel();
                          _contextTimer = Timer(Duration(milliseconds: 300), () {
                            _selectionAnchor.value = event.localPosition;
                          });
                        },
                        child: TerminalView(
                          controller: activeRuntime.controller,
                          theme: theme,
                          focusNode: _terminalFocus,
                          linkSettings: LinkSettings(
                            types: {.osc8, .custom},
                              rules: [
                              .regex(
                                id: 'all',
                                pattern: RegExp(
                                  r'''https?://[^\s<>"']*[^\s<>".,;:!?)\]]''',
                                  caseSensitive: false,
                                ),
                                highlightMode: .always
                              ),
                            ],
                            onActivate: (link) async {
                              final uri = link.uri ?? (link.id == 'all' ? Uri.tryParse(link.text) : null);
                              if (uri == null) return;
                              await launchUrl(uri, mode: LaunchMode.externalApplication);
                            },
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: ListenableBuilder(
                        listenable: _selectionAnchor,
                        builder: (context, _) {
                          final controller = activeRuntime.controller;
                          final anchor = _selectionAnchor.value;
                          final text = controller.selectedText();
                          if (text.isEmpty || anchor == null) {
                            return const SizedBox.shrink();
                          }

                          return CustomSingleChildLayout(
                            delegate: _SelectionMenuLayout(anchor),
                            child: _SelectionMenu(
                              onCopy: () {
                                Clipboard.setData(ClipboardData(text: text));
                                controller.clearSelection();
                                _selectionAnchor.value = null;
                              },
                              onPaste: () async {
                                final data = await Clipboard.getData(Clipboard.kTextPlain);
                                if (data?.text != null) {
                                  controller.paste(data!.text!);
                                }
                                _selectionAnchor.value = null;
                              },
                              onSearch: () => controller.sendText(
                                'grep -r "${text.replaceAll('"', '\\"')}" .\n',
                              ),
                              onClose: () {
                                controller.clearSelection();
                                _selectionAnchor.value = null;
                              },
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.showKeyboardMenu)
                TerminalKeyboardMenu(
                  onSendSequence: sendToPty,
                  onModifierChanged: _onModifierChanged,
                ),
            ],
          );

        final sessionCount = state.sessions.length;
        return Scaffold(
          appBar: AppBar(
            leading: Stack(
              clipBehavior: Clip.none,
              children: [
                Builder(
                  builder: (context) => IconButton(
                    tooltip: 'Open sessions drawer',
                    icon: const Icon(Icons.menu),
                    onPressed: () => Scaffold.of(context).openDrawer(),
                  ),
                ),
                if (sessionCount > 0)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: appTheme.editorPageToolSelectedBgColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      constraints: const BoxConstraints(
                        minWidth: 16,
                        minHeight: 16,
                      ),
                      child: Text(
                        sessionCount > 99 ? '99+' : '$sessionCount',
                        style: TextStyle(
                          color: appTheme.editorPageToolSelectedColor,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
              ],
            ),
            title: Text(
              activeRuntime?.title ?? 'Terminal',
              style: TextStyle(color: appTheme.selectScreenCardTextColor),
            ),
            actions: [
              IconButton(
                onPressed: () => _onTerminalFontSizeChanged(state.fontSize - 1),
                icon: const Icon(Icons.zoom_out),
              ),
              IconButton(
                onPressed: () => _onTerminalFontSizeChanged(state.fontSize + 1),
                icon: const Icon(Icons.zoom_in),
              ),
              IconButton(
                tooltip: 'New session',
                onPressed: () => _createSession(
                  makeActive: true,
                  showFeedback: true,
                ),
                icon: Row(
                  children: [
                    const Icon(Icons.add),
                    if (sshServerList.isNotEmpty || termuxInfo != null)
                      _buildNewSessionMenu(appTheme),
                  ],
                ),
              ),
            ],
          ),
          drawer: _buildSessionDrawer(state, appTheme),
          body: terminalContent,
        );
      },
    );
  }

  Widget _buildNewSessionMenu(AppTheme appTheme) {
    return MenuAnchor(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(appTheme.selectScreenCardsBg),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
      ),
      menuChildren: [
        ...sshServerList.map(
          (server) => MenuItemButton(
            onPressed: () => _createSession(
              makeActive: true,
              showFeedback: true,
              externalServer: server,
            ),
            leadingIcon: Padding(
              padding: const EdgeInsets.only(left: 3),
              child: FaIcon(
                FontAwesomeIcons.server,
                color: appTheme.selectScreenCardTextColor,
                size: 20,
              ),
            ),
            child: Text(
              server.name,
              style: TextStyle(color: appTheme.selectScreenCardTextColor),
            ),
          ),
        ),
        if (termuxInfo != null && termuxInfo!.isConnected)
          MenuItemButton(
            onPressed: () => _createSession(
              makeActive: true,
              showFeedback: true,
              externalServer: termuxInfo,
              isTermux: true,
            ),
            leadingIcon: SvgPicture.asset(
              'assets/icons/Termux.svg',
              height: 20,
              width: 20,
            ),
            child: Text(
              termuxInfo!.name,
              style: TextStyle(color: appTheme.selectScreenCardTextColor),
            ),
          ),
        MenuItemButton(
          onPressed: () => _createSession(
            makeActive: true,
            showFeedback: true,
            isBash: true,
          ),
          leadingIcon: Stack(
            alignment: Alignment.center,
            children: [
              Icon(
                Icons.android,
                color: Colors.green,
              ),
              Positioned(
                bottom: 1,
                right: 0,
                child: Container(
                  height: 13,
                  width: 13,
                  padding: .only(left: 1),
                  decoration: BoxDecoration(
                    color: appTheme.scaffoldBg,
                    borderRadius: .circular(3),
                    border: BoxBorder.all(
                      color: appTheme.selectScreenCardTextColor
                    )
                  ),
                  child: FaIcon(
                    FontAwesomeIcons.terminal,
                    size: 9,
                    color: appTheme.selectScreenCardTextColor
                  ),
                ),
              ),
            ],
          ),
          child: Text(
            'Android terminal',
            style: TextStyle(color: appTheme.selectScreenCardTextColor),
          ),
        ),
      ],
      builder: (context, controller, child) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: InkWell(
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
          child: Icon(
            Icons.arrow_drop_down_rounded,
            color: appTheme.selectScreenCardTextColor,
          ),
        ),
      ),
    );
  }
}

class _SelectionMenu extends StatelessWidget {
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onSearch;
  final VoidCallback onClose;

  const _SelectionMenu({
    required this.onCopy,
    required this.onPaste,
    required this.onSearch,
    required this.onClose,
  });

  static const _dividerColor = Color(0xff454545);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(24),
      color: const Color(0xff2d2d2d),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: _dividerColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _MenuButton(icon: Icons.copy, label: l10n.copy, onTap: onCopy),
            _divider(),
            _MenuButton(icon: Icons.paste, label: l10n.paste, onTap: onPaste),
            _divider(),
            _MenuButton(icon: Icons.search, label: 'Search', onTap: onSearch),
            _divider(),
            _MenuButton(icon: Icons.close, label: '', onTap: onClose),
          ],
        ),
      ),
    );
  }

  Widget _divider() => Container(
    width: 1,
    height: 24,
    color: _dividerColor,
  );
}

class _SelectionMenuLayout extends SingleChildLayoutDelegate {
  final Offset anchor;
  static const _margin = 8.0;
  static const _gap = 12.0;

  _SelectionMenuLayout(this.anchor);

  static double _clamp(double v, double lo, double hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = _clamp(
      anchor.dx - childSize.width / 2,
      _margin,
      size.width - childSize.width - _margin,
    );

    var top = anchor.dy - childSize.height - _gap;
    if (top < _margin) top = anchor.dy + _gap;
    top = _clamp(
      top,
      _margin,
      size.height - childSize.height - _margin,
    );

    return Offset(left, top);
  }

  @override
  bool shouldRelayout(covariant _SelectionMenuLayout oldDelegate) => oldDelegate.anchor != anchor;
}

class _MenuButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _MenuButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = Colors.white.withValues(alpha: 0.9);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: label.isEmpty ? 8 : 12,
          vertical: 8,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: color),
            if (label.isNotEmpty) ...[
              const SizedBox(width: 6),
              Text(label, style: TextStyle(color: color, fontSize: 13)),
            ],
          ],
        ),
      ),
    );
  }
}

class TerminalKeyboardMenu extends StatefulWidget {
  final Function(String) onSendSequence;
  final Function(bool ctrl, bool alt, bool shift, VoidCallback resetCallback)
      onModifierChanged;

  const TerminalKeyboardMenu({
    super.key,
    required this.onSendSequence,
    required this.onModifierChanged,
  });

  @override
  State<TerminalKeyboardMenu> createState() => _TerminalKeyboardMenuState();
}

class _TerminalKeyboardMenuState extends State<TerminalKeyboardMenu> {
  bool isCtrlActive = false;
  bool isAltActive = false;
  bool isShiftActive = false;

  void _resetModifiers() {
    setState(() {
      isCtrlActive = false;
      isAltActive = false;
      isShiftActive = false;
    });
  }

  void _notify() {
    widget.onModifierChanged(
      isCtrlActive,
      isAltActive,
      isShiftActive,
      _resetModifiers,
    );
  }

  void _toggleCtrl() {
    setState(() {
      isCtrlActive = !isCtrlActive;
      if (isCtrlActive) {
        isAltActive = false;
        isShiftActive = false;
      }
    });
    _notify();
  }

  void _toggleAlt() {
    setState(() {
      isAltActive = !isAltActive;
      if (isAltActive) {
        isCtrlActive = false;
        isShiftActive = false;
      }
    });
    _notify();
  }

  void _toggleShift() {
    setState(() {
      isShiftActive = !isShiftActive;
      if (isShiftActive) {
        isCtrlActive = false;
        isAltActive = false;
      }
    });
    _notify();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xff181818),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: _toggleCtrl,
                style: TextButton.styleFrom(
                  foregroundColor: isCtrlActive ? Colors.yellow : Colors.white,
                  backgroundColor: isCtrlActive
                      ? Colors.white.withValues(alpha: 0.2)
                      : Colors.transparent,
                ),
                child: const Text('CTRL'),
              ),
              TextButton(
                onPressed: _toggleAlt,
                style: TextButton.styleFrom(
                  foregroundColor: isAltActive ? Colors.yellow : Colors.white,
                  backgroundColor: isAltActive
                      ? Colors.white.withValues(alpha: 0.2)
                      : Colors.transparent,
                ),
                child: const Text('ALT'),
              ),
              TextButton(
                onPressed: () => widget.onSendSequence('\x1b[H'),
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                child: const Text('HOME'),
              ),
              IconButton(
                onPressed: () => widget.onSendSequence('\x1b[A'),
                color: Colors.white,
                icon: const Icon(Icons.arrow_upward),
              ),
              TextButton(
                onPressed: () => widget.onSendSequence('\x1b[F'),
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                child: const Text('END'),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: () => widget.onSendSequence('\x1b'),
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                child: const Text('ESC'),
              ),
              TextButton(
                onPressed: _toggleShift,
                style: TextButton.styleFrom(
                  foregroundColor: isShiftActive ? Colors.yellow : Colors.white,
                  backgroundColor: isShiftActive
                      ? Colors.white.withValues(alpha: 0.2)
                      : Colors.transparent,
                ),
                child: const Text('SHIFT'),
              ),
              IconButton(
                onPressed: () => widget.onSendSequence('\x1b[D'),
                color: Colors.white,
                icon: const Icon(Icons.arrow_back),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: IconButton(
                  onPressed: () => widget.onSendSequence('\x1b[B'),
                  color: Colors.white,
                  icon: const Icon(Icons.arrow_downward),
                ),
              ),
              IconButton(
                onPressed: () => widget.onSendSequence('\x1b[C'),
                color: Colors.white,
                icon: const Icon(Icons.arrow_forward),
              ),
            ],
          ),
        ],
      ),
    );
  }
}