import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

enum BridgeStatus { disconnected, connecting, connected, error }

class LogEntry {
  final DateTime time;
  final String level;
  final String text;
  const LogEntry(this.time, this.level, this.text);
}

class DevBridge {
  DevBridge({this.onInstall, this.onUnload, this.onDisconnected});

  final Future<void> Function(String id, List<Map<String, dynamic>> files)? onInstall;
  final Future<void> Function(String id)? onUnload;
  final Future<void> Function()? onDisconnected;

  final status = ValueNotifier<BridgeStatus>(BridgeStatus.disconnected);
  final error = ValueNotifier<String?>(null);
  final logs = ValueNotifier<List<LogEntry>>(const []);
  final installed = ValueNotifier<List<String>>(const []);

  String? lastHost;
  int? lastPort;
  String? lastToken;

  WebSocket? _socket;
  int _generation = 0;
  static const _maxLogs = 500;

  Future<void> connect({
    required String host,
    required int port,
    required String token,
  }) async {
    await disconnect();
    final generation = ++_generation;

    lastHost = host;
    lastPort = port;
    lastToken = token;
    status.value = BridgeStatus.connecting;
    error.value = null;

    try {
      final socket = await WebSocket.connect('ws://$host:$port')
          .timeout(const Duration(seconds: 5));

      if (generation != _generation) {
        await socket.close();
        return;
      }

      _socket = socket;
      _send({
        'type': 'hello',
        'token': token,
        'apiVersion': 1,
        'appVersion': 'dev',
      });
      socket.listen(
        _onData,
        onDone: _onClosed,
        onError: (Object e) => _fail('$e'),
        cancelOnError: true,
      );
      _log('info', 'Connected to $host:$port, waiting for welcome');
    } catch (e) {
      if (generation == _generation) _fail('$e');
    }
  }

  Future<void> disconnect() async {
    _generation++;
    final socket = _socket;

    if (socket == null) {
      if (status.value != BridgeStatus.disconnected) {
        status.value = BridgeStatus.disconnected;
      }
      return;
    }

    _socket = null;
    status.value = BridgeStatus.disconnected;
    _log('info', 'Disconnected');
    await socket.close();
    await _cleanup();
  }

  Future<void> unloadExtension(String id) async {
    try {
      await onUnload?.call(id);
      installed.value = installed.value.where((e) => e != id).toList();
      _log('info', '$id unloaded');
    } catch (e) {
      _log('error', 'unload $id failed: $e');
    }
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
          if (!installed.value.contains(id)) {
            installed.value = [...installed.value, id];
          }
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
    if (_socket == null) return;
    _socket = null;
    _log('warn', 'Connection closed');
    status.value = BridgeStatus.disconnected;
    unawaited(_cleanup());
  }

  void _fail(String message) {
    final hadSession = _socket != null;
    _socket = null;
    error.value = message;
    status.value = BridgeStatus.error;
    _log('error', message);
    if (hadSession) unawaited(_cleanup());
  }

  Future<void> _cleanup() async {
    installed.value = const [];
    try {
      await onDisconnected?.call();
      _log('info', 'Dev extensions unloaded');
    } catch (e) {
      _log('error', 'Failed to unload dev extensions: $e');
    }
  }

  void _log(String level, String text) {
    final next = [LogEntry(DateTime.now(), level, text), ...logs.value];
    logs.value = next.length > _maxLogs ? next.sublist(0, _maxLogs) : next;
  }
}