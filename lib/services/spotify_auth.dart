import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'local_profile.dart';

/// «Войти через Spotify» — чтобы читать свои плейлисты целиком.
///
/// С февраля 2026 Spotify отдаёт треки плейлиста только его владельцу,
/// поэтому без входа Hutred видит лишь первые 100 треков (из виджета).
/// Вход по PKCE: нужен только Client ID, секрет в приложении не хранится.
///
/// В приложении Spotify (developer.spotify.com) должны быть адреса возврата:
///   http://127.0.0.1:43821/callback  — компьютер
///   hutred://spotify-callback        — телефон
class SpotifyAuth extends ChangeNotifier {
  static const _port = 43821;
  static const desktopRedirect = 'http://127.0.0.1:$_port/callback';
  static const mobileRedirect = 'hutred://spotify-callback';
  static const _scopes = 'playlist-read-private playlist-read-collaborative';

  /// Ответ Spotify на телефоне приходит ссылкой hutred://spotify-callback
  /// (её ловит DeepLinks и передаёт сюда).
  static SpotifyAuth? instance;

  SpotifyAuth() {
    instance = this;
  }

  String? _clientId;
  String? _access;
  String? _refresh;
  DateTime _expires = DateTime.fromMillisecondsSinceEpoch(0);
  String? _name;
  Completer<Uri>? _waiting;

  bool get signedIn => _refresh != null;
  String? get userName => _name;

  static bool get _desktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
  static String get redirectUri => _desktop ? desktopRedirect : mobileRedirect;

  String? _userId;

  /// Вход в Spotify — свой у каждого аккаунта Hutred на этом устройстве.
  Future<File> _file() => LocalProfile.file('spotify_auth', _userId);

  Future<void> switchUser(String? userId) async {
    if (userId == _userId) return;
    _userId = userId;
    await load();
  }

  Future<void> load({String? userId}) async {
    if (userId != null) _userId = userId;
    _access = null;
    _refresh = null;
    _name = null;
    _clientId = null;
    notifyListeners();
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return;
      _clientId = j['client'] as String?;
      _refresh = j['refresh'] as String?;
      _name = j['name'] as String?;
      notifyListeners();
    } catch (e) {
      debugPrint('[Spotify вход] $e');
    }
  }

  Future<void> _save() async {
    try {
      await (await _file()).writeAsString(jsonEncode({
        'client': _clientId,
        'refresh': _refresh,
        'name': _name,
      }));
    } catch (_) {}
  }

  static String _random(int n) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final r = Random.secure();
    return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  }

  /// Ответ пришёл ссылкой (телефон).
  bool handleLink(Uri uri) {
    if (uri.scheme != 'hutred' || uri.host != 'spotify-callback') return false;
    final w = _waiting;
    if (w != null && !w.isCompleted) w.complete(uri);
    return true;
  }

  /// Открыть страницу входа Spotify и дождаться ответа.
  Future<void> signIn(String clientId) async {
    if (clientId.trim().isEmpty) {
      throw Exception('Нет Client ID Spotify: админ задаёт его в «Ключи Spotify»');
    }
    final verifier = _random(64);
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    final state = _random(24);
    final redirect = redirectUri;
    final auth = Uri.https('accounts.spotify.com', '/authorize', {
      'client_id': clientId,
      'response_type': 'code',
      'redirect_uri': redirect,
      'code_challenge_method': 'S256',
      'code_challenge': challenge,
      'scope': _scopes,
      'state': state,
    });

    HttpServer? server;
    final done = _waiting = Completer<Uri>();
    try {
      if (_desktop) {
        // На компьютере Spotify возвращает в браузер на 127.0.0.1 —
        // там нас ждёт маленький локальный сервер.
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
        server.listen((req) async {
          if (req.uri.path != '/callback') {
            req.response.statusCode = 404;
            await req.response.close();
            return;
          }
          req.response.headers.contentType = ContentType.html;
          req.response.write('<!doctype html><meta charset="utf-8"><title>Hutred</title>'
              '<body style="font-family:sans-serif;background:#111;color:#eee;'
              'display:grid;place-items:center;height:100vh;margin:0">'
              '<h2>Готово — можно вернуться в Hutred</h2></body>');
          await req.response.close();
          if (!done.isCompleted) done.complete(req.uri);
        });
      }
      if (!await launchUrl(auth, mode: LaunchMode.externalApplication)) {
        throw Exception('Не открылся браузер');
      }
      final back = await done.future.timeout(const Duration(minutes: 5),
          onTimeout: () => throw Exception('Вход не завершён — попробуй ещё раз'));
      final q = back.queryParameters;
      if (q['state'] != state) throw Exception('Ответ Spotify не совпал — попробуй ещё раз');
      final err = q['error'];
      if (err != null) {
        throw Exception(err == 'access_denied' ? 'Вход отменён' : 'Spotify: $err');
      }
      final code = q['code'];
      if (code == null) throw Exception('Spotify не вернул код входа');

      final res = await http.post(Uri.https('accounts.spotify.com', '/api/token'), body: {
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': redirect,
        'client_id': clientId,
        'code_verifier': verifier,
      }).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        throw Exception('Spotify не выдал вход (код ${res.statusCode}). '
            'Проверь адрес возврата и что твой аккаунт добавлен в приложение Spotify');
      }
      _clientId = clientId;
      _take(jsonDecode(res.body) as Map<String, dynamic>);
      await _loadName();
      await _save();
      notifyListeners();
    } finally {
      _waiting = null;
      await server?.close(force: true);
    }
  }

  void _take(Map<String, dynamic> j) {
    _access = j['access_token'] as String?;
    final r = j['refresh_token'] as String?;
    if (r != null) _refresh = r;
    final ttl = (j['expires_in'] as num?)?.toInt() ?? 3600;
    _expires = DateTime.now().add(Duration(seconds: ttl - 60));
  }

  Future<void> _loadName() async {
    try {
      final res = await http.get(Uri.https('api.spotify.com', '/v1/me'),
          headers: {'Authorization': 'Bearer $_access'}).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final j = jsonDecode(utf8.decode(res.bodyBytes));
        _name = (j['display_name'] as String?) ?? (j['id'] as String?);
      }
    } catch (_) {}
  }

  /// Действующий токен (обновляется сам) или null, если вход не выполнен.
  Future<String?> token() async {
    if (_refresh == null || _clientId == null) return null;
    if (_access != null && DateTime.now().isBefore(_expires)) return _access;
    final res = await http.post(Uri.https('accounts.spotify.com', '/api/token'), body: {
      'grant_type': 'refresh_token',
      'refresh_token': _refresh!,
      'client_id': _clientId!,
    }).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      // Вход отозвали или он устарел — просим войти заново.
      if (res.statusCode == 400 || res.statusCode == 401) await signOut();
      return null;
    }
    _take(jsonDecode(res.body) as Map<String, dynamic>);
    await _save();
    return _access;
  }

  Future<void> signOut() async {
    _access = null;
    _refresh = null;
    _name = null;
    await _save();
    notifyListeners();
  }
}
