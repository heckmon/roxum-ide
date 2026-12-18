import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:roxum/l10n/app_localizations.dart';
import 'package:roxum/utils/extension_manager.dart';
import 'bloc/repo_bloc/repo_bloc.dart';
import 'bloc/ui_bloc/ui_bloc.dart';
import 'ui/pages/start_screen.dart';
import 'ui/widgets/system_edge_gesture_guard.dart';
import 'utils/functions.dart';
import 'utils/themes.dart';
import 'terminal/terminal.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await migrateSharedStorageRoots();
  final recent = await getRecent();
  final appTheme = await getAppTheme();
  final codeForgeConfig = await getCodeForgeConfig();
  final aiConfig = await getAiConfig();
  final modelSelected = await getModelSelected();
  final sshServerList = await SSHInfo.getSavedSSHServers();
  final termuxInfo = await TermuxCubit.getSavedTermuxInfo();

  runApp(
    MainApp(
      recent: recent,
      appTheme: appTheme,
      codeForgeConfig: codeForgeConfig,
      aiConfig: aiConfig,
      modelSelected: modelSelected,
      sshSServerList: sshServerList,
      termuxInfo: termuxInfo,
    )
  );
}

class MainApp extends StatefulWidget {
  final String recent, appTheme, codeForgeConfig, aiConfig, modelSelected;
  final List<SSHInfo> sshSServerList;
  final SSHPrivateKey? termuxInfo;
  const MainApp({
      super.key,
      required this.recent,
      required this.appTheme,
      required this.codeForgeConfig,
      required this.aiConfig,
      required this.modelSelected,
      required this.sshSServerList,
      required this.termuxInfo
    });

  @override
  State<MainApp> createState() => _MainAppState();
}

class _MainAppState extends State<MainApp> {
  static const MethodChannel _systemUiChannel = MethodChannel('roxum/system_ui');
  late final ExtensionManager extensionManager;

  @override
  void initState() {
    super.initState();
    unawaited(_configureSystemUi());
    extensionManager = ExtensionManager(context: context, messengerKey: messengerKey);
  }

  @override
  void dispose() {
    extensionManager.stop();
    super.dispose();
  }

  Future<void> _configureSystemUi() async {
    try {
      await _systemUiChannel.invokeMethod<void>('enableImmersiveNavigation');
      return;
    } catch (error, stackTrace) {
      debugPrint('Failed to configure system UI: $error\n$stackTrace');
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => ExtensionCubit(ExtensionManagerState(extensionManager))),
        BlocProvider(create: (_) => ConfigBloc(codeForgeConfig: jsonDecode(widget.codeForgeConfig))),
        BlocProvider(create: (_) => FolderBloc()),
        BlocProvider(create: (_) => GitCommitBloc()),
        BlocProvider(create: (_) => RecentCubit(RecentState(recent: jsonDecode(widget.recent)))),
        BlocProvider(create: (_) => AppThemeBloc(appTheme: themeMap[widget.appTheme]!)),
        BlocProvider(create: (_) => WebViewBloc()),
        BlocProvider(create: (_) => MenuSearchBloc()),
        BlocProvider(create: (_) => DownloadManagerBloc()),
        BlocProvider(create: (_) => PackageCatalogCubit()),
        BlocProvider(create: (_) => GithubAuthCubit()),
        BlocProvider(create: (_) => ChatSessionBloc()..add(LoadChatSessions())),
        BlocProvider(create: (_) => GeneralBloc({"autoSave": jsonDecode(widget.codeForgeConfig)['autoSave'] as bool})),
        BlocProvider(create: (_) => CopilotBloc()),
        BlocProvider(create: (_) => CopilotChatBloc()),
        BlocProvider(create: (_) => LocalLlamaBloc()),
        BlocProvider(create: (_) => GgufDownloadCubit()),
        BlocProvider(create: (_) => SSHServersCubit(widget.sshSServerList)),
        BlocProvider(create: (_) => TermuxCubit(widget.termuxInfo)),
        BlocProvider(create: (_) => CurrentlySelectedTerminalCubit()),
        BlocProvider(create: (_) => SelectedRuntimeEnvironmentCubit()),
        BlocProvider(create: (_) => TerminalSessionBloc(
          initialFontSize: ((){
            try {
              final raw = context.read<ConfigBloc>().state.codeForgeConfig['terminalFontSize'];
              if (raw is num) return raw.toDouble();
              if (raw is String) return double.tryParse(raw) ?? 14.0;
            } catch (_) {}
            return 14.0;
          })()
        )),
        BlocProvider(create: (context) => AIBloc(
          jsonDecode(widget.aiConfig),
          jsonDecode(widget.codeForgeConfig)['isAIEnabled'] as bool,
          jsonDecode(widget.modelSelected),
          jsonDecode(widget.codeForgeConfig)['manualCompletion'] as bool,
          copilotBloc: context.read<CopilotBloc>(),
        )),
      ],
      child: BlocBuilder<AppThemeBloc, AppThemeState>(
        builder: (context, appThemeState) {
          context.read<GgufDownloadCubit>().onTaskCompleted = (task) async {
            final result = await GgufModel.registerGgufModelWithAI(task);
            if (context.mounted) {
              context.read<AIBloc>().add(AIConfigEvent(result.aiConfig));
              context.read<AIBloc>().add(ModelSelectEvent(result.modelSelected));
              context.read<GgufDownloadCubit>().markTaskRegistered(task.taskId);
            }
          };
          return MaterialApp(
            onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
            scaffoldMessengerKey: messengerKey,
            theme: ThemeData(
              progressIndicatorTheme: progressTheme,
              popupMenuTheme: appThemeState.appTheme.popupBtnTheme,
              scaffoldBackgroundColor: appThemeState.appTheme.scaffoldBg,
              appBarTheme: appThemeState.appTheme.appBarTheme,
              listTileTheme: appThemeState.appTheme.tileTheme,
              cardTheme: appThemeState.appTheme.cardTheme.data,
              textSelectionTheme: const TextSelectionThemeData(
                selectionHandleColor: Colors.blue,
              ),
            ),

            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],

            supportedLocales: AppLocalizations.supportedLocales,

            builder: (context, child) {
              final content = child ?? const SizedBox.shrink();
              if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
                return content;
              }
              return SystemEdgeGestureGuard(child: content);
            },

            home: SafeArea(
              top: false,
              child: const StartScreen()
            ),
          );
        },
      ),
    );
  }
}
