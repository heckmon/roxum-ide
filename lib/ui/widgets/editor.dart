import 'dart:async';
import 'dart:io';

import 'package:code_forge/code_forge.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_svg/svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:re_highlight/re_highlight.dart';
import 'package:roxum/bloc/repo_bloc/repo_bloc.dart';
import 'package:roxum/bloc/ui_bloc/ui_bloc.dart';
import 'package:roxum/ui/widgets/find_panel.dart';
import 'package:roxum/utils/agentic_tools.dart';
import 'package:roxum/utils/ai.dart';
import 'package:roxum/utils/functions.dart';
import 'package:roxum/utils/languages.dart';
import 'package:roxum/utils/themes.dart';
import 'package:vscode_material_icon_theme/vscode_material_icon_theme.dart';

import '../../utils/constants.dart';
import '../../utils/saf_write_back.dart';

class CodeEditor extends StatefulWidget {
  final File filePath;
  final CodeForgeController codeController;
  final UndoRedoController undoRedoController;
  final ScrollController hscrollController;
  final ScrollController vscrollController;
  final LanguageSpec language;
  final FindController findController;
  final bool showFindPanel;
  final VoidCallback? onFindPanelClose;
  const CodeEditor({
    super.key,
    required this.codeController,
    required this.undoRedoController,
    required this.hscrollController,
    required this.vscrollController,
    required this.filePath,
    required this.language,
    required this.findController,
    this.showFindPanel = false,
    this.onFindPanelClose,
  });

  @override
  State<CodeEditor> createState() => _CodeEditorState();
}

class _CodeEditorState extends State<CodeEditor> with AutomaticKeepAliveClientMixin {
  Timer? _saveTimer, _statusRefreshTimer;
  Timer? _copilotDebounceTimer;
  StreamSubscription<CopilotState>? _copilotSubscription;
  String? _currentCopilotUuid;
  bool _isUpdatingGhostText = false;
  bool _awaitingManualCopilotCompletion = false;

  @override
  void initState() {
    super.initState();
    final controller = widget.codeController;
    final ext = path.extension(widget.filePath.path).toLowerCase();
    if ((ext == '.tsx' || ext == '.jsx') && controller.lspConfig == null) {
      try {
        controller.lspConfig = LspSocketConfig(
          workspacePath: widget.filePath.parent.path,
          languageId: ext.substring(1),
          serverUrl: 'ws://127.0.0.1:65535',
          disableError: true,
          disableWarning: true,
        );
      } catch (_) {}
    }
    try {
      if (controller.text.isEmpty && widget.filePath.existsSync()) {
        controller.openFile = widget.filePath.path;
        controller.notifyListeners();
      }
    } catch (_) {}

    final configState = context.read<ConfigCubit>().state;
    
    _setupCopilotListener();
    
    controller.addListener(() {
      if (!mounted || _isUpdatingGhostText) return;

      final isManual = configState.codeForgeConfig['manualCompletion'] ?? false;
      if (!isManual && controller.lastTypedCharacter != "") {
        _requestCopilotCompletion();
      }
      
      if (configState.codeForgeConfig['autoSave'] ?? true) {
        _saveTimer?.cancel();
        _saveTimer = Timer(const Duration(milliseconds: 200), () {
          try {
            controller.saveFile();
            SafWriteBack.instance.markDirty(widget.filePath.path);
          } catch (_) {}
          _statusRefreshTimer?.cancel();
          _statusRefreshTimer = Timer(const Duration(milliseconds: 400), () {
            if (mounted) {
              _refreshRepoStatusForFile(context, widget.filePath);
            }
          });
        });
      }
    });
  }

  void _refreshRepoStatusForFile(BuildContext context, File file) {
    try {
      final root = _findRepoRoot(file);
      if (root != null) {
        context.read<RepoStatusBloc>().add(LoadRepoStatus(root.path));
      }
    } catch (_) {}
  }

  Directory? _findRepoRoot(File file) {
    try {
      Directory dir = file.parent;
      while (true) {
        if (Directory(path.join(dir.path, '.git')).existsSync()) return dir;
        if (dir.parent.path == dir.path) break;
        dir = dir.parent;
      }
    } catch (_) {}
    return null;
  }

  void _setupCopilotListener() {
    final copilotBloc = context.read<CopilotBloc>();
    _copilotSubscription = copilotBloc.stream.listen((state) {
      if (!mounted) return;
      
      final completion = state.currentCompletion;
      if (_awaitingManualCopilotCompletion) {
        if (completion != null) {
          _awaitingManualCopilotCompletion = false;
        } else {
          _awaitingManualCopilotCompletion = false;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No completion available'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      }

      if (completion != null && completion.uuid != _currentCopilotUuid) {
        _currentCopilotUuid = completion.uuid;
        _displayCopilotGhostText(completion);
      } else if (completion == null && _currentCopilotUuid != null) {
        _currentCopilotUuid = null;
        _isUpdatingGhostText = true;
        widget.codeController.clearGhostText();
        _isUpdatingGhostText = false;
      }
    });
  }

  void _displayCopilotGhostText(CopilotCompletionData completion) {
    final controller = widget.codeController;
    final cursor = controller.selection.start;
    final text = controller.text;
    final lines = text.substring(0, cursor).split('\n');
    final line = lines.length - 1;
    final column = lines.last.length;
    
    _isUpdatingGhostText = true;
    controller.setGhostText(GhostText(
      line: line,
      column: column,
      text: completion.displayText,
      style: TextStyle(
        color: Colors.grey.withValues(alpha: 0.6),
        fontStyle: FontStyle.italic,
      ),
      shouldPersist: false,
    ));
    _isUpdatingGhostText = false;
  }

  void _requestCopilotCompletion() {
    _copilotDebounceTimer?.cancel();
    
    final copilotBloc = context.read<CopilotBloc>();
    final state = copilotBloc.state;
    
    if (!state.isEnabled || state.status != CopilotStatus.signedIn || !state.isLspRunning) {
      return;
    }
    
    _copilotDebounceTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      
      _isUpdatingGhostText = true;
      widget.codeController.clearGhostText();
      _currentCopilotUuid = null;
      _isUpdatingGhostText = false;
      
      final controller = widget.codeController;
      final cursor = controller.selection.start;
      final text = controller.text;
      final lines = text.substring(0, cursor).split('\n');
      final line = lines.length - 1;
      final character = lines.last.length;
      
      copilotBloc.add(CopilotRequestCompletion(
        filePath: widget.filePath.path,
        content: text,
        line: line,
        character: character,
        languageId: widget.language.name.toLowerCase(),
      ));
    });
  }

  void requestCopilotCompletionManual() {
    final copilotBloc = context.read<CopilotBloc>();
    final state = copilotBloc.state;
    
    if (!state.isEnabled || state.status != CopilotStatus.signedIn) {
      return;
    }
    
    _isUpdatingGhostText = true;
    widget.codeController.clearGhostText();
    _currentCopilotUuid = null;
    _isUpdatingGhostText = false;
    
    final controller = widget.codeController;
    final cursor = controller.selection.start;
    final text = controller.text;
    final lines = text.substring(0, cursor).split('\n');
    final line = lines.length - 1;
    final character = lines.last.length;

    _awaitingManualCopilotCompletion = true;
    
    copilotBloc.add(CopilotRequestCompletion(
      filePath: widget.filePath.path,
      content: text,
      line: line,
      character: character,
      languageId: widget.language.name.toLowerCase(),
    ));
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _statusRefreshTimer?.cancel();
    _copilotDebounceTimer?.cancel();
    _copilotSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final codeController = widget.codeController;
    return BlocBuilder<ConfigCubit, ConfigState>(
      builder: (context, configState) {
        return BlocBuilder<AIBloc, AIState>(
          builder: (context, aiState) {
            final ext = path.extension(widget.filePath.path).toLowerCase();
            final primaryMode = widget.language.language;
        
            return CodeForge(
              codeForgeFeatures: CodeForgeFeatures(
                enableMinimap: false,
                useSpaceAsTab: (configState.codeForgeConfig['useSpaceAsTab'] ?? false) as bool,
                lineWrap: (configState.codeForgeConfig['lineWrap'] ?? false) as bool,
                enableFolding: (configState.codeForgeConfig['enableFolding'] ?? true) as bool,
                enableGuideLines: (configState.codeForgeConfig['indentLineStatus'] ?? true) as bool,
              ),
              tabSize: (configState.codeForgeConfig['tabSize'] ?? 2) as int,
              key: ValueKey('${widget.filePath.path}:${widget.language.name}'),
              horizontalScrollController: null,
              verticalScrollController: null,
              language: primaryMode,
              extraLanguages: (() {
                if (ext == '.tsx' || ext == '.jsx' || ext == '.md') {
                  final Mode? xmlMode = langxml.language;
                  if (xmlMode != null) {
                    return <Mode>[xmlMode];
                  }
                }
        
                return const <Mode>[];
              })(),
              customCodeSnippets: widget.language.customCodeSnippet,
              filePath: widget.filePath.path,
              codeForgeStyling: CodeForgeStyling(
                selectionStyle: CodeSelectionStyle(
                  selectionColor: Colors.blueAccent.withAlpha(80),
                  cursorBubbleColor: Colors.blue,
                ),
                matchedWordStyle: const MatchedWordStyle(
                  currentMatchStyle: TextStyle(backgroundColor: Color(0xFFFFA726)),
                  otherMatchStyle: TextStyle(backgroundColor: Color(0x55FFFF00)),
                ),
                textStyle: TextStyle(
                  fontFamily: configState.codeForgeConfig['fontFamily'],
                  fontSize: configState.codeForgeConfig['editorFontSize'],
                ),
              ),
              editorTheme: getMergedHighlightThemes(configState.codeForgeConfig)[configState.codeForgeConfig['theme']],
              controller: codeController,
              undoController: widget.undoRedoController,
              findController: widget.findController,
              finderBuilder: (context, findController) {
                return FindPanelWidget(
                  controller: findController,
                  onClose: widget.onFindPanelClose,
                );
              },
            );
          },
        );
      },
    );
  }

  @override
  bool get wantKeepAlive => true;
}

class EditorArea extends StatefulWidget {
  final ActiveEditor editor;
  final AppTheme appTheme;
  final String workspacePath;
  final TabController? tabController;
  const EditorArea({
    super.key,
    required this.editor,
    required this.appTheme,
    required this.workspacePath,
    this.tabController,
  });

  @override
  State<EditorArea> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorArea> with AutomaticKeepAliveClientMixin {
  late final ActiveEditor editor;
  late final AppTheme appTheme;
  late final CodeForgeController controller;
  late final UndoRedoController undoRedoController;
  late final File file;
  late final String ext;
  final GlobalKey<_CodeEditorState> _editorKey = GlobalKey();
  final cursor = ValueNotifier<({int line, int col})>((line: 0, col: 0));
  final isGeneratingCompletion = ValueNotifier<bool>(false);
  PendingEditFile? _pendingEdits;
  bool _isApplyingPendingAction = false;
  Timer? _pendingRefreshTimer;
  LanguageSpec? _languageOverride;
  LanguageSpec get language => _languageOverride ?? widget.editor.languageDetails;

  String _lspLanguageIdForPath(LanguageSpec lang, String filePath) {
    return lspLanguageIdForFile(language: lang, filePath: filePath);
  }

  ({int line, int col}) _lineAndColumnAtCursor(CodeForgeController targetController) {
    final offset = targetController.selection.extentOffset.clamp(0, targetController.length);
    final line = targetController.getLineAtOffset(offset);
    final lineStartOffset = targetController.findLineStart(offset);
    final col = offset - lineStartOffset;
    return (line: line, col: col);
  }

  double _languageDropdownWidth(BuildContext context) {
    const fontSize = 11.0;
    final style = TextStyle(
      color: appTheme.selectScreenCardTextColor,
      fontSize: fontSize,
    );
    final painter = TextPainter(
      text: TextSpan(text: language.name, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();

    const chromeWidth = 28.0;
    const horizontalPadding = 10.0;
    return painter.width + chromeWidth + horizontalPadding;
  }

  Future<void> _overrideLanguage(LanguageSpec selectedLanguage) async {
    if (selectedLanguage.name == language.name) return;

    final activeEditorBloc = context.read<ActiveEditorBloc>();
    final codeForgeConfig = context.read<ConfigCubit>().state.codeForgeConfig;
    LspConfig? nextLspConfig;
    if (codeForgeConfig['enableLSP'] == true) {
      nextLspConfig = await activeEditorBloc.getOrStartSharedLspConfig(
        languageId: _lspLanguageIdForPath(selectedLanguage, file.path),
        ext: lspServerExtForFilePath(file.path),
        executable: selectedLanguage.lspExecutable,
        args: selectedLanguage.args,
      );
    }

    if (!mounted) return;

    final currentEditors = List<ActiveEditor>.from(activeEditorBloc.state.activeEditors);
    final currentPath = File(file.path).absolute.path;
    final index = currentEditors.indexWhere(
      (item) => File(item.file.path).absolute.path == currentPath,
    );

    if (index >= 0) {
      final existing = currentEditors[index];
      currentEditors[index] = ActiveEditor(
        file: existing.file,
        controller: existing.controller,
        languageDetails: selectedLanguage,
        undoRedoController: existing.undoRedoController,
        hscroll: existing.hscroll,
        vscroll: existing.vscroll,
        isActive: existing.isActive,
        findController: existing.findController,
        customTitle: existing.customTitle,
      );
      activeEditorBloc.add(ActiveEditorEvent(currentEditors));
    }

    setState(() {
      _languageOverride = selectedLanguage;
      controller.lspConfig = nextLspConfig;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      controller.focusNode?.requestFocus();
    });
  }

  @override
  void initState() {
    editor = widget.editor;
    appTheme = widget.appTheme;
    controller = editor.controller;
    undoRedoController = editor.undoRedoController;
    file = editor.file;
    ext = path.extension(file.path);
    _reloadPendingEdits();
    _pendingRefreshTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _reloadPendingEdits(silent: true),
    );

    controller.addListener((){
      if(!mounted || !context.mounted || !controller.selection.isValid) return;
      cursor.value = _lineAndColumnAtCursor(controller);
    });
    super.initState();
  }

  @override
  void didUpdateWidget(covariant EditorArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.editor.file.path != widget.editor.file.path) {
      _reloadPendingEdits();
    }
  }

  List<LanguageSpec> get _languageOptions {
    final seen = <String>{};
    return [
      for (final l in languages)
        if (seen.add(l.name)) l,
    ];
  }

  LanguageSpec _resolveLanguage(List<LanguageSpec> options) {
    return options.firstWhere(
      (l) => l.name == language.name,
      orElse: () => options.first,
    );
  }

  Future<void> _reloadPendingEdits({bool silent = false}) async {
    final pending = await PendingEditFile.getForFile(File(file.path).absolute.path);
    if (!mounted) return;
    if (silent && _pendingEdits?.editHunks.length == pending?.editHunks.length) {
      return;
    }
    setState(() {
      _pendingEdits = pending;
    });
  }

  Future<void> _keepHunk(EditHunk hunk) async {
    setState(() => _isApplyingPendingAction = true);
    final tools = AgenticTools(workspacePath: widget.workspacePath, context: context);
    await tools.keepPendingEditHunk(file.path, hunk.id);
    await _reloadPendingEdits();
    if (mounted) {
      setState(() => _isApplyingPendingAction = false);
    }
  }

  Future<void> _rejectHunk(EditHunk hunk) async {
    setState(() => _isApplyingPendingAction = true);
    final tools = AgenticTools(workspacePath: widget.workspacePath, context: context);
    final result = await tools.rejectPendingEditHunk(file.path, hunk.id);
    await _reloadPendingEdits();
    if (mounted) {
      setState(() => _isApplyingPendingAction = false);
      if (!result.success && result.error != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.error!)),
        );
      }
    }
  }

  Future<void> _keepAll() async {
    setState(() => _isApplyingPendingAction = true);
    final tools = AgenticTools(workspacePath: widget.workspacePath, context: context);
    await tools.keepAllPendingEdits(file.path);
    await _reloadPendingEdits();
    if (mounted) setState(() => _isApplyingPendingAction = false);
  }

  Future<void> _rejectAll() async {
    setState(() => _isApplyingPendingAction = true);
    final tools = AgenticTools(workspacePath: widget.workspacePath, context: context);
    final result = await tools.rejectAllPendingEdits(file.path);
    await _reloadPendingEdits();
    if (mounted) {
      setState(() => _isApplyingPendingAction = false);
      if (!result.success && result.error != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.error!)),
        );
      }
    }
  }

  Future<void> _applyPendingAgenticDiffForFile(
    CodeForgeController targetController,
    String filePath,
  ) async {
    try {
      final canonicalPath = File(filePath).absolute.path;
      final pending = await PendingEditFile.getForFile(canonicalPath);
      if (!mounted) return;
      if (pending == null || pending.editHunks.isEmpty) return;
      pending.applyDecorations(targetController);
    } catch (_) {}
  }

  ButtonStyle _pendingActionStyle({bool destructive = false}) {
    final accent = destructive
        ? const Color(0xFFC62828)
        : (appTheme.isDark ? const Color(0xFF66BB6A) : const Color(0xFF2E7D32));
    return OutlinedButton.styleFrom(
      foregroundColor: accent,
      side: BorderSide(color: accent.withValues(alpha: 0.75)),
      backgroundColor: accent.withValues(alpha: appTheme.isDark ? 0.12 : 0.08),
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
    );
  }

  Widget? _buildPendingDiffPanel() {
    final pending = _pendingEdits;
    if (pending == null || pending.editHunks.isEmpty) {
      return null;
    }
    final counts = pendingDiffCounts(pending);

    return Positioned(
      right: 10,
      bottom: 10,
      child: Container(
        width: 310,
        constraints: const BoxConstraints(maxHeight: 250),
        decoration: BoxDecoration(
          color: appTheme.isDark ? const Color(0xff1f1f1f) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.grey.withValues(alpha: 0.35)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.compare_arrows, size: 16),
                  const SizedBox(width: 6),
                  Text(
                    'Pending Diff',
                    style: TextStyle(
                      color: appTheme.selectScreenCardTextColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '+${counts.added}',
                    style: const TextStyle(color: Color(0xFF2E7D32), fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '-${counts.removed}',
                    style: const TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: pending.editHunks.length,
                  itemBuilder: (context, index) {
                    final hunk = pending.editHunks[index];
                    final displayRange = resolveDisplayLineRange(pending, hunk);
                    final lineLabel = hunk.type == 'removed'
                      ? 'After L${displayRange.start + 1}'
                      : 'L${displayRange.start + 1}-${displayRange.end + 1}';
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                      decoration: BoxDecoration(
                        color: appTheme.isDark
                          ? Colors.white.withValues(alpha: 0.04)
                          : Colors.black.withValues(alpha: 0.03),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$lineLabel ${hunk.type}',
                              style: TextStyle(
                                color: appTheme.selectScreenCardTextColor,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          OutlinedButton(
                            style: _pendingActionStyle(),
                            onPressed: _isApplyingPendingAction ? null : () => _keepHunk(hunk),
                            child: const Text('Keep'),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton(
                            style: _pendingActionStyle(destructive: true),
                            onPressed: _isApplyingPendingAction ? null : () => _rejectHunk(hunk),
                            child: const Text('Reject'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    style: _pendingActionStyle(),
                    onPressed: _isApplyingPendingAction ? null : _keepAll,
                    child: const Text('Keep all'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    style: _pendingActionStyle(destructive: true),
                    onPressed: _isApplyingPendingAction ? null : _rejectAll,
                    child: const Text('Reject all'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _requestExternalModelCompletion() async {
    final aiState = context.read<AIBloc>().state;
    final completionModel = aiState.completionModel;
    if (completionModel == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Selected completion model is not configured correctly.')),
      );
      return;
    }

    final text = controller.text;
    final cursorOffset = controller.selection.start.clamp(0, text.length);
    final cursorLine = controller.getLineAtOffset(cursorOffset);
    final lineStartOffset = controller.findLineStart(cursorOffset);
    final beforeCursor = text.substring(0, cursorOffset);
    final cursorColumn = cursorOffset - lineStartOffset;

    final prompt = '''LanguageSpec: ${language.name}\nFile: ${file.path}\nCode:\n$beforeCursor<|CURSOR|>${text.substring(cursorOffset)}''';

    try {
      if (completionModel is LocalLlama) {
        final llamaBloc = context.read<LocalLlamaBloc>();
        if (llamaBloc.state.loadedModelPath != completionModel.modelPath ||
            !llamaBloc.state.isReady) {
          llamaBloc.add(LocalLlamaLoadModel(completionModel));
          await llamaBloc.stream.firstWhere(
            (s) => s.status == LocalLlamaStatus.ready || s.status == LocalLlamaStatus.error,
          );
          if (llamaBloc.state.status == LocalLlamaStatus.error) {
            throw Exception('Failed to load model: ${llamaBloc.state.error}');
          }
        }
        final llamaController = llamaBloc.controller;
        if (llamaController == null) throw Exception('Llama controller is null');

        final buffer = StringBuffer();
        isGeneratingCompletion.value = true;
        await for (final token in llamaController.generate(
          prompt: "${Models.instruction}\n\n$prompt",
          maxTokens: completionModel.maxTokens,
          temperature: completionModel.temperature,
          topP: completionModel.topP,
          topK: completionModel.topK,
          repeatPenalty: completionModel.repeatPenalty,
          frequencyPenalty: completionModel.frequencyPenalty,
          presencePenalty: completionModel.presencePenalty,
          repeatLastN: completionModel.repeatLastN,
          seed: completionModel.seed,
          mirostat: completionModel.mirostat,
          mirostatTau: completionModel.mirostatTau,
          mirostatEta: completionModel.mirostatEta,
        )) {
          buffer.write(token);
          controller.setGhostText(GhostText(
            line: cursorLine,
            column: cursorColumn,
            text: buffer.toString(),
            style: TextStyle(
            color: Colors.grey.withValues(alpha: 0.6),
              fontStyle: FontStyle.italic,
            ),
          ));
        }
        isGeneratingCompletion.value = false;
        return;
      }

      isGeneratingCompletion.value = true;
      final suggestion = await completionModel.completionResponse(prompt);
      isGeneratingCompletion.value = false;

      if (!mounted) return;
      if (suggestion.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No completion available for this position.')),
        );
        return;
      }

      controller.clearGhostText();
      controller.setGhostText(
        GhostText(
          line: cursorLine,
          column: cursorColumn,
          text: suggestion,
          style: TextStyle(
            color: Colors.grey.withValues(alpha: 0.6),
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Completion request failed: $e'), duration: const Duration(seconds: 3)),
      );
    } finally {
      isGeneratingCompletion.value = false;
    }
  }

  Future<bool> _copilotServerInstalled() async {
    return await Directory('$extensionDir/copilot-language-server').exists() &&
    await File('$binDir/node').exists();
  }

  void _showCopilotSnack(String message, {Color? color}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: color,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<bool> _ensureCopilotLspRunning() async {
    final bloc = context.read<CopilotBloc>();
    final state = bloc.state;

    if (state.isLspRunning) return true;

    if (!state.isEnabled) {
      _showCopilotSnack('Enable Copilot in settings first.');
      return false;
    }
    if (state.status != CopilotStatus.signedIn) {
      _showCopilotSnack('Sign in to GitHub Copilot in settings first.');
      return false;
    }
    if (state.isLspStarting) {
      _showCopilotSnack('Copilot is starting, try again in a moment.');
      return false;
    }
    if (!await _copilotServerInstalled()) {
      _showCopilotSnack(
        'Copilot completion server is not installed. Install it from Downloads.',
        color: Colors.red,
      );
      return false;
    }

    _showCopilotSnack('Starting Copilot completion server…');
    bloc.add(CopilotInitialize(
      configPath: filesDir,
      workspacePath: widget.workspacePath,
    ));

    try {
      final result = await bloc.stream
          .firstWhere((s) => !s.isLspStarting && (s.isLspRunning || s.error != null))
          .timeout(const Duration(seconds: 45));

      if (result.isLspRunning) return true;

      _showCopilotSnack(
        'Could not start Copilot: ${result.error ?? 'unknown error'}',
        color: Colors.red,
      );
      return false;
    } on TimeoutException {
      _showCopilotSnack('Copilot took too long to start.', color: Colors.red);
      return false;
    }
  }

  Widget _bottomTool(
    bool isDark,
    dynamic iconData,
    VoidCallback? onPressed, [
    VoidCallback? onLongPress,
    bool isEnabled = true,
  ]) {
    final effectiveEnabled = isEnabled && onPressed != null;
    final iconColor = !isDark
      ? const Color.fromARGB(255, 40, 40, 40)
      : const Color.fromARGB(255, 194, 194, 194);
    final disabledColor = isDark
      ? Colors.grey.shade700
      : Colors.grey.shade500;

    return SizedBox(
      height: 37,
      width: 50,
      child: IconButton(
        highlightColor: Colors.lightBlue.withAlpha(160),
        style: ButtonStyle(
          shape: WidgetStateProperty.all(
            const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(10)),
            ),
          ),
        ),
        padding: EdgeInsets.zero,
        onPressed: effectiveEnabled
          ? () {
              try {
                onPressed.call();
              } catch (_) {}
            }
          : null,
        
        icon: iconData is IconData ? Icon(
          iconData,
          color: effectiveEnabled ? iconColor : disabledColor,
        ) : Container(
              padding: EdgeInsets.all(5.5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: effectiveEnabled
                    ? (isDark ? Colors.grey[400]! : Colors.grey)
                    : disabledColor,
                  width: 0.5
                )
              ),
              child: Text(
                iconData,
                style: TextStyle(
                  color: effectiveEnabled
                    ? (isDark ? Colors.grey[400]! : Colors.grey)
                    : disabledColor,
                  fontSize: 12
                )
              )
        )
      ),
    );
  }

  @override
  void dispose() {
    _pendingRefreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sctrl = ScrollController();
    super.build(context);
    final codeForgeConfig = context.watch<ConfigCubit>().state.codeForgeConfig;
    final activeEditorBloc = context.watch<ActiveEditorBloc>();
    final lspLanguageId = _lspLanguageIdForPath(language, file.path);
    final lspCacheKey = ActiveEditorBloc.buildLspCacheKey(
      workspacePath: widget.workspacePath,
      languageId: lspLanguageId,
    );
    final lspExt = language.extensions.isNotEmpty
        ? language.extensions[0]
        : path.extension(file.path).replaceFirst('.', '');
    final isLspServerInstalled = isLspServerAvailable(
      ext: lspExt,
      executable: language.lspExecutable,
      args: language.args,
    );
    final workspaceLspConfig = activeEditorBloc.sharedLspConfigs[lspCacheKey];
    final isWorkspaceLspRunning =
        workspaceLspConfig != null && workspaceLspConfig == controller.lspConfig;
    final lspEnabled = (codeForgeConfig['enableLSP'] ?? false) == true;
    final lspFeatureToggle = Map<String, dynamic>.from(
      codeForgeConfig['LSPFeatureToggle'] ?? {},
    );
    final disabledLspFeatures = List<String>.from(
      lspFeatureToggle[language.name.toLowerCase()] ?? const [],
    );
    bool isLspFeatureEnabled(String feature) {
      if (!lspEnabled || !isLspServerInstalled || !isWorkspaceLspRunning) {
        return false;
      }
      return !disabledLspFeatures.contains(feature);
    }

    final codeActionEnabled = isLspFeatureEnabled('codeAction');
    final inlayHintEnabled = isLspFeatureEnabled('inlayHint');
    final goToDefinitionEnabled = isLspFeatureEnabled('goToDefinition');
    final signatureHelpEnabled = isLspFeatureEnabled('signatureHelp');
    final diag =  activeEditorBloc.currentEditor?.controller.diagnosticsNotifier;

    final pageContent = Column(
      children: [
        Expanded(
          child: Builder(
            builder: (context) {
              final pendingPanel = _buildPendingDiffPanel();
              return Stack(
                children: [
                  CodeEditor(
                    key: _editorKey,
                    language: language,
                    undoRedoController: undoRedoController,
                    codeController: controller,
                    filePath: editor.file,
                    findController: editor.findController!,
                    hscrollController: editor.hscroll,
                    vscrollController: editor.vscroll,
                  ),
                  ?pendingPanel,
                ],
              );
            },
          ),
        ),
        Container(
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          clipBehavior: .hardEdge,
          decoration: BoxDecoration(
            color: appTheme.isDark
              ? const Color.fromARGB(255, 25, 25, 25)
              : const Color.fromARGB(255, 236, 236, 236),
            border: Border(
              top: BorderSide(color: Colors.grey.withValues(alpha: 0.3), width: 0.5),
            ),
          ),
          child: Row(
            mainAxisAlignment: .end,
            children: [
              if(lspEnabled && diag != null)
              ValueListenableBuilder(
                valueListenable: diag,
                builder: (_, diagValue, _) {
                  return DefaultTextStyle(
                    style: TextStyle(
                      color: appTheme.selectScreenCardTextColor,
                      fontSize: 11.5
                    ),
                    child: Row(
                      spacing: 2,
                      children: [
                        const Icon(Icons.error_outline, color: Colors.red, size: 12),
                        Text(diagValue.where((d) => d.severity == 1).length.toString()),
                        const SizedBox(width: 5),
                        const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 12),
                        Text(diagValue.where((d) => d.severity == 2).length.toString()),
                        const SizedBox(width: 5),
                        const Icon(Icons.info_outline, color: Colors.blue, size: 12),
                        Text(diagValue.where((d) => d.severity == 3).length.toString())
                      ],
                    ),
                  );
                }
              ),
              const Expanded(child: SizedBox()),
              ValueListenableBuilder(
                valueListenable: cursor,
                builder: (_, lineColValue, _) {
                  return Text(
                    'Ln ${lineColValue.line + 1}, Col ${lineColValue.col + 1}',
                    style: TextStyle(
                      color: appTheme.selectScreenCardTextColor,
                      fontSize: 11,
                    ),
                  );
                }
              ),
              const SizedBox(width: 20),
              Padding(
                padding: const EdgeInsets.only(right: 5),
                child: SizedBox(
                  width: _languageDropdownWidth(context),
                  child: Builder(
                    builder: (context) {
                      final options = _languageOptions;
                      final selected = _resolveLanguage(options);
                      return DropdownButtonHideUnderline(
                        child: DropdownButton<LanguageSpec>(
                          dropdownColor: appTheme.editorPageDrawerBg,
                          isDense: true,
                          isExpanded: true,
                          value: selected,
                          iconSize: 16,
                          style: TextStyle(
                            color: appTheme.selectScreenCardTextColor,
                            fontSize: 11,
                          ),
                          items: [
                            for (final lang in options)
                              DropdownMenuItem<LanguageSpec>(
                                value: lang,
                                child: Row(
                                  spacing: 3,
                                  children: [
                                    SizedBox(
                                      height: 14,
                                      width: 14,
                                      child: SvgPicture(fileToIcon("file.${lang.extensions[0]}")),
                                    ),
                                    Text(
                                      lang.name,
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: 1,
                                      style: TextStyle(color: appTheme.selectScreenCardTextColor),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                          onChanged: (value) {
                            if (value == null) return;
                            _overrideLanguage(value);
                          },
                        ),
                      );
                    }
                  ),
                ),
              ),
            ],
          ),
        ),
        Align(
          alignment: .centerEnd,
          child: ValueListenableBuilder(
            valueListenable: isGeneratingCompletion,
            builder:(context, aiValue, _) => aiValue ? Padding(
              padding: const EdgeInsets.only(right: 7, bottom: 7),
              child: Container(
                height: 50,
                width: 300,
                decoration: BoxDecoration(
                  color: appTheme.selectScreenDrawerBg,
                  borderRadius: .circular(10)
                ),
                child: Column(
                  children: [
                    Expanded(
                      flex: 15,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Row(
                          spacing: 8,
                          children: [
                            Icon(
                              Icons.info_outlined,
                              color: Colors.blue
                            ),
                            Expanded(
                              child: Text(
                                "Generating...",
                                style: TextStyle(
                                  color: appTheme.selectScreenCardTextColor
                                )
                              )
                            ),
                          ]
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 1,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: LinearProgressIndicator(
                          borderRadius: .circular(5)
                        ),
                      )
                    )
                  ]
                )
              ),
            ) : SizedBox.shrink(),
          ),
        ),
        RawScrollbar(
          controller: sctrl,
          scrollbarOrientation: ScrollbarOrientation.top,
          thumbColor: appTheme.selectScreenCardTextColor.withAlpha(50),
          interactive: false,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
          child: SingleChildScrollView(
            controller: sctrl,
            padding: EdgeInsets.zero,
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  height: 78,
                  color: appTheme.isDark
                    ? const Color.fromARGB(255, 32, 32, 32)
                    : const Color.fromARGB(255, 219, 218, 218),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          SizedBox(
                            height: 37,
                            width: 50,
                            child: Tooltip(
                              message: "tab",
                              child: IconButton(
                                highlightColor: Colors.lightBlue.withAlpha(160),
                                style: ButtonStyle(
                                  shape: WidgetStateProperty.all(
                                    const RoundedRectangleBorder(
                                      borderRadius: BorderRadius.all(Radius.circular(10)),
                                    ),
                                  ),
                                ),
                                padding: EdgeInsets.zero,
                                onPressed: () {
                                  final ghostText = controller.ghostText;
                                  if(ghostText != null){
                                    controller.insertText(ghostText.text, ghostText.line, ghostText.column);
                                    controller.clearGhostText();
                                  } else {
                                    controller.indent();
                                  }
                                },
                                icon: SvgPicture.asset(
                                  "assets/icons/tab.svg",
                                  height: 25,
                                  width: 25,
                                  colorFilter: ColorFilter.mode(
                                    appTheme.isDark
                                      ? const Color.fromARGB(255, 194, 194, 194)
                                      : const Color.fromARGB(255, 40, 40, 40),
                                    BlendMode.srcIn,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Tooltip(
                            message: "undo",
                            child: AnimatedBuilder(
                              animation: undoRedoController,
                              builder: (context, _) {
                                return _bottomTool(
                                  appTheme.isDark,
                                  Icons.undo,
                                  undoRedoController.undo,
                                  null,
                                  undoRedoController.canUndo,
                                );
                              },
                            ),
                          ),
                          Tooltip(
                            message: "redo",
                            child: AnimatedBuilder(
                              animation: undoRedoController,
                              builder: (context, _) {
                                return _bottomTool(
                                  appTheme.isDark,
                                  Icons.redo,
                                  undoRedoController.redo,
                                  null,
                                  undoRedoController.canRedo,
                                );
                              },
                            ),
                          ),
                          Tooltip(
                            message: "upward",
                            child: _bottomTool(
                              appTheme.isDark,
                              Icons.arrow_upward,
                              controller.pressUpArrowKey,
                            ),
                          ),
                          Tooltip(
                            message: "request ai completion",
                            child: SizedBox(
                              height: 37,
                              width: 50,
                              child: IconButton(
                                highlightColor: Colors.lightBlue.withAlpha(160),
                                style: ButtonStyle(
                                  shape: WidgetStateProperty.all(
                                    const RoundedRectangleBorder(
                                      borderRadius: BorderRadius.all(Radius.circular(10)),
                                    ),
                                  ),
                                ),
                                padding: EdgeInsets.zero,
                                onPressed: () async {
                                  final aiBloc = context.read<AIBloc>();
                                  final String? codeModel = aiBloc.state.modelSelected['code'];

                                  if (codeModel == null ||
                                      codeModel.isEmpty ||
                                      !aiBloc.state.isEnabled) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          "No completion model found. Configure one in the settings",
                                        ),
                                        duration: Duration(seconds: 2),
                                      ),
                                    );
                                    return;
                                  }

                                  if (codeModel == 'copilot') {
                                    final ready = await _ensureCopilotLspRunning();
                                    if (!ready || !mounted) return;
                                    _editorKey.currentState?.requestCopilotCompletionManual();
                                  } else {
                                    await _requestExternalModelCompletion();
                                  }
                                },
                                icon: SvgPicture.asset(
                                  "assets/icons/ai.svg",
                                  height: 25,
                                  width: 25,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Tooltip(
                            message: "zoom in",
                            child: _bottomTool(appTheme.isDark, Icons.zoom_in, () {
                              final currentState = context.read<ConfigCubit>().state;
                              final double currentFontSize = currentState.codeForgeConfig['editorFontSize'];
                              final Map<String, dynamic> newConfig = Map.from(currentState.codeForgeConfig);
                              newConfig['editorFontSize'] = (currentFontSize * 1.15).clamp(8.0, 35.0);
                              context.read<ConfigCubit>().updateConfig(newConfig);
                            }),
                          ),
                          Tooltip(
                            message: "zoom out",
                            child: _bottomTool(appTheme.isDark, Icons.zoom_out, () {
                              final currentState = context.read<ConfigCubit>().state;
                              final double currentFontSize = currentState.codeForgeConfig['editorFontSize'];
                              final Map<String, dynamic> newConfig = Map.from(currentState.codeForgeConfig);
                              newConfig['editorFontSize'] = (currentFontSize * 0.9).clamp(8.0, 35.0);
                              context.read<ConfigCubit>().updateConfig(newConfig);
                            }),
                          ),
                          Tooltip(
                            message: "backward",
                            child: _bottomTool(
                              appTheme.isDark,
                              Icons.arrow_back,
                              controller.pressLetfArrowKey,
                            ),
                          ),
                          Tooltip(
                            message: "downward",
                            child: _bottomTool(
                              appTheme.isDark,
                              Icons.arrow_downward,
                              controller.pressDownArrowKey,
                            ),
                          ),
                          Tooltip(
                            message: "forward",
                            child: _bottomTool(
                              appTheme.isDark,
                              Icons.arrow_forward,
                              controller.pressRightArrowKey,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Container(
                  height: 78,
                  color: appTheme.isDark
                    ? const Color.fromARGB(255, 32, 32, 32)
                    : const Color.fromARGB(255, 219, 218, 218),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Tooltip(
                            message: "code actions",
                            child: _bottomTool(
                              appTheme.isDark,
                              Icons.lightbulb,
                              (){
                                controller.getCodeAction();
                              },
                              null,
                              codeActionEnabled,
                            ),
                          ),
                          Tooltip(
                            message: "inlay hints",
                            child: SizedBox(
                              height: 37,
                              width: 50,
                              child: InkWell(
                                onTap: inlayHintEnabled
                                  ? (){
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      backgroundColor: appTheme.cardTheme.color,
                                      content: Padding(
                                        padding: const EdgeInsets.only(left: 10),
                                        child: Row(
                                          spacing: 7, 
                                          children: [
                                            Icon(Icons.info_outline_rounded, color: Colors.blueAccent),
                                            Text("Hold down to see inlay hints")
                                          ]
                                        ),
                                      )
                                    )
                                  );
                                } : null,
                                onLongPress: inlayHintEnabled ? controller.showInlayHints : null,
                                onLongPressUp: inlayHintEnabled ? controller.hideInlayHints : null,
                                child: Icon(
                                  Icons.highlight_outlined,
                                  color: inlayHintEnabled
                                    ? (!appTheme.isDark
                                        ? const Color.fromARGB(255, 40, 40, 40)
                                        : const Color.fromARGB(255, 194, 194, 194))
                                    : (appTheme.isDark ? Colors.grey.shade700 : Colors.grey.shade500),
                                )
                              ),
                            ),
                          ),
                          
                          Tooltip(
                            message: "go to defenition",
                            child: _bottomTool(
                              appTheme.isDark,
                              Icons.devices_fold_outlined,
                              () async{
                                if(controller.lspConfig == null || controller.openedFile == null) return;
                                final cursorOffset = controller.selection.extentOffset.clamp(0, controller.length);
                                final line = controller.getLineAtOffset(cursorOffset);
                                final lineText = controller.getLineText(line);
                                final lineStartOffset = controller.findLineStart(cursorOffset);
                                final character = (cursorOffset - lineStartOffset).clamp(0, lineText.length);

                                Map<String, dynamic> def = {};
                                try {
                                  def = await controller.lspConfig!.getDefinition(
                                    controller.openedFile!,
                                    line,
                                    character,
                                  );
                                } catch (_) {
                                  def = {};
                                }
                            
                                final String? defFile = def["uri"];
                                if (defFile != null){
                                  if(!context.mounted) return;
                                  final defPath = File(Uri.parse(defFile).toFilePath()).absolute.path;
                                  if(defPath == controller.openedFile){
                                    final int? line = def["range"]?["start"]?["line"];
                                    if(line != null){
                                      controller.scrollToLine(line);
                                    }
                                  } else {
                                    final int? line = def["range"]?["start"]?["line"];
                                    final activeEditorBloc = context.read<ActiveEditorBloc>();
                                    final currentState = List<ActiveEditor>.from(
                                      activeEditorBloc.state.activeEditors,
                                    );
                            
                                    final existingIndex = currentState.indexWhere(
                                      (item) => File(item.file.path).absolute.path == defPath,
                                    );
                            
                                    if (existingIndex >= 0) {
                                      for (var i = 0; i < currentState.length; i++) {
                                        currentState[i].isActive = i == existingIndex;
                                      }
                                      activeEditorBloc.add(ActiveEditorEvent(currentState));
                            
                                      WidgetsBinding.instance.addPostFrameCallback((_) {
                                        final tabController = widget.tabController;
                                        if (tabController != null && existingIndex < tabController.length) {
                                          tabController.animateTo(existingIndex);
                                        }
                                        if (line != null) {
                                          currentState[existingIndex].controller.scrollToLine(line);
                                        }
                                      });
                                    } else {
                                      final targetFile = File(defPath);
                                      if (!targetFile.existsSync()) return;
                            
                                      for (final item in currentState) {
                                        item.isActive = false;
                                      }
                            
                                      final lang = languages.firstWhere(
                                        (language) => language.extensions.contains(
                                          path.extension(targetFile.path).replaceFirst(".", ""),
                                        ),
                                        orElse: () => languages[0],
                                      );

                                      final config = context.read<ConfigCubit>().state.codeForgeConfig;
                                      LspConfig? lspConfig;
                                      if (config['enableLSP']) {
                                        lspConfig = await activeEditorBloc.getOrStartSharedLspConfig(
                                          languageId: _lspLanguageIdForPath(lang, targetFile.path),
                                          ext: lspServerExtForFilePath(targetFile.path),
                                          executable: lang.lspExecutable,
                                          args: lang.args,
                                        );
                                      }
                            
                                      final newController = CodeForgeController(lspConfig: lspConfig);
                                      await _applyPendingAgenticDiffForFile(newController, targetFile.path);
                                      final newEditor = ActiveEditor(
                                        file: targetFile,
                                        controller: newController,
                                        languageDetails: lang,
                                        undoRedoController: UndoRedoController(),
                                        hscroll: ScrollController(),
                                        vscroll: ScrollController(),
                                        isActive: true,
                                        findController: FindController(newController),
                                      );
                            
                                      currentState.add(newEditor);
                                      activeEditorBloc.add(ActiveEditorEvent(currentState));
                            
                                      final newIndex = currentState.length - 1;
                                      WidgetsBinding.instance.addPostFrameCallback((_) {
                                        final tabController = widget.tabController;
                                        if (tabController != null && newIndex < tabController.length) {
                                          tabController.animateTo(newIndex);
                                        }
                                        if (line != null) {
                                          Future.delayed(const Duration(milliseconds: 100), () {
                                            if (!mounted) return;
                                            newEditor.controller.scrollToLine(line);
                                          });
                                        }
                                      });
                                    }
                                  }
                                }
                              },
                              null,
                              goToDefinitionEnabled,
                            ),
                          ),
                          Tooltip(
                            message: "home key",
                            child: _bottomTool(
                              appTheme.isDark,
                              "Home",
                              controller.pressHomeKey
                            ),
                          ),
                          Tooltip(
                            message: "end key",
                            child: _bottomTool(
                              appTheme.isDark,
                              "End",
                              controller.pressEndKey
                            ),
                          )
                        ],
                      ),
                      Row(
                        children: [
                          Tooltip(
                            message: "move line up",
                            child: _bottomTool(
                              appTheme.isDark,
                              Icons.keyboard_double_arrow_up_outlined,
                              controller.moveLineUp
                            ),
                          ),

                          Tooltip(
                            message: "move line down",
                            child: _bottomTool(
                              appTheme.isDark,
                              Icons.keyboard_double_arrow_down_outlined,
                              controller.moveLineDown
                            ),
                          ),

                          Tooltip(
                            message: "duplicate selection",
                            child: _bottomTool(
                              appTheme.isDark,
                              "Dup",
                              controller.duplicateLine
                            ),
                          ),

                          Tooltip(
                            message: "signature help",
                            child: _bottomTool(
                              appTheme.isDark,
                              Icons.signpost,
                              () => controller.callSignatureHelp(),
                              null,
                              signatureHelpEnabled,
                            ),
                          ),

                          Tooltip(
                            message: "highlight current line",
                            child: _bottomTool(
                              appTheme.isDark,
                              Icons.format_paint,
                              (){
                                final line = controller.getLineAtOffset(controller.selection.extentOffset);
                            
                                if(controller.lineDecorations.any((l) => l.id == line.toString())){
                                  final decoratedId = controller.lineDecorations.singleWhere((l) => l.id == line.toString()).id;
                                  controller.removeLineDecoration(decoratedId);
                                  controller.removeGutterDecoration(decoratedId);
                                  return;
                                }
                            
                                controller.addLineDecoration(
                                  LineDecoration(
                                    id: line.toString(),
                                    startLine: line,
                                    endLine: controller.getLineAtOffset(controller.selection.extentOffset),
                                    type: LineDecorationType.background,
                                    color: Colors.blue.withAlpha(95)
                                  )
                                );
                            
                                controller.addGutterDecoration(
                                  GutterDecoration(
                                    id: line.toString(),
                                    startLine: line,
                                    endLine: controller.getLineAtOffset(controller.selection.extentOffset),
                                    type: GutterDecorationType.dot,
                                    color: Colors.blue
                                  )
                                );
                              }
                            ),
                          )
                        ],
                      )
                    ],
                  ),
                )
              ],
            ),
          ),
        ),
      ],
    );
    
    return SafeArea(
      top: false,
      left: false,
      right: false,
      child: pageContent,
    );
  }

  @override
  bool get wantKeepAlive => true;
}