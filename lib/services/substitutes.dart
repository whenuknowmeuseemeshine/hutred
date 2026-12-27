import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/track.dart';
import 'meta_clean.dart';
import 'soundcloud_source.dart';
import 'youtube_source.dart';

/// Ищет тот же трек в других местах, когда его источник не играет
/// (видео удалили, закрыли в регионе, YouTube отказал).
///
/// Берём только то, что почти наверняка тот же трек: совпадает название,
/// исполнитель и длительность, и это не ремикс/live/«sped up», если
/// исходный трек не такой.
class Substitutes {
  Substitutes({required this.soundcloud, required this.youtube});

  /// Кто не ответил при последнем поиске («YouTube», «SoundCloud»).
  final Set<String> failed = {};

  final SoundcloudSource soundcloud;
  final YoutubeSource youtube;

  /// Пометки других версий трека.
  // Границы слова — через буквы Юникода: обычный \b не видит кириллицу.
  static final versionWords = RegExp(
    r'(?<![\p{L}\p{N}])(remix|rmx|live|cover|sped\s*up|slowed|nightcore|instrumental|'
    r'karaoke|acoustic|8d|distort(?:ed|ion)|ear\s*rape|earrape|hardstyle|phonk|перегруз\p{L}*|bass\s*boost(?:ed)?|reverb|edit|mashup|минус|караоке|ремикс|'
    r'кавер|акустик\p{L}*|ускоренн\p{L}*|замедленн\p{L}*)(?![\p{L}\p{N}])',
    caseSensitive: false,
    unicode: true,
  );

  static String _norm(String s) => MetaClean.unstyle(s)
      .toLowerCase()
      .replaceAll('ё', 'е')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  static String _titleKey(String title) =>
      _norm(MetaClean.clean(YoutubeSource.searchTitle(title)));

  /// Первый исполнитель: «quandor, yuilfff» → «quandor».
  static String _mainArtist(String artist) => _norm(
      artist.split(RegExp(r'\s*(?:,|&|;|\sfeat\.?\s|\sft\.?\s|\sx\s)\s*', caseSensitive: false)).first);

  static const _translit = {
    'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'д': 'd', 'е': 'e', 'ж': 'zh',
    'з': 'z', 'и': 'i', 'й': 'i', 'к': 'k', 'л': 'l', 'м': 'm', 'н': 'n',
    'о': 'o', 'п': 'p', 'р': 'r', 'с': 's', 'т': 't', 'у': 'u', 'ф': 'f',
    'х': 'h', 'ц': 'c', 'ч': 'ch', 'ш': 'sh', 'щ': 'sh', 'ъ': '', 'ы': 'y',
    'ь': '', 'э': 'e', 'ю': 'yu', 'я': 'ya',
  };

  /// «Платина» и «PLATINA» должны совпасть: всё в латиницу, похожие
  /// написания (kh/h, y/i/j, удвоенные буквы) сводим к одному.
  static String _lat(String s) => s
      .split('')
      .map((c) => _translit[c] ?? c)
      .join()
      .replaceAll('kh', 'h')
      .replaceAll('ck', 'k')
      .replaceAll(RegExp('[yj]'), 'i')
      .replaceAll('w', 'v')
      .replaceAll('x', 'ks')
      .replaceAllMapped(RegExp(r'([a-z])\1+'), (m) => m[1]!);

  static Set<String> _words(String s) =>
      s.split(' ').where((w) => w.isNotEmpty).toSet();

  /// Насколько совпадают слова (0…1): доля слов короткой строки в длинной.
  static double _overlap(String a, String b) {
    final wa = _words(a), wb = _words(b);
    if (wa.isEmpty || wb.isEmpty) return 0;
    final small = wa.length <= wb.length ? wa : wb;
    final big = identical(small, wa) ? wb : wa;
    return small.where(big.contains).length / small.length;
  }

  /// Оценка кандидата или null, если это явно не тот трек.
  /// [loose] — выбирает сам пользователь: терпим другую длину (вступление
  /// в клипе) и лишние слова.
  static double? score(Track original, Track c, {bool loose = false}) {
    final title = _titleKey(original.title);
    final cTitleRaw = c.title;
    final cTitle = _titleKey(cTitleRaw);
    if (title.isEmpty || cTitle.isEmpty) return null;
    // Другая версия трека — не подменяем (если сам трек не такая версия).
    if (!versionWords.hasMatch(original.title) && versionWords.hasMatch(cTitleRaw)) {
      return null;
    }
    final artist = _mainArtist(original.artist);
    // На YouTube исполнитель часто в названии: «Платина — Бетховен».
    final cArtist = _norm(c.artist).replaceAll(RegExp(r'\btopic\b'), '').trim();
    final artistOk = artist.isEmpty ||
        _overlap(_lat(artist), _lat(cArtist)) >= 0.99 ||
        _lat(_norm(cTitleRaw)).contains(_lat(artist));
    if (!artistOk) return null;
    // Название: все слова короткого должны найтись в длинном,
    // а длинное не должно быть сильно длиннее (иначе это другой трек).
    final t = _overlap(_lat(title), _lat(cTitle));
    if (t < 0.99) return null;
    final latTitle = _words(_lat(title)), latArtist = _words(_lat(artist));
    final extra = _words(_lat(cTitle))
        .difference(latTitle)
        .difference(latArtist)
        .length;
    final a = original.durationMs, b = c.durationMs;
    final timed = a != null && b != null && a > 0 && b > 0;
    // Лишние слова в названии («official audio») терпим, только если
    // длительность подтверждает, что это тот же трек.
    if (extra > (loose ? 4 : timed ? 2 : 0)) return null;
    var sc = 2.0 - extra * 0.3;
    if (timed) {
      final diff = (a - b).abs();
      if (diff > (loose ? 45000 : 10000)) return null;
      sc += 1 - diff / 10000;
    }
    return sc;
  }

  /// Залито самим исполнителем (знаем только для SoundCloud).
  static bool isOfficial(Track original, Track c) => switch (c.source) {
        TrackSource.soundcloud =>
          SoundcloudSource.isOfficial(c.uri, original.artist),
        _ => false,
      };

  static double _officialBonus(Track original, Track c) =>
      isOfficial(original, c) ? 0.8 : 0;

  /// До [limit] подмен, лучшие первыми. Исходник сюда не попадает.
  Future<List<Track>> find(Track original,
      {required bool youtubeAllowed,
      bool soundcloudAllowed = true, int limit = 3, bool loose = false}) async {
    failed.clear();
    final query = '${_mainArtist(original.artist)} ${MetaClean.clean(original.title)}'.trim();
    if (query.isEmpty) return const [];
    Future<List<Track>> safe(String from, Future<List<Track>> f) =>
        f.timeout(const Duration(seconds: 10)).catchError((Object e) {
          debugPrint('[Подмена] $from: $e');
          failed.add(from);
          return <Track>[];
        });
    final results = await Future.wait([
      if (soundcloudAllowed) safe('SoundCloud', soundcloud.search(query, limit: loose ? 30 : 10)),
      if (youtubeAllowed) safe('YouTube', youtube.search(query)),
      // Чистый звук с альбома: в обычной выдаче его часто вытесняют клипы.
      if (youtubeAllowed && loose) safe('YouTube', youtube.search('$query official audio')),
    ]);
    final seen = <String>{'${original.source.name}:${original.uri}'};
    final scored = <(Track, double)>[];
    for (final list in results) {
      for (final c in list) {
        if (c.uri.isEmpty || !seen.add('${c.source.name}:${c.uri}')) continue;
        if (c.source != TrackSource.soundcloud && c.source != TrackSource.youtube) continue;
        final s = score(original, c, loose: loose);
        if (s == null) continue;
        scored.add((c, s + _officialBonus(original, c)));
      }
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final (t, _) in scored.take(limit)) t];
  }
}
