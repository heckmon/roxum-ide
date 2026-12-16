import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:code_forge/code_forge.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roxum/utils/constants.dart';

class ExtensionManager {
  final CodeForgeController codeController;
  final GlobalKey<ScaffoldMessengerState> messengerKey;

  Process? _process;

  new({
    required this.codeController,
    required this.messengerKey
  });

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
      print(line);
    });

    process.stderr.listen((data) => print(utf8.decode(data)));
    
    process.exitCode.then((exitCode) {
      //TODO
    });

  }

  Future<void> send(Map<String, dynamic> message) async {
    if (_process == null) {
      SnackBar(
        content: Text("Extension server:\nQuick JS is not running!")
      );
      return;
    }

    _process!.stdin.writeln(jsonEncode(message));
    await _process!.stdin.flush();
  }

  void _handleRequest(String line) {
    //TODO
  }
}