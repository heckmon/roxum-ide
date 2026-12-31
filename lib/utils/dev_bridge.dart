import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'constants.dart';

enum BridgeStatus { disconnected, connecting, connected, error }

class LogEntry {
  final DateTime time;
  final String level;
  final String text;
  const LogEntry(this.time, this.level, this.text);
}

class DevBridge {
  DevBridge({this.onInstall, this.onUnload});

  final Future<void> Function(String id, List<Map<String, dynamic>> files)? onInstall;
  final Future<void> Function(String id)? onUnload;

  final status = ValueNotifier<BridgeStatus>(BridgeStatus.disconnected);
  final error = ValueNotifier<String?>(null);
  final logs = ValueNotifier<List<LogEntry>>(const []);
  final installed = ValueNotifier<List<String>>(const []);

  WebSocket? _socket;
  static const _maxLogs = 500;

  Future<void> connect({
    required String host,
    required int port,
    required String token,
  }) async {
    await disconnect();
    status.value = BridgeStatus.connecting;
    error.value = null;

    try {
      final socket = await WebSocket.connect('ws://$host:$port').timeout(const Duration(seconds: 5));
      _socket = socket;
      _send({
        'type': 'hello',
        'token': token,
        'apiVersion': 1,
        'appVersion': appVersion,
      });
      socket.listen(
        _onData,
        onDone: () => _onClosed(),
        onError: (Object e) => _fail('$e'),
        cancelOnError: true,
      );
      _log('info', 'Connected to $host:$port, waiting for welcome');
    } catch (e) {
      _fail('$e');
    }
  }

  Future<void> disconnect() async {
    final socket = _socket;
    _socket = null;
    await socket?.close();
    if (status.value != BridgeStatus.disconnected) {
      _log('info', 'Disconnected');
    }
    status.value = BridgeStatus.disconnected;
  }

  void clearLogs() => logs.value = const [];

  Future<void> _onData(dynamic raw) async {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw as String) as Map<String, dynamic>;
    } catch (e) {
      _log('error', 'Bad message from CLI: $e');
      return;
    }

    switch (msg['type']) {
      case 'welcome':
        status.value = BridgeStatus.connected;
        _log('info', 'Session ${msg['session']}');
        break;

      case 'log':
        _log(msg['level']?.toString() ?? 'log', msg['text']?.toString() ?? '');
        break;

      case 'install':
        final id = msg['id'] as String;
        final files = (msg['files'] as List).cast<Map<String, dynamic>>();
        await _runAndReport(id, () async {
          _log('info', 'Installing $id (${files.length} files)');
          await onInstall?.call(id, files);
          installed.value = {...installed.value, id}.toList();
        });
        break;

      case 'unload':
        final id = msg['id'] as String;
        await _runAndReport(id, () async {
          await onUnload?.call(id);
          installed.value = installed.value.where((e) => e != id).toList();
        });
        break;

      default:
        _log('warn', 'Unknown message type: ${msg['type']}');
    }
  }

  Future<void> _runAndReport(String id, Future<void> Function() action) async {
    try {
      await action();
      _send({'type': 'status', 'id': id, 'ok': true});
      _log('info', '$id ready');
    } catch (e) {
      _send({'type': 'status', 'id': id, 'ok': false, 'error': '$e'});
      _log('error', '$id failed: $e');
    }
  }

  void _send(Map<String, dynamic> message) {
    _socket?.add(jsonEncode(message));
  }

  void _onClosed() {
    _socket = null;
    if (status.value != BridgeStatus.disconnected) {
      _log('warn', 'Connection closed');
      status.value = BridgeStatus.disconnected;
    }
  }

  void _fail(String message) {
    _socket = null;
    error.value = message;
    status.value = BridgeStatus.error;
    _log('error', message);
  }

  void _log(String level, String text) {
    final next = [LogEntry(DateTime.now(), level, text), ...logs.value];
    logs.value = next.length > _maxLogs ? next.sublist(0, _maxLogs) : next;
  }
}