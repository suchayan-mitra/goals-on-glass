import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'drive.dart';

const scope = 'https://www.googleapis.com/auth/drive.file';
const folderScope = 'https://www.googleapis.com/auth/drive.readonly';
const _webId = String.fromEnvironment('ANDROID_WEB_CLIENT_ID');
const _iosId = String.fromEnvironment('IOS_CLIENT_ID');
const _tvId = String.fromEnvironment('TV_CLIENT_ID');
const _tvSecret = String.fromEnvironment('TV_CLIENT_SECRET');

class PhoneLogin {
  PhoneLogin({String? iosClientId}) : iosId = iosClientId ?? _iosId;
  final String iosId;
  bool get configured => Platform.isIOS ? iosId.isNotEmpty : _webId.isNotEmpty;
  final _login = GoogleSignIn.instance;
  static Future<void>? _init;
  GoogleSignInAccount? _user;
  String? get email => _user?.email;

  Future<String> authorize() async {
    if (!configured) {
      throw const SyncProblem('Drive is disabled in this build.');
    }
    await (_init ??= _login.initialize(
      clientId: Platform.isIOS ? iosId : null,
      serverClientId: Platform.isAndroid ? _webId : null,
    ));
    final account = _user ??= await _login.authenticate(
      scopeHint: const [scope],
    );
    final client = account.authorizationClient;
    final auth =
        await client.authorizationForScopes(const [scope]) ??
        await client.authorizeScopes(const [scope]);
    return auth.accessToken;
  }

  /// Requested only from the explicit photo-folder action on a phone.
  Future<String> authorizeFolder() async {
    final client = _user?.authorizationClient;
    if (client == null) throw const SyncProblem('Sign in to Drive first.');
    final grant =
        await client.authorizationForScopes(const [folderScope]) ??
        await client.authorizeScopes(const [folderScope]);
    return grant.accessToken;
  }

  Future<void> signOut() async {
    if (_user != null) await _login.signOut();
    _user = null;
  }
}

class DevicePrompt {
  const DevicePrompt(this.url, this.code);
  final String url, code;
}

/// Only for TV and limited-input devices. The user's refresh token stays on the TV.
class TvLogin {
  TvLogin(this.httpClient, {this.id = _tvId, this.secret = _tvSecret});
  final http.Client httpClient;
  final String id, secret;
  final _storage = const FlutterSecureStorage();
  static const _key = 'goals.drive.refresh.v1';
  bool get configured => id.isNotEmpty && secret.isNotEmpty;
  Future<bool> connected() async =>
      configured && await _storage.containsKey(key: _key);
  String? _access;
  DateTime _expires = DateTime(1970);
  String _remember(Map<String, dynamic> result) {
    _expires = DateTime.now().add(
      Duration(seconds: (result['expires_in'] as int? ?? 0) - 90),
    );
    return _access = result['access_token'] as String;
  }

  Future<void> forget() {
    _access = null;
    return _storage.delete(key: _key);
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, String> data,
  ) async {
    final r = await httpClient
        .post(
          Uri.https('oauth2.googleapis.com', path),
          body: {'client_id': id, ...data},
        )
        .timeout(const Duration(seconds: 20));
    if (r.statusCode >= 500) {
      throw const SyncProblem('Google is unavailable. Try again later.');
    }
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  Future<String?> pair(
    void Function(DevicePrompt) show,
    bool Function() cancelled,
  ) async {
    if (!configured) {
      throw const SyncProblem('Drive is disabled in this build.');
    }
    final prompt = await _post('/device/code', {'scope': scope});
    if (prompt['device_code'] == null) {
      throw const SyncProblem(
        'Could not start pairing. Check TV client setup.',
      );
    }
    if (cancelled()) return null;
    show(DevicePrompt(prompt['verification_url'], prompt['user_code']));
    final expiry = DateTime.now().add(Duration(seconds: prompt['expires_in']));
    var delay = (prompt['interval'] as int?) ?? 5;
    while (DateTime.now().isBefore(expiry)) {
      await Future<void>.delayed(Duration(seconds: delay));
      if (cancelled()) return null;
      final result = await _post('/token', {
        'client_secret': secret,
        'device_code': prompt['device_code'],
        'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
      });
      if (cancelled()) return null;
      if (result['error'] == 'authorization_pending') continue;
      if (result['error'] == 'slow_down') {
        delay += 5;
        continue;
      }
      if (result['refresh_token'] is! String ||
          result['access_token'] is! String) {
        throw const SyncProblem('Pairing expired or was declined. Try again.');
      }
      await _storage.write(key: _key, value: result['refresh_token']);
      return _remember(result);
    }
    throw const SyncProblem('Pairing expired. Request a new code.');
  }

  Future<String> token() async {
    if (_access != null && DateTime.now().isBefore(_expires)) return _access!;
    final refresh = await _storage.read(key: _key);
    if (refresh == null) {
      throw const SyncProblem('Connect Google Drive on this TV.');
    }
    final data = await _post('/token', {
      'client_secret': secret,
      'refresh_token': refresh,
      'grant_type': 'refresh_token',
    });
    if (data['access_token'] is! String) {
      throw const SyncProblem('Reconnect Google Drive on this TV.');
    }
    return _remember(data);
  }
}
