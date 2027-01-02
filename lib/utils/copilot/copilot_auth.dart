import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../constants.dart';

enum AuthStatus { signedIn, notSignedIn, notAuthorized, unknown }

class CopilotAuthException implements Exception {
  final String message, code;
  const CopilotAuthException(this.message, {this.code = 'error'});
  
  @override
  String toString() => message;
}

class DeviceCode {
  final String deviceCode, userCode, verificationUri;
  final int expiresIn, interval;
  const DeviceCode({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUri,
    required this.expiresIn,
    required this.interval,
  });
}

class CopilotAuth {
  static const clientId = 'Iv1.b507a08c87ecfe98';
  static const oauthTokenKey = 'copilot_oauth_token';
  static const userKey = 'copilot_user';
  static const _secure = FlutterSecureStorage();
  static const _tokenEndpoint = 'https://api.github.com/copilot_internal/v2/token';

  static Map<String, dynamic> _json(http.Response res) {
    final body = jsonDecode(res.body);
    if (body is Map<String, dynamic>) return body;
    throw CopilotAuthException('Unexpected response (${res.statusCode})');
  }

  static Future<DeviceCode> requestDeviceCode() async {
    final res = await http.post(
      Uri.parse('https://github.com/login/device/code'),
      headers: {'Accept': 'application/json'},
      body: {'client_id': clientId, 'scope': 'read:user'},
    ).timeout(const Duration(seconds: 15));
    final j = _json(res);
    if (res.statusCode != 200 || j['device_code'] == null) {
      throw CopilotAuthException('Could not start GitHub login (${res.statusCode})');
    }
    return DeviceCode(
      deviceCode: j['device_code'] as String,
      userCode: j['user_code'] as String,
      verificationUri: j['verification_uri'] as String,
      expiresIn: (j['expires_in'] as num).toInt(),
      interval: (j['interval'] as num).toInt(),
    );
  }

  static Future<String> pollForOAuthToken(
    DeviceCode code, {
    bool Function()? isCancelled,
  }) async {
    var interval = code.interval;
    final deadline = DateTime.now().add(Duration(seconds: code.expiresIn));

    while (DateTime.now().isBefore(deadline)) {
      if (isCancelled?.call() ?? false) {
        throw const CopilotAuthException('Sign-in cancelled', code: 'cancelled');
      }
      await Future.delayed(Duration(seconds: interval));

      final res = await http.post(
        Uri.parse('https://github.com/login/oauth/access_token'),
        headers: {'Accept': 'application/json'},
        body: {
          'client_id': clientId,
          'device_code': code.deviceCode,
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
        },
      ).timeout(const Duration(seconds: 15));
      final j = _json(res);

      final token = j['access_token'] as String?;
      if (token != null && token.isNotEmpty) return token;

      switch (j['error']) {
        case 'authorization_pending':
          continue;
        case 'slow_down':
          interval += 5;
          continue;
        case 'expired_token':
          throw const CopilotAuthException('The code expired. Try again.');
        case 'access_denied':
          throw const CopilotAuthException('Access denied on GitHub.');
        default:
          throw CopilotAuthException(
            (j['error_description'] as String?) ?? 'Login failed',
          );
      }
    }
    throw const CopilotAuthException('The code expired. Try again.');
  }

  static Future<String> exchangeForCopilotToken(String oauthToken) async {
    final res = await http
        .get(
          Uri.parse(_tokenEndpoint),
          headers: {
            'Authorization': 'token $oauthToken',
            'Accept': 'application/json',
            'X-GitHub-Api-Version': '2025-04-01',
            'User-Agent': 'Roxum/$appVersion',
          },
        )
        .timeout(const Duration(seconds: 15));

    if (res.statusCode == 401) {
      throw const CopilotAuthException('Session expired', code: 'unauthenticated');
    }
    if (res.statusCode == 403) {
      throw const CopilotAuthException(
        'This GitHub account has no Copilot access',
        code: 'notAuthorized',
      );
    }
    final j = _json(res);
    final token = j['token'] as String?;
    if (res.statusCode != 200 || token == null || token.isEmpty) {
      throw CopilotAuthException('Token exchange failed (${res.statusCode})');
    }
    return token;
  }

  static Future<String> fetchLogin(String oauthToken) async {
    final res = await http.get(
      Uri.parse('https://api.github.com/user'),
      headers: {
        'Authorization': 'Bearer $oauthToken',
        'Accept': 'application/vnd.github+json',
      },
    );
    if (res.statusCode != 200) return '';
    return (jsonDecode(res.body)['login'] as String?) ?? '';
  }

  static Future<void> writeLspConfig({
    required String configDir,
    required String user,
    required String oauthToken,
  }) async {
    final dir = Directory('$configDir/github-copilot');
    await dir.create(recursive: true);
    final data = {
      'github.com:$clientId': {
        'user': user,
        'oauth_token': oauthToken,
        'githubAppId': clientId,
      },
    };
    await File('${dir.path}/apps.json').writeAsString(jsonEncode(data));
  }

  static Future<void> saveSignIn({
    required String oauthToken,
    required String user,
  }) async {
    await _secure.write(key: oauthTokenKey, value: oauthToken);
    await _secure.write(key: userKey, value: user);
  }

  static Future<String?> readUser() => _secure.read(key: userKey);

  static Future<void> clearSignIn({required String configDir}) async {
    await _secure.delete(key: oauthTokenKey);
    await _secure.delete(key: userKey);
    for (final name in ['apps.json', 'hosts.json']) {
      final f = File('$configDir/github-copilot/$name');
      if (await f.exists()) await f.delete();
    }
  }

  static Future<AuthStatus> checkStatus() async {
    final oauth = await _secure.read(key: oauthTokenKey);
    if (oauth == null || oauth.isEmpty) return AuthStatus.notSignedIn;
    try {
      await exchangeForCopilotToken(oauth);
      return AuthStatus.signedIn;
    } on CopilotAuthException catch (e) {
      return switch (e.code) {
        'unauthenticated' => AuthStatus.notSignedIn,
        'notAuthorized' => AuthStatus.notAuthorized,
        _ => AuthStatus.unknown,
      };
    } catch (_) {
      return AuthStatus.unknown;
    }
  }
}