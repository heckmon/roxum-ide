import 'dart:async';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:percent_indicator/percent_indicator.dart';
import 'package:roxum/bloc/ui_bloc/ui_bloc.dart';
import 'package:roxum/utils/constants.dart';
import 'home.dart';
import '../../utils/functions.dart';

class StartScreen extends StatefulWidget {
  const StartScreen({super.key});

  @override
  State<StartScreen> createState() => _StartScreenState();
}

class _StartScreenState extends State<StartScreen> {
  double progress = 0.0;
  bool isDone = false;
  
  @override
  void initState() {
    super.initState();
    _safeInitialize();
  }

  Future<void> _safeInitialize() async {
    try {
      await _initializeApp(context);
    } catch (e, stack) {
      debugPrint("Startup error: $e");
      debugPrint("$stack");

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text(
            "Startup failed: $e",
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
    }
  }

  Future<void> _initializeApp(BuildContext context) async {
    await NativeChannel.getExternalMediaDir();
    await NativeChannel.getExternalFilesDir();
    final downdir = Directory(downloadsDir);
    final gitCore = "$binDir/git-core";
    final binDirectory = Directory(binDir);
    final libDirectory = Directory(libDir);
    final gitCoreDir = Directory(gitCore);
    final homeDirectory = Directory(homeDir);
    
    if(!homeDirectory.existsSync()) {
      await homeDirectory.create(recursive: true);
    }

    if (!binDirectory.existsSync()) {
      await binDirectory.create(recursive: true);
    }

    if (!libDirectory.existsSync()) {
      await libDirectory.create(recursive: true);
    }

    if(!gitCoreDir.existsSync()){
      await gitCoreDir.create(recursive: true);
    }

    if (await downdir.exists()) {
      for (final file in downdir.listSync()) {
        if (file is File && file.path.endsWith('.zip')) {
          await file.delete();
        }
      }
    }
    
    await setupFilesDir();
    await setupProjectDir();
    await setupTempDir();
    await ensureCopilotEnabledPrefInitialized();
    await ensureCopilotSignedPrefInitialized();
    if (context.mounted) context.read<CopilotBloc>().add(CopilotAutoInit());

    final sharedPath = await NativeChannel.getLibraryPath();

    final symlinks = [
      {'src': '$sharedPath/libreadline.so', 'dst': '$libDir/libreadline.so.8'},
      {'src': '$sharedPath/libncursesw.so', 'dst': '$libDir/libncursesw.so.6'},
      {'src': '$sharedPath/libcrypto.so', 'dst': '$libDir/libcrypto.so.3'},
      {'src': '$sharedPath/libz.so', 'dst': '$libDir/libz.so.1'},
      {'src': '$sharedPath/libbash.so', 'dst': '$binDir/bash'},
      {'src': '$sharedPath/libbash.so', 'dst': '$binDir/sh'},
      {'src': '$sharedPath/libqjs.so', 'dst': '$binDir/qjs'},
      {'src': '$sharedPath/libgit.so', 'dst': '$binDir/git'},
      {'src': '$sharedPath/libgit-remote-https.so', 'dst': '$gitCore/git-remote-https'},
      {'src': '$sharedPath/libgit-remote-https.so', 'dst': '$gitCore/git-remote-http'},
    ];

    final totalLinks = symlinks.length;
    int completedLinks = 0;

    final alpineFile = File("$alpineRoot/alpine.ext4");
    //TODO
    if(/* !await alpine.exists() */ true) {
      await alpineFile.create(recursive: true);
      final fileSystem = await rootBundle.load('assets/alpine/alpine.ext4.zip');
      final bytes = fileSystem.buffer.asUint8List(
        fileSystem.offsetInBytes,
        fileSystem.lengthInBytes,
      );
      final outFile = File("$alpineRoot/alpine.ext4");
      final archive = ZipDecoder().decodeBytes(bytes);
      await outFile.writeAsBytes(archive.first.content);
    }

    for (final link in symlinks) {
      final dst = link['dst'] as String;
      final src = link['src'] as String;
      final linkFile = Link(dst);
      
      bool needsCreation = true;
      if (linkFile.existsSync()) {
        try {
          final target = linkFile.targetSync();
          if (target == src) {
            needsCreation = false;
          }
        } catch (e) {
          debugPrint("Error: $e");
        }
      }
      
      if (needsCreation) {
        await Process.run(
          "ln",
          ["-sf", src, dst],
          environment: link['env'] as Map<String, String>?,
        );
      }
      completedLinks++;
      setState(() {
        progress = completedLinks / totalLinks;
      });
    }

    if (!File('$certDir/cacert.pem').existsSync()) {
      Directory(certDir).createSync(recursive: true);
      final certBytes = await rootBundle.load('assets/certificates/cacert.pem');
      File('$certDir/cacert.pem').writeAsBytesSync(certBytes.buffer.asUint8List());
    }

    final extSvrDir = Directory(extServerDir);
    if(!extSvrDir.existsSync()) {
      await extSvrDir.create(recursive: true);
    }

    final extEvent = File('$extServerDir/event.js');
    final extHost = File('$extServerDir/extension_host.js');
    final extApi = File('$extServerDir/roxum_api.js');

    if (!await extEvent.exists()) {
      final eventJs = await rootBundle.load('assets/extension/event.js');
      await extEvent.writeAsBytes(eventJs.buffer.asUint8List());
    }

    if (!await extHost.exists()) {
      final extHostJs = await rootBundle.load('assets/extension/extension_host.js');
      await extHost.writeAsBytes(extHostJs.buffer.asUint8List());
    }

    if (!await extApi.exists()) {
      final roxApiJs = await rootBundle.load('assets/extension/roxum_api.js');
      await extApi.writeAsBytes(roxApiJs.buffer.asUint8List());
    }

    //----------------text-ext-----------------
    final testJs = await rootBundle.load('assets/extension/test/extension.js');
    final testManifest = await rootBundle.load('assets/extension/test/package.json');
    (await File('$extensionDir/test_ext/extension.js').create(recursive: true)).writeAsBytesSync(testJs.buffer.asUint8List());
    (await File('$extensionDir/test_ext/package.json').create(recursive: true)).writeAsBytesSync(testManifest.buffer.asUint8List());

    //--------------------------------------------

    try {
      final git = File('$binDir/git');

      if (await git.exists()) {
        final result = await Process.run(
          git.path,
          ["config", "--global", "--add", "safe.directory", "*"],
          environment: gitEnvs(sharedPath),
        );

        if (result.exitCode != 0) {
          debugPrint("Git config failed: ${result.stderr}");
        }
      }
    } catch (e, stack) {
      debugPrint("Skipping git safe.directory config: $e");
      debugPrint("$stack");
    }

    if (!mounted) return;
    setState(() {
      isDone = true;
    });

    Future.delayed(Duration(milliseconds: 10), () {
      if (context.mounted) {
        Navigator.of(context).pushReplacement(PageRouteBuilder(
          pageBuilder: (context, animation, secondaryAnimation) => const Home(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.read<AppThemeCubit>().state.appTheme;
    return Scaffold(
      body: Center(
        child: isDone
          ? const CircularProgressIndicator()
          : SizedBox(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  "Setting things up...",
                  style: TextStyle(
                    color: theme.selectScreenCardTextColor
                  ),
                ),
                const SizedBox(height: 20),
                Align(
                  alignment: Alignment.center,
                  child: SizedBox(
                    width: 300,
                    child: LinearPercentIndicator(
                      progressColor: Colors.blue,
                      percent: progress,
                      lineHeight: 10,
                      barRadius: const Radius.circular(15),
                      padding: EdgeInsets.zero,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  "${(progress * 100).toStringAsFixed(0)}%",
                  style: TextStyle(
                    color: theme.selectScreenCardTextColor
                  ),
                ),
              ],
            ),
          ),
      ),
    );
  }
}
