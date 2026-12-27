import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/track.dart';

/// Понятная ошибка для экрана поиска.
String explainError(Object? error, int? status) {
  if (status == 451) {
    return 'Сайт ограничил доступ по местоположению (код 451).';
  }
  if (status == 403 || status == 429) {
    return 'Сайт не пустил приложение (код $status). '
        'Попробуй позже или смени источник.';
  }
  if (status != null) return 'Сайт ответил ошибкой $status.';
  return 'Не получилось связаться с сайтом. Проверь интернет. ($error)';
}

/// Поиск по mp3party.net — тот же разбор страницы, что в poisk.py.
/// В приложении такой трек — «по ссылке» (TrackSource.url), как у Audius.
class Mp3PartySource {
  Mp3PartySource({http.Client? client}) : _http = client ?? http.Client();

  final http.Client _http;
  static const _host = 'mp3party.net';
  static const _headers = {'User-Agent': 'PoiskMp3party/1.0 (personal search app)'};

  /// Открывающий тег и текст сразу за ним.
  static final _tag = RegExp(r'''<[a-zA-Z](?:[^>"']|"[^"]*"|'[^']*')*>([^<]*)''');
  static final _attr = RegExp(r'''([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');
  static final _time = RegExp(r'^(?:(\d+):)?(\d{1,2}):(\d{2})$');

  /// Трек с mp3party? (по ссылке на звук)
  static bool isMp3Party(Track t) => t.source == TrackSource.url && _isSiteUrl(t.uri);

  /// Сайт не пускает (VPN в другой стране) или не отдаёт файлы — перенос
  /// несколько минут его не спрашивает, а сразу ищет в других местах.
  static DateTime? _pausedUntil;
  static int _deadFiles = 0;
  static bool get paused => _pausedUntil?.isAfter(DateTime.now()) ?? false;
  static void _pause() => _pausedUntil = DateTime.now().add(const Duration(minutes: 5));

  /// Очередь переноса: не чаще запроса в полторы секунды.
  static Future<void> _turn = Future.value();

  /// Поиск для переноса: по очереди и с перерывом, если сайт не отвечает.
  Future<List<Track>> searchQueued(String query) async {
    if (paused) return const [];
    await (_turn = _turn.then(
        (_) => Future<void>.delayed(const Duration(milliseconds: 1500))));
    if (paused) return const [];
    return search(query);
  }

  /// Для переноса: файл есть? Три раза подряд нет — раздача у сайта лежит.
  Future<bool> checkFile(Track t) async {
    final ok = await hasAudio(t.uri, client: _http);
    _deadFiles = ok ? 0 : _deadFiles + 1;
    if (_deadFiles >= 3) {
      _deadFiles = 0;
      _pause();
    }
    return ok;
  }

  /// По ссылке правда звук? Вместо файла сайт иногда присылает текст
  /// «failed to get file info» с кодом 200 и типом audio/mpeg.
  static Future<bool> hasAudio(String uri, {http.Client? client}) async {
    final c = client ?? http.Client();
    try {
      final res = await c
          .send(http.Request('GET', Uri.parse(uri))..headers.addAll(_headers))
          .timeout(const Duration(seconds: 10));
      // Берём только первый кусок: на нём загрузка и обрывается.
      final head = await res.stream
          .firstWhere((part) => part.isNotEmpty)
          .timeout(const Duration(seconds: 10));
      return res.statusCode == 200 && looksLikeAudio(head);
    } catch (_) {
      return false;
    } finally {
      if (client == null) c.close();
    }
  }

  /// В начале звукового файла есть двоичные байты, в тексте и HTML — нет.
  static bool looksLikeAudio(List<int> head) =>
      head.take(16).any((b) => b < 9 || b > 126);

  Future<List<Track>> search(String query, {int limit = 30}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final http.Response res;
    try {
      res = await _http
          .get(Uri.https(_host, '/search', {'q': q}), headers: _headers)
          .timeout(const Duration(seconds: 12));
    } catch (e) {
      throw SourceException(explainError(e, null));
    }
    if (res.statusCode != 200) {
      if (const [403, 429, 451].contains(res.statusCode)) _pause();
      throw SourceException(explainError(null, res.statusCode));
    }
    return parse(utf8.decode(res.bodyBytes, allowMalformed: true))
        .take(limit)
        .toList();
  }

  /// Треки со страницы поиска. Без ссылки на звук трек не сыграть — пропускаем.
  static List<Track> parse(String page) {
    final rows = <String, _Row>{};
    _Row? row;
    for (final tag in _tag.allMatches(page)) {
      final attrs = {
        for (final a in _attr.allMatches(tag.group(0)!))
          a.group(1)!.toLowerCase(): _unescape(a.group(2) ?? a.group(3) ?? ''),
      };
      final classes = (attrs['class'] ?? '').split(RegExp(r'\s+'));
      final id = attrs['data-js-id'] ?? '';
      if (classes.contains('track__user-panel') && RegExp(r'^\d+$').hasMatch(id)) {
        final next = _Row(
          id,
          (attrs['data-js-artist-name'] ?? '').trim(),
          (attrs['data-js-song-title'] ?? '').trim(),
        );
        // Один трек бывает на странице дважды — берём первый.
        rows.putIfAbsent(id, () => next);
        row = next;
      } else if (row != null &&
          classes.contains('js-download') &&
          attrs['data-track-id'] == row.id) {
        row.download = attrs['data-download-url'] ?? '';
      } else if (row != null && classes.contains('track__info-item')) {
        row.durationMs ??= _duration(tag.group(1)!.trim());
      }
    }
    return [
      for (final r in rows.values)
        if (r.title.isNotEmpty && _isSiteUrl(r.download))
          Track(
            id: Track.newId(),
            title: r.title,
            artist: r.artist.isEmpty ? Track.unknownArtist : r.artist,
            source: TrackSource.url,
            uri: r.download,
            durationMs: r.durationMs,
            addedAt: DateTime.now(),
          ),
    ];
  }

  static bool _isSiteUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        (uri.host == _host || uri.host.endsWith('.$_host'));
  }

  static int? _duration(String text) {
    final m = _time.firstMatch(text);
    if (m == null) return null;
    return Duration(
      hours: int.parse(m.group(1) ?? '0'),
      minutes: int.parse(m.group(2)!),
      seconds: int.parse(m.group(3)!),
    ).inMilliseconds;
  }

  static String _unescape(String s) => s
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');

  void dispose() => _http.close();
}

class _Row {
  _Row(this.id, this.artist, this.title);
  final String id;
  final String artist;
  final String title;
  String download = '';
  int? durationMs;
}

class SourceException implements Exception {
  SourceException(this.message);
  final String message;

  @override
  String toString() => message;
}
