import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../bloc/ui_bloc/ui_bloc.dart';
import '../../utils/dev_bridge.dart';
import '../../utils/themes.dart';

class ExtensionDebugger extends StatefulWidget {
  final DevBridge bridge;

  const ExtensionDebugger({super.key, required this.bridge});

  @override
  State<ExtensionDebugger> createState() => _ExtensionDebuggerState();
}

class _ExtensionDebuggerState extends State<ExtensionDebugger> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _token;
  String? _formError;

  @override
  void initState() {
    super.initState();
    final b = widget.bridge;
    _host = TextEditingController(text: b.lastHost ?? '');
    _port = TextEditingController(text: '${b.lastPort ?? 7878}');
    _token = TextEditingController(text: b.lastToken ?? '');
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _toggleConnection() async {
    final bridge = widget.bridge;
    final status = bridge.status.value;

    if (status == BridgeStatus.connected || status == BridgeStatus.connecting) {
      await bridge.disconnect();
      return;
    }

    final port = int.tryParse(_port.text.trim());
    final host = _host.text.trim();
    final token = _token.text.trim();

    setState(() {
      _formError = null;
      if (host.isEmpty) {
        _formError = 'Enter the address of the machine running roxum-dev.';
      } else if (port == null || port < 1 || port > 65535) {
        _formError = 'Port must be between 1 and 65535.';
      } else if (token.isEmpty) {
        _formError = 'Enter the token printed by roxum-dev.';
      }
    });
    if (_formError != null) return;

    await bridge.connect(host: host, port: port!, token: token);
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bridge = widget.bridge;
    final appTheme = context.read<AppThemeCubit>().appTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Extension debugger')),
      body: AnimatedBuilder(
        animation: Listenable.merge([bridge.status, bridge.error, bridge.installed, bridge.logs]),
        builder: (context, _) {
          final status = bridge.status.value;
          final connected = status == BridgeStatus.connected;
          final busy = status == BridgeStatus.connecting;

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _Card(
                appTheme: appTheme,
                title: 'Connection',
                trailing: _StatusChip(status: status),
                children: [
                  TextField(
                    style: TextStyle(
                      color: appTheme.selectScreenCardTextColor
                    ),
                    cursorColor: Colors.blue.shade600,
                    controller: _host,
                    enabled: !connected && !busy,
                    decoration: InputDecoration(
                      labelText: 'Dev server address',
                      hintText: 'eg: 192.168.1.20',
                      border: OutlineInputBorder(),
                      focusedBorder: OutlineInputBorder(
                        borderSide: BorderSide(
                          color: Colors.blue
                        )
                      ),
                      labelStyle: TextStyle(
                        color: appTheme.selectScreenCardTextColor.withAlpha(200)
                      ),
                      hintStyle: TextStyle(
                        color: appTheme.selectScreenCardTextColor.withAlpha(150)
                      )
                    ),
                    keyboardType: TextInputType.url,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      SizedBox(
                        width: 110,
                        child: TextField(
                          cursorColor: Colors.blue.shade600,
                          style: TextStyle(
                            color: appTheme.selectScreenCardTextColor
                          ),
                          controller: _port,
                          enabled: !connected && !busy,
                          decoration: InputDecoration(
                            labelText: 'Port',
                            border: OutlineInputBorder(),
                            focusedBorder: OutlineInputBorder(
                              borderSide: BorderSide(
                                color: Colors.blue
                              )
                            ),
                            labelStyle: TextStyle(
                              color: appTheme.selectScreenCardTextColor.withAlpha(200)
                            ),
                            hintStyle: TextStyle(
                              color: appTheme.selectScreenCardTextColor.withAlpha(150)
                            )
                          ),
                          keyboardType: TextInputType.number,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          cursorColor: Colors.blue.shade600,
                          style: TextStyle(
                            color: appTheme.selectScreenCardTextColor
                          ),
                          controller: _token,
                          enabled: !connected && !busy,
                          decoration: InputDecoration(
                            labelText: 'Token',
                            border: OutlineInputBorder(),
                            focusedBorder: OutlineInputBorder(
                              borderSide: BorderSide(
                                color: Colors.blue
                              )
                            ),
                            labelStyle: TextStyle(
                              color: appTheme.selectScreenCardTextColor.withAlpha(200)
                            ),
                            hintStyle: TextStyle(
                              color: appTheme.selectScreenCardTextColor.withAlpha(150)
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_formError != null) ...[
                    const SizedBox(height: 8),
                    Text(_formError!, style: const TextStyle(color: Colors.redAccent)),
                  ],
                  if (bridge.error.value != null) ...[
                    const SizedBox(height: 8),
                    Text(bridge.error.value!, style: const TextStyle(color: Colors.redAccent)),
                  ],
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: .circular(5)
                      ),
                      foregroundColor: Colors.white,
                      backgroundColor: Colors.blue.shade600
                    ),
                    onPressed: busy ? null : _toggleConnection,
                    icon: Icon(connected || busy ? Icons.link_off : Icons.link),
                    label: Text(connected || busy ? 'Disconnect' : 'Connect'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _Card(
                appTheme: appTheme,
                title: 'Dev extensions',
                children: [
                  if (bridge.installed.value.isEmpty)
                    Text(
                      'Nothing installed yet. Run `roxum-dev` and save a file.',
                      style: TextStyle(
                          color: appTheme.selectScreenCardTextColor.withAlpha(200)
                        ),
                    )
                  else
                    for (final id in bridge.installed.value)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.extension),
                        title: Text(id),
                        titleTextStyle: TextStyle(
                          color: appTheme.selectScreenCardTextColor
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.stop_circle_outlined),
                          tooltip: 'Unload',
                          onPressed: connected ? () => bridge.unloadExtension(id) : null,
                        ),
                      ),
                ],
              ),
              const SizedBox(height: 16),
              _Card(
                appTheme: appTheme,
                title: 'Setup the development machine',
                children: [
                  const _Step(1, 'Initialize the extension project.'),
                  _CommandBox(
                    'npx @roxum/extension-sdk init <project name>',
                    onCopy: _copy,
                  ),
                  const _Step(2, 'Go to the project directory and install the dependecies.'),
                  _CommandBox(
                    'cd <project name>\n'
                    'npm i',
                    onCopy: _copy,
                  ),
                  const _Step(3, 'Start the dev server. It prints a token. Paste it in the token field.'),
                  _CommandBox('npx roxum-dev --port 7878', onCopy: _copy),
                  const _Step(4,
                    'Make sure to connect the phone and your development machine in the same network,\n'
                    'and get the IP address of the development machine and paste it the above field.'
                  ),
                  _CommandBox(
                    '# windows\n'
                    'ipconfig\n'
                    '\n'
                    '# Linux\n'
                    'ifconfig',
                    onCopy: _copy),
                  const _Step(5, 'Press Connect.'),
                  const _Step(6, 'File changes are automatically hot reloaded, no need to reinstall the extension.'),
                  const SizedBox(height: 8),
                  const Text(
                    'Dev extensions have the same permissions as installed ones. '
                    'Only connect to machines you trust.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _Card(
                title: 'Logs',
                appTheme: appTheme,
                trailing: IconButton(
                  icon: Icon(Icons.delete_outline, color: Colors.red.shade900),
                  tooltip: 'Clear',
                  onPressed: bridge.clearLogs,
                ),
                children: [
                  SizedBox(
                    height: 260,
                    child: bridge.logs.value.isEmpty
                      ? const Center(child: Text('No logs yet'))
                      : ListView.builder(
                          itemCount: bridge.logs.value.length,
                          itemBuilder: (context, i) => _LogLine(bridge.logs.value[i]),
                        ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final Widget? trailing;
  final AppTheme appTheme;
  
  const _Card({
    required this.title,
    required this.children,
    required this.appTheme,
    this.trailing
  });


  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: DefaultTextStyle(
          style: TextStyle(
            color: appTheme.selectScreenCardTextColor
          ),
          child: Column(
            crossAxisAlignment: .start,
            spacing: 5,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 18
                      )
                    ),
                  ),
                  ?trailing,
                ],
              ),
              const SizedBox(height: 12),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final BridgeStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      BridgeStatus.connected => ('Connected', Colors.green),
      BridgeStatus.connecting => ('Connecting…', Colors.amber),
      BridgeStatus.error => ('Error', Colors.red),
      BridgeStatus.disconnected => ('Offline', Colors.grey),
    };
    return Chip(
      label: Text(label, style: TextStyle(fontSize: 14, color: Colors.white)),
      padding: .zero,
      backgroundColor: color,
      visualDensity: VisualDensity.compact,
      side: BorderSide(color: color),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.number, this.text);

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Text('$number. $text'),
    );
  }
}

class _CommandBox extends StatelessWidget {
  const _CommandBox(this.command, {required this.onCopy});

  final String command;
  final void Function(String) onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              command,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.copy, size: 18),
            tooltip: 'Copy',
            onPressed: () => onCopy(command),
          ),
        ],
      ),
    );
  }
}

class _LogLine extends StatelessWidget {
  const _LogLine(this.entry);

  final LogEntry entry;

  @override
  Widget build(BuildContext context) {
    final color = switch (entry.level) {
      'error' => Colors.redAccent,
      'warn' => Colors.amber,
      'info' => Colors.lightBlueAccent,
      _ => null,
    };
    final t = entry.time;
    final stamp =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text(
        '$stamp [${entry.level}] ${entry.text}',
        style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: color),
      ),
    );
  }
}