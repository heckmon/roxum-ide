import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';
import 'package:bloc/bloc.dart';
import 'package:code_forge/code_forge.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:llama_flutter_android/llama_flutter_android.dart';
import 'package:roxum/utils/extension_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:roxum/utils/constants.dart';
import '../../utils/ai.dart';
import '../../utils/agentic_tool_catalog.dart';
import '../../utils/alpine/alpine.dart';
import '../../utils/copilot/copilot_auth.dart';
import '../../utils/copilot/copilot_chat.dart';
import '../../utils/copilot/copilot_lsp.dart';
import '../../utils/functions.dart';
import '../../utils/languages.dart';
import '../../utils/themes.dart';

part 'ui_event.dart';
part 'ui_state.dart';

class StackCubit extends Cubit<StackState> {
  StackCubit() : super(const StackState(stackIndex: 0));

  void updateIndex(int index) {
    emit(StackState(stackIndex: index));
  }
}

class ConfigCubit extends Cubit<ConfigState>{
  final Map<String, dynamic> codeForgeConfig;
  Timer? _updateTimer;

  ConfigCubit(this.codeForgeConfig) : super(ConfigState(codeForgeConfig: codeForgeConfig));

  void updateConfig(Map<String, dynamic> newConfig) {
    emit(state.copyWith(codeForgeConfig: newConfig));
    _updateTimer?.cancel();
    _updateTimer = Timer(const Duration(milliseconds: 550), () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('codeForgeConfig', jsonEncode(newConfig));
    });
  }
}

class MenuSearchCubit extends Cubit<MenuSearchState>{
  MenuSearchCubit():super(const MenuSearchState([]));

  void updateSearch(List<LanguageSpec> searchedLang) {
    emit(MenuSearchState(searchedLang));
  }
}

class FindWordBloc extends Bloc<FindWord, FindWordState>{
  FindWordBloc():super(
    const FindWordState(
      word: '',
      matchCase: false,
      matchWholeWord: false,
      isRegex: false
    )
  ){
    on<FindWord>((event, emit)=>emit(
      FindWordState(
        word: event.word,
        matchCase: event.matchCase,
        matchWholeWord: event.matchWholeWord,
        isRegex: event.isRegex
      )
    ));
  }
}

class WebViewBloc extends Bloc<UiEvent, WebViewState>{
  WebViewBloc():super(const WebViewState(isMobile: true,isConsole: true)){
    on<SetViewPort>((event, emit)=>emit(state.copyWith(isMobile: event.isMobile)));
    on<EnableConsole>((event, emit)=>emit(state.copyWith(isConsole: event.isConsole)));
  }
}

class ApiBloc extends Bloc<RestEvent, ApiState>{
  ApiBloc():super(const ApiState(method: "GET",data: null, url: null, params: {}, headers: {}, body: {})){
    on<ApiEvent>((event, emit)=>emit(state.copyWith(method: event.method)));
    on<GetParams>((event, emit)=>emit(state.copyWith(params: event.params)));
    on<GetHeaders>((event, emit)=>emit(state.copyWith(headers: event.headers)));
    on<GetBody>((event, emit)=>emit(state.copyWith(body: event.body)));
    on<GetUrl>((event, emit)=>emit(state.copyWith(url: event.url)));
    on<GotApiData>((event, emit)=>emit(state.copyWith(data: event.data)));
  }
}

class FolderCubit extends Cubit<FolderState> {
  FolderCubit() : super(FolderState({}));

  void toggleFolder(String dirPath) {
    final currentState = state.folderStates;
    final isUnfolded = currentState[dirPath] ?? false;
    final nextUnfolded = !isUnfolded;
    emit(
      state.copyWith(
        folderStates: {...currentState, dirPath: nextUnfolded},
        lastUnfoldedFolderPath: nextUnfolded
            ? dirPath
            : state.lastUnfoldedFolderPath,
      ),
    );
  }

  void setAllFoldersExpanded(List<String> dirPaths, bool expanded) {
    final currentState = state.folderStates;
    final newStates = Map<String, bool>.from(currentState);
    for (final path in dirPaths) {
      newStates[path] = expanded;
    }
    emit(
      state.copyWith(
        folderStates: newStates,
        clearLastUnfoldedFolderPath: !expanded,
      ),
    );
  }
}

class RecentCubit extends Cubit<RecentState>{
  new(super.initialState);

  Future<void> addRecentItems(List<dynamic> newItems) async{
    final prefs = await SharedPreferences.getInstance();
    emit(RecentState(recent: newItems));
    prefs.setString('recent', jsonEncode(newItems));
  }
  
}

class AppThemeCubit extends Cubit<AppThemeState>{
  final AppTheme appTheme;
  new(this.appTheme):super(AppThemeState(appTheme: appTheme));

  Future<void> changeAppTheme(AppTheme newTheme) async{
    emit(AppThemeState(appTheme: newTheme));
    final prefs = await SharedPreferences.getInstance();
    prefs.setString('savedAppTheme', newTheme.text);
  }
}

class ExtensionCubit extends Cubit<ExtensionManagerState> {
  new(super.state);
}

class EditorSessionBloc extends Bloc<EditorSessionEvent, EditorSessionState> {
  static const _storageKey = 'editorSessions';
  static const _debounce = Duration(milliseconds: 400);
  Timer? _timer;

  EditorSessionBloc() : super(const EditorSessionState()) {
    on<SessionLoad>(_onLoad);
    on<SessionSnapshotChanged>(_onSnapshot);
    on<SessionFlush>((event, emit) => _persist());
  }

  Future<void> _onLoad(SessionLoad e, Emitter<EditorSessionState> emit) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    final decoded =
        raw == null ? <String, dynamic>{} : jsonDecode(raw) as Map<String, dynamic>;
    final sessions = decoded.map(
      (root, list) => MapEntry(
        root,
        (list as List)
          .map((j) => TabDescriptor.fromJson(j as Map<String, dynamic>))
          .toList(),
      ),
    );
    emit(state.copyWith(loaded: true, sessions: sessions));
  }

  void _onSnapshot(SessionSnapshotChanged e, Emitter<EditorSessionState> emit) {
    emit(state.copyWith(sessions: {...state.sessions, e.rootDir: e.tabs}));
    _timer?.cancel();
    _timer = Timer(_debounce, _persist);
  }

  Future<void> _persist() async {
    _timer?.cancel();
    if (!state.loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final data = state.sessions.map(
      (root, tabs) => MapEntry(root, tabs.map((t) => t.toJson()).toList()),
    );
    await prefs.setString(_storageKey, jsonEncode(data));
  }

  @override
  Future<void> close() async {
    await _persist();
    return super.close();
  }
}

class ActiveEditorBloc extends Bloc<EditorEvent, ActiveEditorState>{
  final String rootDir;
  final ExtensionManager extManager;
  final Map<String, dynamic> config;
  static final Map<String, LspConfig?> _globalLspConfigs = {};
  static final Map<String, Future<LspConfig?>> _lspStartupFutures = {};
  static final Map<String, AlpineLspSession> _lspSessions = {}; 
  final Map<String, LspConfig?> _lspConfigs = _globalLspConfigs;
  final Set<CodeForgeController> _watched = {};
  final Map<CodeForgeController, VoidCallback> _listenerMap = {};
  final EditorSessionBloc sessionBloc;
  final bool persistSession;
  bool _sessionReady = false;
  Map<String, LspConfig?> get sharedLspConfigs => _lspConfigs;

  new(
    this.rootDir,
    this.config,
    this.extManager,
    this.sessionBloc,
    {this.persistSession = false}
    ) : super(ActiveEditorState([])){
    extManager.currentProjectRoot = rootDir;
    extManager.closeEditorHandler = (id) async => add(CloseEditorById(id));
    extManager.openFileHandler = (path) async => add(OpenFileByPath(path));
    extManager.webviewOpenHandler = (viewType, filePath, title, iconPath) async {
      if (!path.isWithin(rootDir, filePath)) return;
      add(OpenWebviewTab(
        viewType: viewType,
        filePath: filePath,
        title: title,
        iconPath: iconPath,
      ));
    };

    on<ActiveEditorEvent>((event, emit) => emit(ActiveEditorState(event.activeEditors)));
    on<CloseEditorById>(_onCloseFile);
    on<OpenFileByPath>(_onOpenFile);
    on<OpenWebviewTab>(_onOpenWebview);
    on<OpenRecentActiveEditor>(_onRestore);
    on<CloseActiveEditor>((event, emit) async {
      if (persistSession && _sessionReady) sessionBloc.add(SessionFlush());
      final prefs = await SharedPreferences.getInstance();
      final projState = state.activeEditors.map((editor) => editor.toJsonMap()).toList();
      final data = jsonDecode(prefs.getString("projects") ?? "{}") as Map<String, dynamic>;
      data[rootDir] = projState;
      await prefs.setString("projects", jsonEncode(data));
    });
  }

  ActiveEditor? get currentEditor {
    final editors = state.activeEditors;
    for (final e in editors) {
      if (e.isActive) return e;
    }
    return null;
  }

  static String buildLspCacheKey({
    required String workspacePath,
    required String languageId,
  }) {
    final canonicalWorkspace = Directory(workspacePath).absolute.path;
    return '${canonicalWorkspace.toLowerCase()}::${languageId.toLowerCase()}';
  }

  Future<LspConfig?> getOrStartSharedLspConfig({
    required String languageId,
    required String ext,
    required String? executable,
    required List<String> args,
    LspClientCapabilities? capabilities,
  }) async {
    if (!isLspServerAvailable(ext: ext, executable: executable, args: args)) {
      return null;
    }

    final key = buildLspCacheKey(
      workspacePath: rootDir,
      languageId: languageId,
    );

    final existing = _lspConfigs[key];
    if (existing != null) {
      return existing;
    }

    final pending = _lspStartupFutures[key];
    if (pending != null) {
      return pending;
    }

    final startup = startLspServer(
      ext: ext,
      executable: executable,
      args: args,
      workspacePath: rootDir,
      langId: languageId,
      capabilities: capabilities,
      onSessionCreated: (session) {
        _lspSessions[key] = session;
      },
    ).then((config) {
      _lspConfigs[key] = config;
      return config;
    }).whenComplete(() {
      _lspStartupFutures.remove(key);
    });

    _lspStartupFutures[key] = startup;
    return startup;
  }

  @override
  void onChange(Change<ActiveEditorState> change) {
    super.onChange(change);
    final editors = change.nextState.activeEditors;
    extManager.activeEditors = editors;
    _watchEditors(editors);
    extManager.publishEditorState();

    if (persistSession && _sessionReady) {
      sessionBloc.add(SessionSnapshotChanged(
        rootDir,
        [
          for (final e in editors) if (e.customTitle?.contains('(Working Tree)') != true) _descriptorFor(e),
        ],
      ));
    }
  }

  @override
  Future<void> close() async {
    for (final c in _watched) {
      c.removeListener(_listenerMap[c]!);
    }
    _watched.clear();

    final prefix = '${Directory(rootDir).absolute.path.toLowerCase()}::';
    final keys = _lspConfigs.keys.where((k) => k.startsWith(prefix)).toList();

    for (final k in keys) {
      final config = _lspConfigs.remove(k);
      final session = _lspSessions.remove(k);

      if (config != null) {
        try { await config.shutdown().timeout(const Duration(seconds: 5)); }
        catch (_) {}
        try { await config.exitServer().timeout(const Duration(seconds: 2)); }
        catch (_) {}
      }

      if (session != null) {
        try {
          await session.exitCode.timeout(const Duration(seconds: 3));
        } on TimeoutException {
          debugPrint('[LSP] $k did not exit gracefully; forcing stdin close');
          session.dispose();
        }
      }
    }

    return super.close();
  }

  TabDescriptor _descriptorFor(ActiveEditor e) {
    final isWebview = e.kind == EditorKind.webview;
    return TabDescriptor(
      kind: isWebview ? EditorKind.webview : EditorKind.text,
      filePath: e.file.path,
      viewType: e.viewType,
      title: e.customTitle,
      iconPath: e.iconPath,
      languageName: e.languageDetails.name,
      isActive: e.isActive,
      unsavedText: (isWebview || e.controller.readOnly) ? null : e.controller.text,
      hscroll: e.hscroll.hasClients ? e.hscroll.offset : 0,
      vscroll: e.vscroll.hasClients ? e.vscroll.offset : 0,
    );
  }


  void _onOpenWebview(OpenWebviewTab e, Emitter<ActiveEditorState> emit) {
    final current = List<ActiveEditor>.from(state.activeEditors);
    for (final editor in current) {
      editor.isActive = false;
    }
    final i = current.indexWhere((x) =>
        x.kind == EditorKind.webview &&
        x.viewType == e.viewType &&
        x.file.path == e.filePath);

    if (i >= 0) {
      current[i].isActive = true;
    } else {
      current.add(ActiveEditor.webview(
        viewType: e.viewType,
        file: File(e.filePath),
        customTitle: e.title,
        iconPath: e.iconPath,
      ));
    }
    emit(ActiveEditorState(current));
  }

  Future<void> _onRestore(OpenRecentActiveEditor event, Emitter<ActiveEditorState> emit) async {
    if (!sessionBloc.state.loaded) {
      await sessionBloc.stream.firstWhere((s) => s.loaded);
    }

    final editors = <ActiveEditor>[];
    for (final tab in sessionBloc.state.tabsFor(rootDir)) {
      if (tab.kind == EditorKind.webview) {
        editors.add(ActiveEditor.webview(
          viewType: tab.viewType!,
          file: File(tab.filePath),
          customTitle: tab.title,
          iconPath: tab.iconPath,
          isActive: tab.isActive,
        ));
        continue;
      }

      final lang = languages.firstWhere(
        (l) => l.name == tab.languageName,
        orElse: () => languages[0],
      );
      final isPreviewFile = isPreviewFilePath(tab.filePath);

      LspConfig? lspConfig;
      if (!isPreviewFile && config['enableLSP'] == true) {
        lspConfig = await getOrStartSharedLspConfig(
          languageId: lspLanguageIdForFile(language: lang, filePath: tab.filePath),
          ext: lspServerExtForFilePath(tab.filePath),
          executable: lang.lspExecutable,
          args: lang.args,
        );
      }

      final controller = CodeForgeController(lspConfig: lspConfig)
        ..text = isPreviewFile ? '' : (tab.unsavedText ?? '');
      if (isPreviewFile) controller.readOnly = true;

      if (!isPreviewFile) {
        final pendingEdit = await PendingEditFile.getForFile(File(tab.filePath).absolute.path);
        if (pendingEdit != null && pendingEdit.editHunks.isNotEmpty) {
          pendingEdit.applyDecorations(controller);
        }
      }

      editors.add(ActiveEditor(
        file: File(tab.filePath),
        controller: controller,
        languageDetails: lang,
        undoRedoController: UndoRedoController(),
        findController: isPreviewFile ? null : FindController(controller),
        hscroll: ScrollController(initialScrollOffset: tab.hscroll),
        vscroll: ScrollController(initialScrollOffset: tab.vscroll),
        isActive: tab.isActive,
        customTitle: tab.title,
      ));
    }

    _sessionReady = true;
    emit(ActiveEditorState(editors));
  }

  void _onCloseFile(CloseEditorById event, Emitter<ActiveEditorState> emit) {
    final current = List<ActiveEditor>.from(state.activeEditors);
    final closing = current.where((e) => e.file.path == event.id).toList();
    if (closing.isEmpty) return;

    for (final e in closing) {
      if (e.kind == EditorKind.webview) {
        extManager.closeWebview(e.webviewKey);
      }
      final listener = _listenerMap.remove(e.controller);
      if (listener != null) e.controller.removeListener(listener);
      _watched.remove(e.controller);
    }

    final remaining = current.where((e) => !closing.contains(e)).toList();
    if (closing.any((e) => e.isActive) && remaining.isNotEmpty) {
      remaining.last.isActive = true;
    }
    emit(ActiveEditorState(remaining));
  }

  Future<void> _onOpenFile(OpenFileByPath event, Emitter<ActiveEditorState> emit) async {
    final current = List<ActiveEditor>.from(state.activeEditors);
    for (final e in current) {
      e.isActive = false;
    }

    final i = current.indexWhere((e) => e.kind == EditorKind.text && e.file.path == event.filePath);
    if (i >= 0) {
      current[i].isActive = true;
      emit(ActiveEditorState(current));
      return;
    }

    final text = await File(event.filePath).readAsString();
    final ext = path.extension(event.filePath).replaceFirst('.', '');
    final lang = languages.firstWhere(
      (l) => l.extensions.contains(ext),
      orElse: () => languages[0]
    );

    current.add(ActiveEditor(
      file: File(event.filePath),
      controller: CodeForgeController()..text = text,
      languageDetails: lang,
      undoRedoController: UndoRedoController(),
      hscroll: ScrollController(),
      vscroll: ScrollController(),
      isActive: true,
    ));
    emit(ActiveEditorState(current));
  }

  void _watchEditors(List<ActiveEditor> editors) {
    for (final editor in editors) {
      if (!_watched.add(editor.controller)) continue;

      String lastText = editor.controller.text;
      void listener() {
        if (!editor.isActive) return;
        final text = editor.controller.text;
        if (text == lastText) return;
        lastText = text;

        if (extManager.applyingEdit) return;
        if (!extManager.hasSubscribers('workspace.textDocumentChanged')) return;

        unawaited(extManager.emitEvent('workspace.textDocumentChanged', {
          'document': {
            'path': editor.file.path,
            'parent': editor.file.parent.path,
          },
          'contentChanges': [
            {'text': text},
          ],
        }));
      }

      editor.controller.addListener(listener);
      _listenerMap.putIfAbsent(editor.controller, () => listener);
    }
  }
}

class AIBloc extends Bloc<AIEvent, AIState> {
  final Map<String, dynamic> config, modelSelected;
  final bool isEnabled, showSuggestionOntap;
  final CopilotBloc? copilotBloc;
  AIBloc(
      this.config,
      this.isEnabled,
      Map<String, dynamic> modelSelectedInput,
      this.showSuggestionOntap,
      {this.copilotBloc}
    ) : modelSelected = (() {
          if (copilotBloc != null && copilotBloc.state.status == CopilotStatus.signedIn) {
            final ms = Map<String, dynamic>.from(modelSelectedInput);
            if (ms['code'] == null || ms['code'] == '') {
              ms['code'] = 'copilot';
            }
            return ms;
          }
          return Map<String, dynamic>.from(modelSelectedInput);
        })(),
        super(AIState(
          config,
          isEnabled,
          (() {
            final ms = Map<String, dynamic>.from(modelSelectedInput);
            if (copilotBloc != null && copilotBloc.state.status == CopilotStatus.signedIn) {
              if (ms['code'] == null || ms['code'] == '') ms['code'] = 'copilot';
            }
            return ms;
          })(),
          showSuggestionOntap,
        )) {
    on<AIConfigEvent>((event, emit) => emit(state.copyWith(config: event.config)));
    on<AIEnableEvent>((event, emit) => emit(state.copyWith(isEnabled: event.isEnabled)));
    on<ModelSelectEvent>((event, emit) => emit(state.copyWith(modelSelected: event.modelSelected)));
    on<AIModeEvent>((event, emit) => emit(state.copyWith(showSuggestionOntap: event.showSuggestionOntap)));

    copilotBloc?.stream.listen((copilotState) {
      try {
        final status = copilotState.status;
        if (status == CopilotStatus.signedIn) {
          final ms = Map<String, dynamic>.from(state.modelSelected);
          if (ms['code'] == null || ms['code'] == '') {
            ms['code'] = 'copilot';
            add(ModelSelectEvent(ms));
          }
        } else {
          final ms = Map<String, dynamic>.from(state.modelSelected);
          if (ms['code'] == 'copilot') {
            ms.remove('code');
            add(ModelSelectEvent(ms));
          }
        }
      } catch (_) {}
    });
  }
}

class DownloadProgressBloc extends Bloc<DownloadProgressEvent, DownloadProgressState>{
  DownloadProgressBloc():super(DownloadProgressState(null)){
    on<DownloadProgressEvent>((event, emit) => emit(DownloadProgressState(event.downloadProgress)));
  }
}

class AIChatBloc extends Bloc<AIChatEvent, AIChatState>{
  AIChatBloc():super(AIChatState([])){
    on<AIChatEvent>((event, emit) => emit(AIChatState(event.aiConversation)));
  }
}

class AIChatUIBloc extends Bloc<AIChatUIEvent, AIChatUIState> {
  static const String _chatModePrefsKey = 'ai_chat_mode';
  static const String _agenticToolSelectionsPrefsKey = 'ai_agentic_tool_selections';
  static const String _selectedModelIdPrefsKey = 'ai_selected_chat_model_id';

  AIChatUIBloc() : super(const AIChatUIState()) {
    on<AIChatUIEvent>((event, emit) async {
      final nextState = AIChatUIState(
        chatMode: event.chatMode,
        promptText: event.promptText,
        selectedModelId: event.selectedModelId,
        scrollOffset: event.scrollOffset,
        isGenerating: event.isGenerating,
        agenticToolSelections: event.agenticToolSelections != null
          ? normalizeAgenticToolSelections(event.agenticToolSelections)
          : state.agenticToolSelections,
      );

      if (state.chatMode != nextState.chatMode) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_chatModePrefsKey, nextState.chatMode.name);
      }

      if (state.agenticToolSelections != nextState.agenticToolSelections) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _agenticToolSelectionsPrefsKey,
          jsonEncode(nextState.agenticToolSelections),
        );
      }

      if (state.selectedModelId != nextState.selectedModelId) {
        final prefs = await SharedPreferences.getInstance();
        if (nextState.selectedModelId != null) {
          await prefs.setString(_selectedModelIdPrefsKey, nextState.selectedModelId!);
        } else {
          await prefs.remove(_selectedModelIdPrefsKey);
        }
      }

      emit(nextState);
    });

    _restoreChatModeFromPrefs();
    _restoreAgenticToolSelectionsFromPrefs();
    _restoreSelectedModelIdFromPrefs();
  }

  Future<void> _restoreSelectedModelIdFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      String? savedId = prefs.getString(_selectedModelIdPrefsKey);
      
      if (savedId == null || savedId.isEmpty) {
        final modelSelectedStr = prefs.getString('modelSelected');
        if (modelSelectedStr != null) {
          final Map<String, dynamic> modelSelected = jsonDecode(modelSelectedStr);
          savedId = modelSelected['chat'] as String?;
        }
      }
      
      if (savedId != null && savedId.isNotEmpty) {
        final aiConfigStr = prefs.getString('aiConfig');
        if (aiConfigStr != null) {
          final Map<String, dynamic> aiConfig = jsonDecode(aiConfigStr);
          if (!aiConfig.containsKey(savedId)) {
            savedId = null;
          }
        }
      }
      
      if (savedId != null && savedId.isNotEmpty && savedId != state.selectedModelId) {
        add(AIChatUIEvent(
          chatMode: state.chatMode,
          promptText: state.promptText,
          selectedModelId: savedId,
          scrollOffset: state.scrollOffset,
          isGenerating: state.isGenerating,
          agenticToolSelections: state.agenticToolSelections,
        ));
      }

    } catch (_) {}
  }

  Future<void> _restoreChatModeFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedMode = prefs.getString(_chatModePrefsKey);
      final restoredMode = switch (savedMode) {
        'agent' => ChatMode.agent,
        'ask' => ChatMode.ask,
        _ => null,
      };

      if (restoredMode != null && restoredMode != state.chatMode) {
        add(
          AIChatUIEvent(
            chatMode: restoredMode,
            promptText: state.promptText,
            selectedModelId: state.selectedModelId,
            scrollOffset: state.scrollOffset,
            isGenerating: state.isGenerating,
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _restoreAgenticToolSelectionsFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedSelections = prefs.getString(_agenticToolSelectionsPrefsKey);
      if (savedSelections == null || savedSelections.isEmpty) {
        return;
      }

      final decoded = jsonDecode(savedSelections);
      if (decoded is! Map) {
        return;
      }

      final restoredSelections = <String, bool>{};
      decoded.forEach((key, value) {
        if (key != null) {
          restoredSelections[key.toString()] = value == true;
        }
      });

      final normalizedSelections =
          normalizeAgenticToolSelections(restoredSelections);
      if (normalizedSelections != state.agenticToolSelections) {
        add(
          AIChatUIEvent(
            chatMode: state.chatMode,
            promptText: state.promptText,
            selectedModelId: state.selectedModelId,
            scrollOffset: state.scrollOffset,
            isGenerating: state.isGenerating,
            agenticToolSelections: normalizedSelections,
          ),
        );
      }
    } catch (_) {}
  }
}

class ChatSessionBloc extends Bloc<ChatSessionEvent, ChatSessionState> {
  static const String _storageKey = 'chat_sessions';

  ChatSessionBloc() : super(ChatSessionState(sessions: [])) {
    on<LoadChatSessions>(_onLoadSessions);
    on<CreateNewSession>(_onCreateNewSession);
    on<SelectSession>(_onSelectSession);
    on<UpdateCurrentSession>(_onUpdateCurrentSession);
    on<DeleteSession>(_onDeleteSession);
    on<UpdateSessionTitle>(_onUpdateSessionTitle);
  }

  Future<void> _onLoadSessions(LoadChatSessions event, Emitter<ChatSessionState> emit) async {
    emit(state.copyWith(isLoading: true));
    try {
      final prefs = await SharedPreferences.getInstance();
      final sessionsJson = prefs.getString(_storageKey);
      if (sessionsJson != null) {
        final List<dynamic> decoded = jsonDecode(sessionsJson);
        final sessions = decoded.map((s) => ChatSession.fromJson(s)).toList();
        sessions.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        emit(state.copyWith(sessions: sessions, isLoading: false));
      } else {
        emit(state.copyWith(isLoading: false));
      }
    } catch (e) {
      emit(state.copyWith(isLoading: false));
    }
  }

  Future<void> _onCreateNewSession(CreateNewSession event, Emitter<ChatSessionState> emit) async {
    final newSession = ChatSession(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: 'New Chat',
      createdAt: DateTime.now(),
      conversations: [],
    );
    final updatedSessions = [newSession, ...state.sessions];
    emit(state.copyWith(sessions: updatedSessions, currentSession: newSession));
    await _saveSessions(updatedSessions);
  }

  Future<void> _onSelectSession(SelectSession event, Emitter<ChatSessionState> emit) async {
    final session = state.sessions.firstWhere((s) => s.id == event.sessionId);
    emit(state.copyWith(currentSession: session));
  }

  Future<void> _onUpdateCurrentSession(UpdateCurrentSession event, Emitter<ChatSessionState> emit) async {
    if (state.currentSession == null) {
      final newSession = ChatSession(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: event.title ?? 'New Chat',
        createdAt: DateTime.now(),
        conversations: event.conversations,
      );
      final updatedSessions = [newSession, ...state.sessions];
      emit(state.copyWith(sessions: updatedSessions, currentSession: newSession));
      await _saveSessions(updatedSessions);
      return;
    }

    final updatedSession = state.currentSession!.copyWith(
      conversations: event.conversations,
      title: event.title,
    );
    final updatedSessions = state.sessions.map((s) {
      if (s.id == updatedSession.id) return updatedSession;
      return s;
    }).toList();
    emit(state.copyWith(sessions: updatedSessions, currentSession: updatedSession));
    await _saveSessions(updatedSessions);
  }

  Future<void> _onDeleteSession(DeleteSession event, Emitter<ChatSessionState> emit) async {
    final updatedSessions = state.sessions.where((s) => s.id != event.sessionId).toList();
    final shouldClearCurrent = state.currentSession?.id == event.sessionId;
    emit(state.copyWith(
      sessions: updatedSessions,
      clearCurrentSession: shouldClearCurrent,
    ));
    await _saveSessions(updatedSessions);
  }

  Future<void> _onUpdateSessionTitle(UpdateSessionTitle event, Emitter<ChatSessionState> emit) async {
    final updatedSessions = state.sessions.map((s) {
      if (s.id == event.sessionId) {
        return s.copyWith(title: event.title);
      }
      return s;
    }).toList();
    
    ChatSession? updatedCurrentSession;
    if (state.currentSession?.id == event.sessionId) {
      updatedCurrentSession = state.currentSession!.copyWith(title: event.title);
    }
    
    emit(state.copyWith(
      sessions: updatedSessions,
      currentSession: updatedCurrentSession ?? state.currentSession,
    ));
    await _saveSessions(updatedSessions);
  }

  Future<void> _saveSessions(List<ChatSession> sessions) async {
    final prefs = await SharedPreferences.getInstance();
    final json = jsonEncode(sessions.map((s) => s.toJson()).toList());
    await prefs.setString(_storageKey, json);
  }
}

class DownloadPortCubit extends Cubit<ReceivePort?> {
  static const String portName = 'downloader_send_port';
  late final Stream<dynamic> broadcastStream;

  DownloadPortCubit() : super(null) {
    final rp = ReceivePort();
    IsolateNameServer.registerPortWithName(rp.sendPort, portName);
    broadcastStream = rp.asBroadcastStream();
    emit(rp);
  }

  ReceivePort? get port => state;

  Stream<dynamic> get downloadStream => broadcastStream;

  @override
  Future<void> close() {
    if (state != null) {
      IsolateNameServer.removePortNameMapping(portName);
      state!.close();
    }
    return super.close();
  }
}

class GitCommitBloc extends Bloc<GitCommitEvent, GitCommitState>{
  GitCommitBloc(): super(GitCommitState(commitMessage: '')){
    on<GitCommitEvent>((event, emit) => emit(GitCommitState(commitMessage: event.commitMessage)));
  }
}

class WorkspaceSearchBloc extends Bloc<WorkspaceSearchEvent, WorkspaceSearchState> {
  WorkspaceSearchBloc() : super(WorkspaceSearchState.initial()) {
    on<UpdateSearchResults>((event, emit) => emit(state.copyWith(
      results: event.results,
      query: event.query,
      isSearching: false,
    )));
    on<SetSearching>((event, emit) => emit(state.copyWith(isSearching: event.isSearching)));
    on<UpdateSearchOptions>((event, emit) => emit(state.copyWith(
      matchCase: event.matchCase,
      matchWholeWord: event.matchWholeWord,
      isRegex: event.isRegex,
    )));
    on<ClearSearchResults>((event, emit) => emit(WorkspaceSearchState.initial()));
  }
}

class DownloadManagerCubit extends Cubit<DownloadManagerState> {
  DownloadManagerCubit() : super(DownloadManagerState(
    downloadProgress: {}, 
    extractionProgress: {},
    extractingItems: {},
    fullyCompleted: {}
  ));

  void updateProgress(int index, double progress) {
    final newProgress = Map<int, double>.from(state.downloadProgress);
    newProgress[index] = progress;
    emit(state.copyWith(downloadProgress: newProgress));
  }

  void updateExtractionProgress(int index, double progress) {
    final newProgress = Map<int, double>.from(state.extractionProgress);
    newProgress[index] = progress;
    emit(state.copyWith(extractionProgress: newProgress));
  }

  void startExtracting(int index) {
    final newExtracting = Set<int>.from(state.extractingItems);
    newExtracting.add(index);
    emit(state.copyWith(extractingItems: newExtracting));
  }

  void markFullyCompleted(int index) {
    final newExtracting = Set<int>.from(state.extractingItems);
    final newFullyCompleted = Set<int>.from(state.fullyCompleted);
    newExtracting.remove(index);
    newFullyCompleted.add(index);
    emit(state.copyWith(
      extractingItems: newExtracting,
      fullyCompleted: newFullyCompleted
    ));
  }

  void removeDownload(int index) {
    final newProgress = Map<int, double>.from(state.downloadProgress);
    final newExtractionProgress = Map<int, double>.from(state.extractionProgress);
    final newExtracting = Set<int>.from(state.extractingItems);
    final newFullyCompleted = Set<int>.from(state.fullyCompleted);
    newProgress.remove(index);
    newExtractionProgress.remove(index);
    newExtracting.remove(index);
    newFullyCompleted.remove(index);
    emit(state.copyWith(
      downloadProgress: newProgress, 
      extractionProgress: newExtractionProgress,
      extractingItems: newExtracting,
      fullyCompleted: newFullyCompleted
    ));
  }

  void clearProgress(int index) {
    final newProgress = Map<int, double>.from(state.downloadProgress);
    final newExtractionProgress = Map<int, double>.from(state.extractionProgress);
    newProgress.remove(index);
    newExtractionProgress.remove(index);
    emit(state.copyWith(
      downloadProgress: newProgress,
      extractionProgress: newExtractionProgress
    ));
  }
}

class CopilotBloc extends Bloc<CopilotEvent, CopilotState> {
  CopilotLsp? _client;
  CopilotCompletionManager? _completionManager;
  Timer? _idleTimer;
  bool _signInCancelled = false;

  static const String _storageKey = 'copilot_config';
  static const Duration _lspIdleTimeout = Duration(minutes: 10);

  CopilotBloc() : super(CopilotState.initial()) {
    on<CopilotAutoInit>(_onAutoInit);
    on<CopilotCheckStatus>(_onCheckStatus);
    on<CopilotSignInInitiate>(_onSignInInitiate);
    on<CopilotSignInCancel>(_onSignInCancel);
    on<CopilotSignInCompleted>(_onSignInCompleted);
    on<CopilotSignInFailed>(_onSignInFailed);
    on<CopilotSignOut>(_onSignOut);
    on<CopilotUpdateStatus>((e, emit) => emit(state.copyWith(status: e.status)));
    on<CopilotSetEnabled>(_onSetEnabled);
    on<CopilotInitialize>(_onInitialize);
    on<CopilotStopLsp>(_onStopLsp);
    on<CopilotSetCompletion>(_onSetCompletion);
    on<CopilotClearCompletion>(_onClearCompletion);
    on<CopilotAcceptCompletion>(_onAcceptCompletion);
    on<CopilotRejectCompletion>(_onRejectCompletion);
    on<CopilotRequestCompletion>(_onRequestCompletion);
    on<CopilotDispose>(_onDispose);
  }

  CopilotLsp? get client => _client;
  CopilotCompletionManager? get completionManager => _completionManager;

  bool _lspInstalled() =>
      Directory('$extensionDir/copilot-language-server').existsSync() &&
      File('$binDir/node').existsSync();

  Future<void> _onAutoInit(CopilotAutoInit e, Emitter<CopilotState> emit) async {
    await _loadConfig(emit);
    add(CopilotCheckStatus());
  }

  Future<void> _onCheckStatus(CopilotCheckStatus e, Emitter<CopilotState> emit) async {
    final status = await CopilotAuth.checkStatus();
    switch (status) {
      case AuthStatus.signedIn:
        final user = await CopilotAuth.readUser();
        emit(state.copyWith(status: CopilotStatus.signedIn, user: user));
      case AuthStatus.notSignedIn:
        emit(state.copyWith(status: CopilotStatus.notSignedIn, clearUser: true));
      case AuthStatus.notAuthorized:
        emit(state.copyWith(status: CopilotStatus.notAuthorized, clearUser: true));
      case AuthStatus.unknown:
        return;
    }
    await _saveConfig(state.status == CopilotStatus.signedIn);
  }

  Future<void> _onSignInInitiate(CopilotSignInInitiate e, Emitter<CopilotState> emit) async {
    _signInCancelled = false;
    emit(state.copyWith(status: CopilotStatus.signingIn, clearSignInPayload: true));
    try {
      final code = await CopilotAuth.requestDeviceCode();
      emit(state.copyWith(
        signInPayload: CopilotSignInPayload(
          status: 'pending',
          userCode: code.userCode,
          verificationUri: code.verificationUri,
          expiresIn: code.expiresIn,
          interval: code.interval,
        ),
      ));
      unawaited(_pollSignIn(code));
    } catch (err) {
      emit(state.copyWith(
        status: CopilotStatus.error,
        error: err.toString(),
        clearSignInPayload: true,
      ));
    }
  }

  Future<void> _pollSignIn(DeviceCode code) async {
    try {
      final oauth = await CopilotAuth.pollForOAuthToken(
        code,
        isCancelled: () => _signInCancelled || isClosed,
      );
      await CopilotAuth.exchangeForCopilotToken(oauth);
      final user = await CopilotAuth.fetchLogin(oauth);
      await CopilotAuth.saveSignIn(oauthToken: oauth, user: user);
      await CopilotAuth.writeLspConfig(configDir: filesDir, user: user, oauthToken: oauth);
      if (!isClosed) add(CopilotSignInCompleted(user: user));
    } on CopilotAuthException catch (err) {
      if (isClosed || _signInCancelled) return;
      add(CopilotSignInFailed(
        err.code == 'notAuthorized' ? CopilotStatus.notAuthorized : CopilotStatus.error,
        err.message,
      ));
    } catch (err) {
      if (!isClosed && !_signInCancelled) {
        add(CopilotSignInFailed(CopilotStatus.error, err.toString()));
      }
    }
  }

  void _onSignInCancel(CopilotSignInCancel e, Emitter<CopilotState> emit) {
    if (state.status != CopilotStatus.signingIn) return;
    _signInCancelled = true;
    emit(state.copyWith(status: CopilotStatus.notSignedIn, clearSignInPayload: true));
  }

  Future<void> _onSignInCompleted(CopilotSignInCompleted e, Emitter<CopilotState> emit) async {
    emit(state.copyWith(
      status: CopilotStatus.signedIn,
      user: e.user,
      clearSignInPayload: true,
    ));
    await _saveConfig(true);
  }

  void _onSignInFailed(CopilotSignInFailed e, Emitter<CopilotState> emit) {
    emit(state.copyWith(
      status: e.status,
      error: e.message,
      clearSignInPayload: true,
    ));
  }

  Future<void> _onSignOut(CopilotSignOut e, Emitter<CopilotState> emit) async {
    _stopLspNow();
    await CopilotAuth.clearSignIn(configDir: filesDir);
    emit(state.copyWith(
      status: CopilotStatus.notSignedIn,
      clearUser: true,
      clearSignInPayload: true,
      isLspRunning: false,
    ));
    await _saveConfig(false);
  }

  Future<void> _onSetEnabled(CopilotSetEnabled e, Emitter<CopilotState> emit) async {
    emit(state.copyWith(isEnabled: e.isEnabled));
    await _saveConfig(state.status == CopilotStatus.signedIn);
    if (!e.isEnabled) _completionManager?.cancel();
  }

  Future<void> _onInitialize(CopilotInitialize e, Emitter<CopilotState> emit) async {
    if (_client != null || state.isLspStarting) return;
    if (state.status != CopilotStatus.signedIn) return;
    if (!_lspInstalled()) {
      emit(state.copyWith(error: 'Copilot completion server is not installed'));
      return;
    }

    emit(state.copyWith(isLspStarting: true));
    CopilotLsp? client;
    try {
      client = await CopilotLsp.start(
        configPath: e.configPath,
        workspacePath: e.workspacePath ?? '',
      );
      await client.initialize();

      if (client.accountStatus != CopilotAccountStatus.signedIn) {
        throw Exception('Completion server could not read sign-in (apps.json)');
      }

      _client = client;
      _completionManager = CopilotCompletionManager(
        client: client,
        debounceDelay: Duration(milliseconds: e.debounceMs),
        onCompletionReady: (completion) {
          if (completion != null) {
            add(CopilotSetCompletion(
              text: completion.text,
              displayText: completion.displayText,
              uuid: completion.uuid,
            ));
          } else {
            add(CopilotClearCompletion());
          }
        },
        onCompletionCleared: () => add(CopilotClearCompletion()),
      );

      emit(state.copyWith(isLspRunning: true, isLspStarting: false));
      _touchIdle();
    } catch (err) {
      client?.dispose();
      emit(state.copyWith(isLspStarting: false, error: err.toString()));
    }
  }

  void _stopLspNow() {
    _idleTimer?.cancel();
    _idleTimer = null;
    _completionManager?.dispose();
    _client?.dispose();
    _client = null;
    _completionManager = null;
  }

  void _touchIdle() {
    _idleTimer?.cancel();
    _idleTimer = Timer(_lspIdleTimeout, () {
      if (!isClosed) add(CopilotStopLsp());
    });
  }

  void _onStopLsp(CopilotStopLsp e, Emitter<CopilotState> emit) {
    _stopLspNow();
    emit(state.copyWith(isLspRunning: false));
  }

  void _onSetCompletion(CopilotSetCompletion e, Emitter<CopilotState> emit) {
    emit(state.copyWith(
      currentCompletion: CopilotCompletionData(
        text: e.text,
        displayText: e.displayText,
        uuid: e.uuid,
      ),
    ));
  }

  void _onClearCompletion(CopilotClearCompletion e, Emitter<CopilotState> emit) {
    emit(state.copyWith(clearCompletion: true));
  }

  Future<void> _onAcceptCompletion(CopilotAcceptCompletion e, Emitter<CopilotState> emit) async {
    await _completionManager?.acceptCompletion();
    emit(state.copyWith(clearCompletion: true));
  }

  Future<void> _onRejectCompletion(CopilotRejectCompletion e, Emitter<CopilotState> emit) async {
    await _completionManager?.rejectCompletions();
    emit(state.copyWith(clearCompletion: true));
  }

  void _onRequestCompletion(CopilotRequestCompletion e, Emitter<CopilotState> emit) {
    if (!state.isEnabled || state.status != CopilotStatus.signedIn) return;
    if (_completionManager == null) return;

    _touchIdle();
    if (e.immediate) {
      _completionManager!.fetchCompletionsNow(
        filePath: e.filePath,
        content: e.content,
        line: e.line,
        character: e.character,
        languageId: e.languageId,
      );
    } else {
      _completionManager!.requestCompletions(
        filePath: e.filePath,
        content: e.content,
        line: e.line,
        character: e.character,
        languageId: e.languageId,
      );
    }
  }

  Future<void> _onDispose(CopilotDispose e, Emitter<CopilotState> emit) async {
    _stopLspNow();
    emit(CopilotState.initial());
  }

  Future<void> _saveConfig(bool isSignedIn) async {
    final prefs = await SharedPreferences.getInstance();
    final isCopilotEnabled = isSignedIn && state.isEnabled;
    await prefs.setString(_storageKey, jsonEncode({
      'isSignedIn': isSignedIn,
      'isEnabled': state.isEnabled,
    }));
    await setCopilotSignedPref(isSignedIn);
    await setCopilotEnabledPref(isCopilotEnabled);
  }

  Future<void> _loadConfig(Emitter<CopilotState> emit) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final configStr = prefs.getString(_storageKey);
      if (configStr != null) {
        final config = jsonDecode(configStr) as Map<String, dynamic>;
        final wasSignedIn = config['isSignedIn'] as bool? ?? false;
        final isEnabled = config['isEnabled'] as bool? ?? true;
        emit(state.copyWith(isEnabled: isEnabled));

        final storedSignedPref = prefs.getBool(copilotSignedPrefKey);
        if (storedSignedPref == null) {
          await setCopilotSignedPref(wasSignedIn);
        }
      }
      await ensureCopilotEnabledPrefInitialized();
      await ensureCopilotSignedPrefInitialized();
    } catch (e) {
      debugPrint('Failed to load Copilot config: $e');
    }
  }

  @override
  Future<void> close() {
    _stopLspNow();
    return super.close();
  }
}

class CopilotChatBloc extends Bloc<CopilotChatEvent, CopilotChatState> {
  CopilotChat? _chatClient;
  StreamSubscription? _conversationSubscription;
  bool _isFetchingModels = false;
  Timer? _quotaTimer;
  DateTime? _lastQuotaFetch;

  CopilotChatBloc() : super(CopilotChatState.initial()) {
    on<CopilotChatFetchModels>(_onChatFetchModels);
    on<_CopilotChatInternalUpdateMessages>(_onInternalUpdateMessages);
    on<CopilotChatRefreshQuota>(_onRefreshQuota);

    _initializeChatClient();
  }

  CopilotChat? get chatClient => _chatClient;

  bool _isChatCapableModel(Map<String, dynamic> model) {
    final caps = model['capabilities'];
    if (caps is! Map || caps['type'] != 'chat') return false;

    final policy = model['policy'];
    if (policy is Map && policy['state'] == 'disabled') return false;

    return true;
  }

  Future<void> _initializeChatClient() async {
    final authContext = await CopilotChat.loadAuthContext();
    if (authContext != null) {
      _chatClient = CopilotChat(
        authToken: authContext.authToken,
        initialApiEndpoint: authContext.apiEndpoint,
        githubToken: authContext.githubToken,
      );
    }
  }

  Future<void> _onRefreshQuota(
    CopilotChatRefreshQuota event,
    Emitter<CopilotChatState> emit,
  ) async {
    final last = _lastQuotaFetch;
    if (!event.force &&
        last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 20)) {
      return;
    }
    _lastQuotaFetch = DateTime.now();

    final token = _chatClient?.githubToken;
    if (token == null) return;

    try {
      final quota = await CopilotChat.getCopilotQuota(token);
      if (quota != null) {
        emit(state.copyWith(quota: quota));
      }
    } catch (e) {
      debugPrint('[Copilot] quota refresh failed: $e');
    }
  }

  void _startQuotaPolling() {
    _quotaTimer?.cancel();
    _quotaTimer = Timer.periodic(
      const Duration(minutes: 2),
      (_) => add(CopilotChatRefreshQuota()),
    );
  }

  Future<void> _onChatFetchModels(CopilotChatFetchModels event, Emitter<CopilotChatState> emit) async {
    if (_isFetchingModels || (state.hasFetchedModels && !event.forceRefresh)) {
      return;
    }

    if (_chatClient == null) {
      await _initializeChatClient();
    }

    if (_chatClient != null) {
      _isFetchingModels = true;
      emit(state.copyWith(isFetchingModels: true, error: null));
      try {
        final models = await _chatClient!.getCopilotModels();
        final data = models['data'] as List<dynamic>? ?? [];

        final parsedModels = data
          .whereType<Map>()
          .map((model) => Map<String, dynamic>.from(model))
          .where((model) => model['id'] != null && model['name'] != null)
          .where(_isChatCapableModel)
          .toList();

        CopilotQuota? quota;
        try {
          quota = await CopilotChat.getCopilotQuota(_chatClient!.githubToken);
        } catch (e) {
          debugPrint('[Copilot] quota fetch failed: $e');
        }

        emit(state.copyWith(
          models: parsedModels,
          quota: quota,
          isFetchingModels: false,
          hasFetchedModels: true,
          error: null,
        ));

        _startQuotaPolling();

      } catch (e) {
        debugPrint('Failed to fetch Copilot models: $e');
        emit(state.copyWith(
          isFetchingModels: false,
          hasFetchedModels: false,
          error: e.toString(),
        ));
      } finally {
        _isFetchingModels = false;
      }
    }
  }

  void _onInternalUpdateMessages(_CopilotChatInternalUpdateMessages event, Emitter<CopilotChatState> emit) {
    emit(state.copyWith(chatMessages: event.messages));
  }

  @override
  Future<void> close() {
    _quotaTimer?.cancel();
    _conversationSubscription?.cancel();
    _chatClient?.dispose();
    return super.close();
  }
}

class SSHServersCubit extends Cubit<SSHServersState> {
  SSHServersCubit(List<SSHInfo> serverList) : super(SSHServersState(serverList));

  Future<void> addServer(SSHInfo server) async{
    final updatedList = [...state.serverList, server];
    emit(SSHServersState(updatedList));
    await _save(updatedList);
  }

  Future<void> removeServer(int id) async{
    final List<SSHInfo> serverList = List.from(state.serverList);
    serverList.removeWhere((server) => server.id == id);
    emit(SSHServersState(serverList));
    await _save(serverList);
  }

  Future<void> updateServer(SSHInfo serverInfo) async {
    final serverList = List<SSHInfo>.from(state.serverList);
    final index = serverList.indexWhere((s) => s.id == serverInfo.id);
    if (index == -1) return;
    serverList[index] = serverInfo;
    emit(SSHServersState(serverList));
    await _save(serverList);
  }

  Future<void> _save(List<SSHInfo> servers) async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(
      'sshServerList',
      jsonEncode(
        servers.map((e) => e.toJsonMap()).toList(),
      ),
    );
  }
}

class TermuxCubit extends Cubit<TermuxState> {
  TermuxCubit(SSHPrivateKey? termuxInfo) : super(TermuxState(termuxInfo));

  Future<void> setTermuxInfo(SSHPrivateKey info) async{
    emit(TermuxState(info));
    await _save(info);
  }

  void unSetTermuxInfo() {
    emit(const TermuxState(null));
  }

  Future<void> clear() async {
    unSetTermuxInfo();

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('termuxInfo');
  }

  Future<void> _save(SSHPrivateKey info) async{
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('termuxInfo', jsonEncode(info.toJsonMap()));
  }

  static Future<SSHPrivateKey?> getSavedTermuxInfo() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final json = prefs.getString('termuxInfo');
      if (json == null) return null;


      return SSHPrivateKey.fromJsonMap(
        jsonDecode(json) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }
}

class CurrentlySelectedTerminalCubit extends Cubit<SelectedTerminalState>{
  CurrentlySelectedTerminalCubit() : super(SelectedTerminalState(null));

  void updateId(int? id, bool isTermux, bool isBash){
    emit(SelectedTerminalState(id, isTermux: isTermux, isBash: isBash));
  }
}

class SelectedRuntimeEnvironmentCubit extends Cubit<SelectedRunEnvironmentState> {
  SelectedRuntimeEnvironmentCubit() : super(SelectedRunEnvironmentState(null, false));

  void updateId(int? id, bool isTermux){
    emit(SelectedRunEnvironmentState(id, isTermux));
  }
}

class LocalLlamaBloc extends Bloc<LocalLlamaEvent, LocalLlamaState> {
  LlamaController? _controller;
  static const _saf = MethodChannel('roxum/saf');
  String? _openedModelUri;

  LocalLlamaBloc() : super(const LocalLlamaState()) {
    on<LocalLlamaLoadModel>(_onLoadModel);
    on<LocalLlamaUnloadModel>(_onUnloadModel);
    on<LocalLlamaStopGeneration>(_onStopGeneration);
    on<LocalLlamaDetectGpu>(_onDetectGpu);
    on<LocalLlamaGenerationDone>(_onGenerationDone);
  }

  LlamaController? get controller => _controller;

  Future<void> _onLoadModel(
    LocalLlamaLoadModel event,
    Emitter<LocalLlamaState> emit,
  ) async {
    if (state.loadedModelPath == event.model.modelPath &&
        state.status == LocalLlamaStatus.ready) {
      return;
    }

    await _releaseModel();
    emit(state.copyWith(status: LocalLlamaStatus.loading, clearError: true));

    try {
      final modelPath = await _resolveModelPath(event.model.modelPath);

      _controller = LlamaController();
      GpuInfo? gpuInfo = state.gpuInfo ?? await _controller!.detectGpu();
      final layers = event.model.gpuLayers == 0
        ? gpuInfo.recommendedGpuLayers
        : event.model.gpuLayers;

      await _controller!.loadModel(
        modelPath: modelPath,
        threads: event.model.threads,
        contextSize: event.model.contextSize,
        gpuLayers: layers,
      );

      emit(state.copyWith(
        status: LocalLlamaStatus.ready,
        loadedModelPath: event.model.modelPath,
        loadedModelName: event.model.displayName,
        gpuInfo: gpuInfo,
      ));
    } catch (e) {
      await _releaseModel();
      emit(state.copyWith(
        status: LocalLlamaStatus.error,
        error: _friendlyError(e),
      ));
    }
  }

  Future<String> _resolveModelPath(String stored) async {
    if (!stored.startsWith('content://')) return stored;
    final fdPath = await _saf.invokeMethod<String>('openModelFd', {'uri': stored});
    if (fdPath == null) throw StateError('Could not open model file');
    _openedModelUri = stored;
    return fdPath;
  }

  Future<void> _releaseModel() async {
    await _controller?.dispose();
    _controller = null;
    final uri = _openedModelUri;
    _openedModelUri = null;
    if (uri != null) {
      try {
        await _saf.invokeMethod('closeModelFd', {'uri': uri});
      } catch (_) {}
    }
  }

  String _friendlyError(Object e) {
    final msg = e.toString();
    if (msg.contains('OPEN_FAILED') || msg.contains('SecurityException')) {
      return 'Model file is no longer accessible. Please re-select it.';
    }
    return msg;
  }

  Future<void> _onUnloadModel(
    LocalLlamaUnloadModel event,
    Emitter<LocalLlamaState> emit,
  ) async {
    await _releaseModel();
    emit(const LocalLlamaState());
  }

  Future<void> _onStopGeneration(
    LocalLlamaStopGeneration event,
    Emitter<LocalLlamaState> emit,
  ) async {
    await _controller?.stop();
  }

  Future<void> _onDetectGpu(
    LocalLlamaDetectGpu event,
    Emitter<LocalLlamaState> emit,
  ) async {
    try {
      _controller ??= LlamaController();
      final gpuInfo = await _controller!.detectGpu();
      emit(state.copyWith(gpuInfo: gpuInfo));
    } catch (_) {}
  }

  void _onGenerationDone(
    LocalLlamaGenerationDone event,
    Emitter<LocalLlamaState> emit,
  ) {
    if (state.status == LocalLlamaStatus.generating) {
      emit(state.copyWith(status: LocalLlamaStatus.ready));
    }
  }
  
  @override
  Future<void> close() async {
    await _releaseModel();
    return super.close();
  }
}

class GgufDownloadCubit extends Cubit<GgufDownloadState> {
  static const _prefsKey = 'gguf_downloads';

  void Function(GgufDownloadTask task)? onTaskCompleted;
  StreamSubscription<Map<String, dynamic>>? _nativeSub;

  GgufDownloadCubit({this.onTaskCompleted})
      : super(GgufDownloadState.initial()) {
    _nativeSub = NativeDownloader.updates.listen(_onNativeEvent);
    _loadFromPrefs();
  }

  @override
  Future<void> close() {
    _nativeSub?.cancel();
    return super.close();
  }

  Future<void> startDownload(GgufModel model) async {
    final alreadyActive = state.tasks.any((t) {
      return t.url == model.url &&
      (t.status == GgufDownloadStatus.downloading || t.status == GgufDownloadStatus.completed);
    });
    if (alreadyActive) return;

    final saveDir = Directory(ggufPath);
    if (!saveDir.existsSync()) saveDir.createSync();
    final savePath = '${saveDir.path}/${model.fileName}';

    final taskId = DateTime.now().millisecondsSinceEpoch.toString();

    final entry = GgufDownloadTask(
      taskId: taskId,
      modelName: model.name,
      url: model.url,
      fileName: model.fileName,
      localPath: savePath,
      status: GgufDownloadStatus.downloading,
      progress: 0,
      registered: false,
      quant: model.quant,
      paramSize: model.paramSize,
      imageUrl: model.imageUrl,
    );
    _setTasks([entry, ...state.tasks]);

    await NativeDownloader.start(
      taskId: taskId,
      url: model.url,
      path: savePath,
      name: model.fileName,
    );
  }

  Future<void> deleteTask(String taskId) async {
    await NativeDownloader.cancel(taskId);

    final index = state.tasks.indexWhere((t) => t.taskId == taskId);
    if (index == -1) return;

    final task = state.tasks[index];
    await _deleteIfExists(task.localPath);
    await _deleteIfExists('${task.localPath}.part');

    final tasks = List<GgufDownloadTask>.from(state.tasks)..removeAt(index);
    _setTasks(tasks);
  }

  Future<void> retryDownload(GgufDownloadTask task) async {
    final tasks = List<GgufDownloadTask>.from(state.tasks)
      ..removeWhere((t) => t.taskId == task.taskId);
    _setTasks(tasks);

    await startDownload(
      GgufModel(
        name: task.modelName,
        url: task.url,
        fileName: task.fileName,
        quant: task.quant,
        paramSize: task.paramSize,
        imageUrl: task.imageUrl,
      ),
    );
  }

  void markTaskRegistered(String taskId) {
    final index = state.tasks.indexWhere((t) => t.taskId == taskId);
    if (index == -1 || state.tasks[index].registered) return;

    final tasks = List<GgufDownloadTask>.from(state.tasks);
    tasks[index] = tasks[index].copyWith(registered: true);
    _setTasks(tasks);
  }

  void _onNativeEvent(Map<String, dynamic> e) {
    final taskId = e['taskId'] as String;

    switch (e['status'] as String) {
      case 'running':
        _patch(
          taskId,
          status: GgufDownloadStatus.downloading,
          progress: (e['progress'] as num).toDouble(),
        );
      case 'complete':
        final updated = _patch(
          taskId,
          status: GgufDownloadStatus.completed,
          progress: 100,
          localPath: e['path'] as String,
        );
        if (updated != null) onTaskCompleted?.call(updated);
      case 'failed':
      case 'canceled':
        _patch(taskId, status: GgufDownloadStatus.failed);
    }
  }

  GgufDownloadTask? _patch(
    String taskId, {
    GgufDownloadStatus? status,
    double? progress,
    String? localPath,
  }) {
    final tasks = List<GgufDownloadTask>.from(state.tasks);
    final index = tasks.indexWhere((t) => t.taskId == taskId);
    if (index == -1) return null;

    tasks[index] = tasks[index].copyWith(
      status: status,
      progress: progress?.clamp(0.0, 100.0).toDouble(),
      localPath: localPath,
    );
    _setTasks(tasks);
    return tasks[index];
  }

  void _setTasks(List<GgufDownloadTask> tasks) {
    if (isClosed) return;
    emit(state.copyWith(tasks: tasks));
    _saveToPrefs();
  }

  void _saveToPrefs() {
    final json = jsonEncode(state.tasks.map((t) => t.toJson()).toList());
    SharedPreferences.getInstance().then((prefs) {
      prefs.setString(_prefsKey, json);
    });
  }

  Future<void> _loadFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return;

    final tasks = (jsonDecode(raw) as List)
      .map((e) => GgufDownloadTask.fromJson(e))
      .toList();

    for (var i = 0; i < tasks.length; i++) {
      if (tasks[i].status == GgufDownloadStatus.downloading) {
        tasks[i] = tasks[i].copyWith(status: GgufDownloadStatus.failed);
      }
    }

    if (!isClosed) emit(state.copyWith(tasks: tasks));
  }

  Future<void> _deleteIfExists(String path) async {
    final file = File(path);
    if (await file.exists()) await file.delete();
  }
}