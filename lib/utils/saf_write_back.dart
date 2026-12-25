import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SafWriteBack with WidgetsBindingObserver {
  SafWriteBack._();
  static final SafWriteBack instance = SafWriteBack._();
  static const _prefsKey = 'saf_write_back_v1';
  static const _saf = MethodChannel('roxum/saf');
  final Map<String, String> _uris = {};
  final Set<String> _dirty = {};
  Timer? _timer;
  bool _observing = false;

  Future<void> loadFor(String projectRoot) async {
    final f = File('$projectRoot/.roxum_manifest.json');
    if (f.existsSync()) {
      final decoded = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      for (final e in decoded.entries) {
        _uris[e.key] = e.value as String;
      }
      await _persist();
    }
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(_uris));
  }

  Future<void> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return;
    _uris
      ..clear()
      ..addAll((jsonDecode(raw) as Map<String, dynamic>).cast<String, String>());
  }

  Future<void> register(String localPath, String uri) async {
    _uris[localPath] = uri;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(_uris));
  }

  void markDirty(String localPath) {
    if (!_uris.containsKey(localPath)) return;
    _dirty.add(localPath);
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 1), flush);
  }

  Future<void> flush() async {
    _timer?.cancel();
    final pending = _dirty.toList();
    _dirty.clear();
    for (final localPath in pending) {
      try {
        await _saf.invokeMethod('syncImportedItem', {
          'sourceUri': _uris[localPath],
          'localPath': localPath,
          'isDirectory': false,
        });
      } catch (e) {
        debugPrint('Write-back failed for $localPath: $e');
        _dirty.add(localPath);
      }
    }
    if (_dirty.isNotEmpty) {
      _timer = Timer(const Duration(seconds: 5), flush);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      flush();
    }
  }
}