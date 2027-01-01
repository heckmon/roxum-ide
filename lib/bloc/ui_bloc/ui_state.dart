part of 'ui_bloc.dart';

class StackState {
  final int stackIndex;
  const StackState({required this.stackIndex});
}

class ConfigState {
  final Map<String, dynamic> codeForgeConfig;
  const ConfigState({
    required this.codeForgeConfig
  });
  ConfigState copyWith({
    double? fontSize,
    Map<String, dynamic>? codeForgeConfig
  }){
    return ConfigState(
      codeForgeConfig: codeForgeConfig ?? this.codeForgeConfig
    );
  }
}

class MenuSearchState {
  final List<LanguageSpec> searchedLangs;
  const MenuSearchState(this.searchedLangs);
}

class FindWordState {
  final String word;
  final bool matchCase, matchWholeWord, isRegex;
  const FindWordState({
    required this.word,
    required this.matchCase,
    required this.matchWholeWord,
    required this.isRegex
  });
}

class WebViewState{
  final bool isMobile;
  final bool isConsole;
  const WebViewState({required this.isMobile,required this.isConsole});
  WebViewState copyWith({bool? isMobile,bool? isConsole}){
    return WebViewState(isMobile: isMobile ?? this.isMobile, isConsole: isConsole ?? this.isConsole);
  } 
}

class ApiState{
  final String method;
  final String? url;
  final Map<String,dynamic>? data;
  final Map<String,String> params, headers, body;
  const ApiState({
    required this.method,
    required this.params,
    required this.headers,
    required this.body,
    this.data,
    this.url
  });
  ApiState copyWith({
    String? method,
    String? url,
    Map<String,dynamic>? data,
    Map<String,String>? params,
    Map<String,String>? headers,
    Map<String,String>? body
  }){
    return ApiState(
      method: method ?? this.method,
      url: url ?? this.url,
      data: data ?? this.data,
      params: params ?? this.params,
      headers: headers ?? this.headers,
      body: body ?? this.body
    );
  }
}

class FolderState {
  final Map<String, bool> folderStates;
  final String? lastUnfoldedFolderPath;

  FolderState(this.folderStates, {this.lastUnfoldedFolderPath});

  FolderState copyWith({
    Map<String, bool>? folderStates,
    String? lastUnfoldedFolderPath,
    bool clearLastUnfoldedFolderPath = false,
  }) {
    return FolderState(
      folderStates ?? this.folderStates,
      lastUnfoldedFolderPath: clearLastUnfoldedFolderPath
          ? null
          : lastUnfoldedFolderPath ?? this.lastUnfoldedFolderPath,
    );
  }
}

class RecentState{
  final List<dynamic> recent;
  RecentState({required this.recent});
}

class AppThemeState{
  final AppTheme appTheme;
  const AppThemeState({required this.appTheme});
}

class ActiveEditorState{
  final List<ActiveEditor> activeEditors;

  ActiveEditorState(this.activeEditors);
}

String _extractCustomModelText(dynamic response) {
  if (response == null) return '';

  if (response is String) return response;

  if (response is List && response.isNotEmpty) {
    return _extractCustomModelText(response.first);
  }

  if (response is Map<String, dynamic>) {
    final candidates = <dynamic>[
      response["choices"]?[0]?["message"]?["content"],
      response["choices"]?[0]?["text"],
      response["content"]?[0]?["text"],
      response["response"],
      response["text"],
      response["message"],
    ];

    for (final candidate in candidates) {
      final text = _extractCustomModelText(candidate).trim();
      if (text.isNotEmpty) return text;
    }
  }

  return response.toString();
}

  Models? _buildExtensionProvider(
    LlmProviderContribution ext,
    String apiKey,
    String modelName,
  ) {
    switch (ext.type) {
      case 'openai-compatible':
        return ExtensionOpenAiProvider(
          baseUrl: ext.baseUrl,
          apiKey: apiKey,
          model: modelName.isNotEmpty ? modelName : (ext.defaultModel ?? ''),
          displayName: ext.displayName,
          extensionKey: ext.key,
        );

      case 'anthropic-messages':
      case 'gemini-function-calling':
      case 'scripted':
        debugPrint(
          '[Roxum] provider "${ext.displayName}" uses type '
          '"${ext.type}" which is not implemented yet',
        );
        return null;

      default:
        debugPrint('[Roxum] unknown provider type: ${ext.type}');
        return null;
    }
  }

Models? _modelFromConfig(Map<String, dynamic> modelConfig) {
  final provider = (modelConfig['provider'] ?? modelConfig['apiProvider'] ?? '').toString();
  final apiKey = (modelConfig['apiKey'] ?? '').toString();
  final modelName = (modelConfig['modelName'] ?? modelConfig['model'] ?? '').toString();

  final ext = ExtensionManager.instance.resolveLlmProvider(provider);
  if (ext != null) {
    return _buildExtensionProvider(ext, apiKey, modelName);
  }

  switch (provider) {
    case 'Gemini': return Gemini(apiKey: apiKey, model: modelName);
    case 'Claude': return Claude(apiKey: apiKey, model: modelName);
    case 'OpenAI': return OpenAI(apiKey: apiKey, model: modelName);
    case 'Grok': return Grok(apiKey: apiKey, model: modelName);
    case 'DeepSeek':return DeepSeek(apiKey: apiKey, model: modelName);
    case 'TogetherAI': return TogetherAi(apiKey: apiKey, model: modelName);
    case 'Perplexity': return Perplexity(apiKey: apiKey, model: modelName);
    case 'OpenRouter': return OpenRouter(apiKey: apiKey, model: modelName);
    case 'FireWorks': return FireWorks(apiKey: apiKey, model: modelName);
    case 'AI/ML API':
      return AimlApi(apiKey: apiKey, model: modelName.isNotEmpty ? modelName : AimlApi.defaultModel);
    case 'Hopscotch':
      return Hopscotch(apiKey: apiKey, model: modelName.isNotEmpty ? modelName : Hopscotch.defaultModel);
    case 'MartLLM':
      return MartLLM(apiKey: apiKey, model: modelName.isNotEmpty ? modelName : MartLLM.defaultModel);
    case 'TrustedRouter':
      return TrustedRouter(apiKey: apiKey, model: modelName.isNotEmpty ? modelName : TrustedRouter.defaultModel);
    case 'Infer':
      return Infer(apiKey: apiKey, model: modelName.isNotEmpty ? modelName : Infer.defaultModel);
    case GmiCloud.providerName:
      return GmiCloud(
        apiKey: apiKey.trim(),
        model: modelName.trim().isEmpty ? GmiCloud.defaultModel : modelName.trim(),
      );
    case 'bf16.ai':
      return Bf16(apiKey: apiKey, model: modelName.isNotEmpty ? modelName : Bf16.defaultModel);
    case 'AI API (aiapi.network)':
      return AiApiNetwork(apiKey: apiKey, model: modelName.isNotEmpty ? modelName : AiApiNetwork.defaultModel);
    case 'LocalLlama':
      final path = (modelConfig['modelPath'] ?? '').toString().trim();
      if (path.isEmpty) return null;
      final displayName = modelName.isNotEmpty ? modelName : path.split('/').last;
      return LocalLlama(
        modelPath: path,
        displayName: displayName,
        threads: (modelConfig['threads'] as num?)?.toInt() ?? 4,
        contextSize: (modelConfig['contextSize'] as num?)?.toInt() ?? 4096,
        gpuLayers: (modelConfig['gpuLayers'] as num?)?.toInt() ?? 0,
      );

    case 'Custom':
      final url = (modelConfig['url'] ?? '').toString().trim();
      if (url.isEmpty) return null;

      ToolCallingMethod parseToolCallingMethod(dynamic value) {
        final raw = value?.toString().trim() ?? '';
        switch (raw) {
          case 'none':
          case 'disabled': return ToolCallingMethod.none;
          case 'openAiCompatible':
          case 'openai':
          case 'open_ai': return ToolCallingMethod.openAiCompatible;
          case 'anthropicMessages':
          case 'anthropic': return ToolCallingMethod.anthropicMessages;
          case 'geminiFunctionCalling':
          case 'gemini': return ToolCallingMethod.geminiFunctionCalling;
          default: return ToolCallingMethod.openAiCompatible;
        }
      }

      final parsedHeaders = <String, String>{};
      final headers = modelConfig['headers'];
      if (headers is Map) {
        headers.forEach((key, value) {
          if (key != null && value != null) {
            parsedHeaders[key.toString()] = value.toString();
          }
        });
      }

      if (apiKey.isNotEmpty && !parsedHeaders.containsKey('Authorization')) {
        parsedHeaders['Authorization'] = 'Bearer $apiKey';
      }

      return CustomModel(
        url: url,
        model: modelName,
        httpMethod: (modelConfig['httpMethod'] ?? 'POST').toString(),
        toolCallingMethod: parseToolCallingMethod(
          modelConfig['toolCallingMethod'],
        ),
        customHeaders: parsedHeaders,
        requestBuilder: (code, instruction) {
          return {
            if (modelName.isNotEmpty) 'model': modelName,
            'messages': [
              {'role': 'system', 'content': instruction},
              {'role': 'user', 'content': code},
            ],
          };
        },
        customParser: (response) {
          return _extractCustomModelText(response);
        },
      );
  }

  return null;
}

class AIState {
  final Map<String, dynamic> config, modelSelected;
  final bool isEnabled, showSuggestionOntap;
  final Models? completionModel, chatModel;

  AIState(
    this.config,
    this.isEnabled,
    this.modelSelected,
    this.showSuggestionOntap
  ) : completionModel = (() {
        if (config.isEmpty || modelSelected.isEmpty || modelSelected['code'] == null || config[modelSelected['code']] == null) {
          return null;
        }
        if (config[modelSelected['code']] is! Map<String, dynamic>) {
          return null;
        }
        return _modelFromConfig(config[modelSelected['code']] as Map<String, dynamic>);
      })(),
      chatModel = (() {
        if (config.isEmpty || modelSelected.isEmpty || modelSelected['chat'] == null || config[modelSelected['chat']] == null) {
          return null;
        }
        if (config[modelSelected['chat']] is! Map<String, dynamic>) {
          return null;
        }
        return _modelFromConfig(config[modelSelected['chat']] as Map<String, dynamic>);
      })();

  Models? chatModelFor(String? selectedId) {
    if (selectedId == null || selectedId.isEmpty || selectedId == modelSelected['chat']) {
      return chatModel;
    }
    final selected = config[selectedId];
    return selected is Map<String, dynamic> ? _modelFromConfig(selected) : null;
  }

  AIState copyWith({
    Map<String, dynamic>? config,
    Map<String, dynamic>? modelSelected,
    bool? isEnabled,
    bool? showSuggestionOntap,
  }) {
    return AIState(
      config ?? this.config,
      isEnabled ?? this.isEnabled,
      modelSelected ?? this.modelSelected,
      showSuggestionOntap ?? this.showSuggestionOntap 
    );
  }
}

class DownloadProgressState {
  final Map<String, double>? downloadProgress;

  DownloadProgressState(this.downloadProgress);
}

class AIChatState {
  final List<AIConversation> aiConversation;

  AIChatState(this.aiConversation);
}

class AIChatUIState {
  final ChatMode chatMode;
  final String promptText;
  final String? selectedModelId;
  final double scrollOffset;
  final bool isGenerating;
  final Map<String, bool> agenticToolSelections;

  const AIChatUIState({
    this.chatMode = ChatMode.ask,
    this.promptText = '',
    this.selectedModelId,
    this.scrollOffset = -1,
    this.isGenerating = false,
    this.agenticToolSelections = const {},
  });

  AIChatUIState copyWith({
    ChatMode? chatMode,
    String? promptText,
    String? selectedModelId,
    double? scrollOffset,
    bool? isGenerating,
    Map<String, bool>? agenticToolSelections,
  }) {
    return AIChatUIState(
      chatMode: chatMode ?? this.chatMode,
      promptText: promptText ?? this.promptText,
      selectedModelId: selectedModelId ?? this.selectedModelId,
      scrollOffset: scrollOffset ?? this.scrollOffset,
      isGenerating: isGenerating ?? this.isGenerating,
      agenticToolSelections:
          agenticToolSelections ?? this.agenticToolSelections,
    );
  }
}

class ChatSessionState {
  final List<ChatSession> sessions;
  final ChatSession? currentSession;
  final bool isLoading;

  ChatSessionState({
    required this.sessions,
    this.currentSession,
    this.isLoading = false,
  });

  ChatSessionState copyWith({
    List<ChatSession>? sessions,
    ChatSession? currentSession,
    bool? isLoading,
    bool clearCurrentSession = false,
  }) => ChatSessionState(
    sessions: sessions ?? this.sessions,
    currentSession: clearCurrentSession ? null : (currentSession ?? this.currentSession),
    isLoading: isLoading ?? this.isLoading,
  );
}

class GitCommitState {
  final String commitMessage;

  GitCommitState({required this.commitMessage});
}

class SearchResultData {
  final String filePath;
  final int lineNumber;
  final String lineContent;
  final String relativePath;

  SearchResultData({
    required this.filePath,
    required this.lineNumber,
    required this.lineContent,
    required this.relativePath,
  });
}

class WorkspaceSearchState {
  final List<SearchResultData> results;
  final String query;
  final bool isSearching;
  final bool matchCase;
  final bool matchWholeWord;
  final bool isRegex;

  WorkspaceSearchState({
    required this.results,
    required this.query,
    required this.isSearching,
    required this.matchCase,
    required this.matchWholeWord,
    required this.isRegex,
  });

  factory WorkspaceSearchState.initial() => WorkspaceSearchState(
    results: [],
    query: '',
    isSearching: false,
    matchCase: false,
    matchWholeWord: false,
    isRegex: false,
  );

  WorkspaceSearchState copyWith({
    List<SearchResultData>? results,
    String? query,
    bool? isSearching,
    bool? matchCase,
    bool? matchWholeWord,
    bool? isRegex,
  }) {
    return WorkspaceSearchState(
      results: results ?? this.results,
      query: query ?? this.query,
      isSearching: isSearching ?? this.isSearching,
      matchCase: matchCase ?? this.matchCase,
      matchWholeWord: matchWholeWord ?? this.matchWholeWord,
      isRegex: isRegex ?? this.isRegex,
    );
  }
}

class DownloadManagerState {
  final Map<int, double> downloadProgress;
  final Map<int, double> extractionProgress;
  final Set<int> extractingItems;
  final Set<int> fullyCompleted;

  DownloadManagerState({
    required this.downloadProgress,
    required this.extractionProgress,
    required this.extractingItems,
    required this.fullyCompleted,
  });

  DownloadManagerState copyWith({
    Map<int, double>? downloadProgress,
    Map<int, double>? extractionProgress,
    Set<int>? extractingItems,
    Set<int>? fullyCompleted,
  }) {
    return DownloadManagerState(
      downloadProgress: downloadProgress ?? this.downloadProgress,
      extractionProgress: extractionProgress ?? this.extractionProgress,
      extractingItems: extractingItems ?? this.extractingItems,
      fullyCompleted: fullyCompleted ?? this.fullyCompleted,
    );
  }

  bool isDownloading(int index) {
    return downloadProgress.containsKey(index) && (downloadProgress[index] ?? 0) < 100.0;
  }

  bool isDownloadComplete(int index) {
    return (downloadProgress[index] ?? 0) >= 100.0;
  }

  bool isExtracting(int index) {
    return extractingItems.contains(index);
  }

  bool isFullyCompleted(int index) {
    return fullyCompleted.contains(index);
  }
}

enum CopilotStatus {
  notInitialized,
  initializing,
  notSignedIn,
  signingIn,
  signedIn,
  notAuthorized,
  error,
}

class CopilotCompletionData {
  final String text;
  final String displayText;
  final String uuid;

  CopilotCompletionData({
    required this.text,
    required this.displayText,
    required this.uuid,
  });
}

class CopilotChatMessage {
  final String role;
  final String content;
  final DateTime timestamp;
  final bool isStreaming;

  CopilotChatMessage({
    required this.role,
    required this.content,
    required this.timestamp,
    this.isStreaming = false,
  });

  Map<String, dynamic> toJson() => {
    'role': role,
    'content': content,
    'timestamp': timestamp.toIso8601String(),
  };

  factory CopilotChatMessage.fromJson(Map<String, dynamic> json) => CopilotChatMessage(
    role: json['role'],
    content: json['content'],
    timestamp: DateTime.parse(json['timestamp']),
  );

  CopilotChatMessage copyWith({
    String? role,
    String? content,
    DateTime? timestamp,
    bool? isStreaming,
  }) {
    return CopilotChatMessage(
      role: role ?? this.role,
      content: content ?? this.content,
      timestamp: timestamp ?? this.timestamp,
      isStreaming: isStreaming ?? this.isStreaming,
    );
  }
}

class CopilotState {
  final CopilotStatus status;
  final String? user;
  final String? error;
  final bool isInitialized;
  final bool isEnabled;
  final bool isLspRunning;
  final bool isLspStarting;
  final CopilotSignInPayload? signInPayload;
  final CopilotCompletionData? currentCompletion;

  CopilotState({
    required this.status,
    this.user,
    this.error,
    this.isInitialized = false,
    this.isEnabled = true,
    this.isLspRunning = false,
    this.isLspStarting = false,
    this.signInPayload,
    this.currentCompletion,
  });

  factory CopilotState.initial() => CopilotState(status: CopilotStatus.notInitialized);

  bool get isSignedIn => status == CopilotStatus.signedIn;
  bool get canUseCompletion => isSignedIn && isEnabled;

  CopilotState copyWith({
    CopilotStatus? status,
    String? user,
    bool clearUser = false,
    String? error,
    bool? isInitialized,
    bool? isEnabled,
    bool? isLspRunning,
    bool? isLspStarting,
    CopilotSignInPayload? signInPayload,
    bool clearSignInPayload = false,
    CopilotCompletionData? currentCompletion,
    bool clearCompletion = false,
  }) {
    return CopilotState(
      status: status ?? this.status,
      user: clearUser ? null : (user ?? this.user),
      error: error,
      isInitialized: isInitialized ?? this.isInitialized,
      isEnabled: isEnabled ?? this.isEnabled,
      isLspRunning: isLspRunning ?? this.isLspRunning,
      isLspStarting: isLspStarting ?? this.isLspStarting,
      signInPayload: clearSignInPayload ? null : (signInPayload ?? this.signInPayload),
      currentCompletion: clearCompletion ? null : (currentCompletion ?? this.currentCompletion),
    );
  }
}

class CopilotChatState {
  final List<CopilotChatMessage> chatMessages;
  final bool isChatStreaming, isFetchingModels, hasFetchedModels;
  final List<Map<String, dynamic>> models;
  final CopilotQuota? quota;
  final String? error;

  CopilotChatState({
    this.chatMessages = const [],
    this.isChatStreaming = false,
    this.isFetchingModels = false,
    this.hasFetchedModels = false,
    this.models = const [],
    this.quota,
    this.error,
  });

  factory CopilotChatState.initial() => CopilotChatState();

  CopilotChatState copyWith({
    List<CopilotChatMessage>? chatMessages,
    bool? isChatStreaming,
    bool? isFetchingModels,
    bool? hasFetchedModels,
    List<Map<String, dynamic>>? models,
    CopilotQuota? quota,
    String? error,
  }) {
    return CopilotChatState(
      chatMessages: chatMessages ?? this.chatMessages,
      isChatStreaming: isChatStreaming ?? this.isChatStreaming,
      isFetchingModels: isFetchingModels ?? this.isFetchingModels,
      hasFetchedModels: hasFetchedModels ?? this.hasFetchedModels,
      models: models ?? this.models,
      quota: quota ?? this.quota,
      error: error,
    );
  }
}

class SSHServersState {
  final List<SSHInfo> serverList;

  const SSHServersState(this.serverList);
}

class TermuxState {
  final SSHPrivateKey? termInfo;

  const TermuxState(this.termInfo);
}

class SelectedTerminalState {
  final int? currentlySelectedID;
  final bool isTermux, isBash;

  const SelectedTerminalState(
    this.currentlySelectedID,
    {
      this.isTermux = false,
      this.isBash = false
    }
  );
}

class SelectedRunEnvironmentState {
  final int? currentRuntimeID;
  final bool isTermux;

  const SelectedRunEnvironmentState(
    this.currentRuntimeID,
    this.isTermux
  );
}

enum LocalLlamaStatus { idle, loading, ready, generating, error }

class LocalLlamaState {
  final LocalLlamaStatus status;
  final String? loadedModelPath;
  final String? loadedModelName;
  final String? error;
  final GpuInfo? gpuInfo;

  const LocalLlamaState({
    this.status = LocalLlamaStatus.idle,
    this.loadedModelPath,
    this.loadedModelName,
    this.error,
    this.gpuInfo,
  });

  bool get isReady => status == LocalLlamaStatus.ready;
  bool get isLoading => status == LocalLlamaStatus.loading;

  LocalLlamaState copyWith({
    LocalLlamaStatus? status,
    String? loadedModelPath,
    String? loadedModelName,
    String? error,
    GpuInfo? gpuInfo,
    bool clearError = false,
  }) => LocalLlamaState(
    status: status ?? this.status,
    loadedModelPath: loadedModelPath ?? this.loadedModelPath,
    loadedModelName: loadedModelName ?? this.loadedModelName,
    error: clearError ? null : (error ?? this.error),
    gpuInfo: gpuInfo ?? this.gpuInfo,
  );
}

class GgufDownloadState {
  final List<GgufDownloadTask> tasks;
  final int? id;

  const GgufDownloadState({
    required this.tasks,
    this.id
  });

  factory GgufDownloadState.initial() => const GgufDownloadState(tasks: [], id: null);

  GgufDownloadState copyWith({List<GgufDownloadTask>? tasks, int? id}) {
    return GgufDownloadState(
      tasks: tasks ?? this.tasks,
      id: id ?? this.id
    );
  }
}

class ExtensionManagerState {
  final ExtensionManager extManager;

  new(this.extManager);
}