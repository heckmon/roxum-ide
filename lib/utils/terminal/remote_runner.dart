import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../bloc/ui_bloc/ui_bloc.dart';
import '../functions.dart';

const _skipDirs = {
  'node_modules', '.git', 'build', 'target', '.dart_tool', '__pycache__',
};

String shellQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";

Future<String> uploadToServer(
  SSHClient client,
  String localRoot, {
  File? onlyFile,
}) async {
  final home = utf8.decode(await client.run(r'printf %s "$HOME"')).trim();
  final remoteDir = p.posix.join(home, 'roxum-projects', p.basename(localRoot));

  final sftp = await client.sftp();
  await _mkdirs(sftp, remoteDir);

  final files = onlyFile != null ? [onlyFile] : await _projectFiles(localRoot);

  for (final file in files) {
    final rel = p.relative(file.path, from: localRoot).replaceAll(r'\', '/');
    final remotePath = p.posix.join(remoteDir, rel);
    await _mkdirs(sftp, p.posix.dirname(remotePath));
    final handle = await sftp.open(
      remotePath,
      mode: SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.truncate,
    );
    await handle.write(file.openRead().map(Uint8List.fromList));
    await handle.close();
  }

  sftp.close();
  return remoteDir;
}

Future<void> _mkdirs(SftpClient sftp, String dir) async {
  var acc = '';
  for (final part in p.posix.split(dir)) {
    if (part == '/') {
      acc = '/';
      continue;
    }
    acc = p.posix.join(acc, part);
    try {
      await sftp.mkdir(acc);
    } catch (_) {}
  }
}

Future<List<File>> _projectFiles(String root) async {
  return Directory(root)
    .list(recursive: true)
    .where((e) => e is File && !p.split(e.path).any(_skipDirs.contains))
    .cast<File>()
    .toList();
}

String remoteCommand({
  required String extension,
  required String fileName,
  required String remoteDir,
  required String fallback,
  bool isCargo = false,
}) {
  final cd = 'cd ${shellQuote(remoteDir)}';
  final base = p.basenameWithoutExtension(fileName);
  final file = shellQuote(fileName);

  if (isCargo) return '$cd && cargo run --release';

  switch (extension) {
    case '.c':
      return '$cd && gcc $file -o $base.out && ./$base.out';
    case '.cpp':
    case '.cc':
    case '.c++':
      return '$cd && g++ $file -o $base.out && ./$base.out';
    case '.java':
      return '$cd && javac $file && java $base';
    case '.kt':
    case '.kts':
      return '$cd && kotlinc $file -include-runtime -d $base.jar && java -jar $base.jar';
    case '.ts':
      return '$cd && tsc $file && node $base.js';
    case '.zig':
      return '$cd && zig run $file';
    case '.go':
      return '$cd && go run $file';
    case '.rs':
      return '$cd && rustc $file -o $base.out && ./$base.out';
    default:
      return '$cd && $fallback $file';
  }
}

Future<void> runOnSshServer(
  BuildContext context, {
  required int serverId,
  required String rootDir,
  required String filePath,
  required String extension,
  required String fallbackCommand,
  bool isCargo = false,
}) async {
  final server = context
    .read<SSHServersCubit>()
    .state
    .serverList
    .where((s) => s.id == serverId)
    .firstOrNull;

  if (server == null || server.client == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Server is not connected.')),
    );
    return;
  }

  final remoteDir = await uploadToServer(
    server.client!,
    rootDir,
    onlyFile: isCargo ? null : File(filePath),
  );
  if (!context.mounted) return;

  final command = remoteCommand(
    extension: extension,
    fileName: p.basename(filePath),
    remoteDir: remoteDir,
    fallback: fallbackCommand,
    isCargo: isCargo,
  );

  runCodeInServer(
    context,
    command,
    rootDir,
    false,
    serverId,
    remoteDir: remoteDir,
  );
}