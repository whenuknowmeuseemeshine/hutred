import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:http/http.dart' as http;

import '../config.dart';

/// Сервер-посредник Hutred (свой сервер, например на Oracle Cloud).
/// Через него ходят те, у кого YouTube, SoundCloud или Spotify заблокированы:
/// приложение просит сервер скачать трек, и тот отдаёт его потоком.
/// Пускает только вошедших в Hutred и только к музыкальным сервисам.
class HutredRelay {
  HutredRelay._();

  /// Адрес сервера (раздаёт админ через общие настройки), например
  /// https://1-2-3-4.sslip.io. null — посредника нет.
  static String? url;

  /// Токен входа в Hutred — по нему сервер понимает, что это свой.
  static String? Function() token = () => null;

  /// auto — только если напрямую не пускает; always — всегда; off — никогда.
  static String Function() mode = () => 'auto';

  static bool get available {
    final u = url;
    return u != null && u.isNotEmpty && mode() != 'off' && token() != null;
  }

  /// Группы сайтов, которые переключаются вместе: ссылки на звук YouTube
  /// привязаны к адресу, с которого их получили.
  static String _group(String host) {
    final h = host.toLowerCase();
    bool any(List<String> ds) => ds.any((d) => h == d || h.endsWith('.$d'));
    if (any(['youtube.com', 'youtu.be', 'googlevideo.com', 'ytimg.com', 'googleapis.com'])) {
      return 'youtube';
    }
    if (any(['soundcloud.com', 'sndcdn.com', 'soundcloud.cloud'])) return 'soundcloud';
    if (any(['spotify.com', 'scdn.co', 'spotifycdn.com'])) return 'spotify';
    return h;
  }

  static bool _relayable(String host) {
    final g = _group(host);
    return g == 'youtube' || g == 'soundcloud' || g == 'spotify';
  }

  /// Сайты, которые в этот запуск уже не открылись напрямую.
  static final Set<String> _blocked = {};

  /// Сколько запросов прошло через посредника (для настроек).
  static int used = 0;

  static bool via(Uri u) =>
      available && _relayable(u.host) && (mode() == 'always' || _blocked.contains(_group(u.host)));

  /// Страна, из которой пользователь сейчас выходит в интернет (по IP;
  /// с VPN — страна VPN). null — не узнали.
  static String? country;
  static Future<void>? _region;

  static DateTime? _checkedAt;

  /// Где пользователь выходит в интернет: из России музыкальные сервисы сразу
  /// идут через сервер, с VPN в другую страну — напрямую (и с запасным путём).
  /// Проверяем при запуске, при каждом возвращении в приложение (не чаще раза
  /// в минуту) и раз в 10 минут, пока играет музыка: VPN на телефоне включают
  /// и выключают на ходу, а приложение неделями не перезапускается.
  static Future<void> detectRegion({bool force = false}) {
    final fresh = _checkedAt != null &&
        DateTime.now().difference(_checkedAt!) < const Duration(minutes: 1);
    if (_region != null && (!force || fresh)) return _region!;
    return _region = () async {
      String? c;
      try {
        final r = await http
            .get(Uri.https('api.country.is', '/'))
            .timeout(const Duration(seconds: 5));
        final j = jsonDecode(r.body);
        if (j is Map && j['country'] is String) c = j['country'] as String;
      } catch (_) {}
      if (c == null) {
        try {
          final r = await http
              .get(Uri.https('ipinfo.io', '/country'))
              .timeout(const Duration(seconds: 5));
          final t = r.body.trim();
          if (r.statusCode == 200 && t.length == 2) c = t;
        } catch (_) {}
      }
      _checkedAt = DateTime.now();
      if (c == null) {
        debugPrint('[Посредник] страна выхода: не узнал, оставляю ${country ?? '—'}');
        return;
      }
      final was = country;
      country = c;
      if (was != c) debugPrint('[Посредник] страна выхода: ${was ?? '—'} → $c');
      if (c == 'RU') {
        _blocked.addAll(const ['youtube', 'soundcloud', 'spotify']);
      } else if (was == 'RU') {
        // Включили VPN: снова пробуем напрямую — так быстрее.
        _blocked.clear();
      }
    }();
  }

  /// Пора ли перепроверить страну (вызывается при загрузке трека).
  static void maybeRecheck() {
    if (_checkedAt == null ||
        DateTime.now().difference(_checkedAt!) > const Duration(minutes: 10)) {
      unawaited(detectRegion(force: true));
    }
  }

  static AppLifecycleListener? _life;

  /// Перепроверять страну, когда пользователь возвращается в приложение.
  static void watchLifecycle() {
    _life ??= AppLifecycleListener(onResume: () => unawaited(detectRegion(force: true)));
  }

  /// Звук этого сервиса лучше сразу просить у сервера: пользователь в России
  /// или сервис уже не открылся напрямую в этот запуск.
  static bool preferServer(String group) =>
      available && (mode() == 'always' || country == 'RU' || _blocked.contains(group));

  /// Последняя ошибка сервера при скачивании звука (для сообщения пользователю).
  static String? lastMediaError;

  /// Сервер сам скачивает звук (yt-dlp) и отдаёт файлом: kind — 'yt' (id видео
  /// YouTube) или 'sc' (id трека SoundCloud). Файл кладём по пути pathFor(ext).
  /// null — сервера нет или он не смог.
  static Future<File?> fetchMedia(String kind, String id, String Function(String ext) pathFor) async {
    if (!available) return null;
    final uri = Uri.parse('${url!.replaceAll(RegExp(r'/+$'), '')}/$kind')
        .replace(queryParameters: {'id': id});
    final client = http.Client();
    File? tmp;
    try {
      final req = http.Request('GET', uri)..headers.addAll(headers(const {}));
      // Первый раз сервер качает сам — до пары минут; дальше — из его кэша.
      final res = await client.send(req).timeout(const Duration(seconds: 200));
      if (res.statusCode != 200) {
        final body = await res.stream.bytesToString().catchError((_) => '');
        lastMediaError = res.statusCode == 401
            ? 'сервер не пустил — войди в аккаунт Hutred заново'
            : 'сервер: ${body.isEmpty ? 'код ${res.statusCode}' : body}';
        debugPrint('[Посредник] $kind $id: $lastMediaError');
        return null;
      }
      final type = res.headers['content-type'] ?? '';
      final ext = type.contains('webm')
          ? 'webm'
          : type.contains('ogg')
              ? 'opus'
              : type.contains('mpeg')
                  ? 'mp3'
                  : 'm4a';
      final target = File(pathFor(ext));
      tmp = File('${target.path}.server');
      final sink = tmp.openWrite();
      try {
        await res.stream.timeout(const Duration(seconds: 60)).pipe(sink);
      } finally {
        await sink.close().catchError((_) {});
      }
      if (await tmp.length() < 1024) throw Exception('пустой файл');
      final done = await tmp.rename(target.path);
      used++;
      lastMediaError = null;
      debugPrint('[Посредник] $kind $id: звук с сервера (${await done.length()} байт)');
      return done;
    } catch (e) {
      lastMediaError = 'сервер: $e';
      debugPrint('[Посредник] $kind $id: $e');
      try {
        if (tmp != null && await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return null;
    } finally {
      client.close();
    }
  }

  static void markBlocked(Uri u) {
    if (_blocked.add(_group(u.host))) {
      debugPrint('[Посредник] ${u.host} напрямую не открывается — дальше через сервер');
    }
  }

  static Uri wrap(Uri target) =>
      Uri.parse('${url!.replaceAll(RegExp(r'/+$'), '')}/r')
          .replace(queryParameters: {'u': target.toString()});

  static Map<String, String> headers(Map<String, String> original) {
    final out = Map<String, String>.of(original);
    final auth = out.remove('Authorization') ?? out.remove('authorization');
    if (auth != null) out['x-spotify-auth'] = auth;
    out['apikey'] = HutredConfig.supabaseAnonKey;
    final t = token();
    if (t != null) out['x-hutred-user'] = t;
    return out;
  }

  static final Set<String> _warmed = {};

  /// Попросить сервер заранее скачать звук следующих треков ([['sc', id],
  /// ['yt', id]]): когда до них дойдёт очередь, сервер отдаст их сразу.
  static Future<void> warm(List<List<String>> items) async {
    if (!available) return;
    final fresh = [
      for (final it in items)
        if (_warmed.add('${it[0]}:${it[1]}')) it,
    ];
    if (fresh.isEmpty) return;
    try {
      await http
          .post(Uri.parse('${url!.replaceAll(RegExp(r'/+$'), '')}/sign'),
              headers: {...headers(const {}), 'content-type': 'application/json'},
              body: jsonEncode({'items': fresh}))
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      for (final it in fresh) {
        _warmed.remove('${it[0]}:${it[1]}');
      }
    }
  }

  /// Проверка сервера: работает ли и сколько через него прошло.
  static Future<Map<String, dynamic>?> health() async {
    final u = url;
    if (u == null || u.isEmpty) return null;
    try {
      final r = await http
          .get(Uri.parse('${u.replaceAll(RegExp(r'/+$'), '')}/health'))
          .timeout(const Duration(seconds: 6));
      if (r.statusCode != 200) return null;
      return {'ok': true, 'body': r.body};
    } catch (_) {
      return null;
    }
  }
}

/// HTTP-клиент, который сам уходит через посредника, если сайт заблокирован.
class RelayClient extends http.BaseClient {
  RelayClient([http.Client? inner]) : _inner = inner ?? http.Client();
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final u = request.url;
    if (HutredRelay.via(u)) return _sendViaRelay(request);
    if (!HutredRelay.available || !HutredRelay._relayable(u.host)) {
      return _inner.send(request);
    }
    // Авто: пробуем напрямую; не открылось — через посредника.
    final copy = _copyable(request);
    try {
      final r = await _inner.send(request).timeout(const Duration(seconds: 12));
      if (r.statusCode == 451) {
        HutredRelay.markBlocked(u);
        if (copy != null) return _sendViaRelay(copy);
      }
      return r;
    } on Object catch (e) {
      final network = e is SocketException ||
          e is HandshakeException ||
          e is TimeoutException ||
          e is http.ClientException ||
          e is HttpException;
      if (!network || copy == null) rethrow;
      HutredRelay.markBlocked(u);
      return _sendViaRelay(copy);
    }
  }

  /// Запрос, который можно отправить ещё раз (без потокового тела).
  http.Request? _copyable(http.BaseRequest r) {
    if (r is http.Request) {
      return http.Request(r.method, r.url)
        ..headers.addAll(r.headers)
        ..bodyBytes = r.bodyBytes
        ..followRedirects = r.followRedirects;
    }
    if (r.contentLength == 0 || r.method == 'GET' || r.method == 'HEAD') {
      return http.Request(r.method, r.url)..headers.addAll(r.headers);
    }
    return null;
  }

  Future<http.StreamedResponse> _sendViaRelay(http.BaseRequest r) {
    final copy = _copyable(r) ?? http.Request(r.method, r.url);
    final out = http.Request(copy.method, HutredRelay.wrap(r.url))
      ..headers.addAll(HutredRelay.headers(copy.headers))
      ..bodyBytes = copy.bodyBytes;
    HutredRelay.used++;
    return _inner.send(out);
  }

  @override
  void close() => _inner.close();
}
