import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/track.dart';

class DzArtist {
  DzArtist({required this.id, required this.name, this.picture, this.fans = 0, this.albums = 0});
  final int id;
  final String name;
  final String? picture;
  final int fans;
  final int albums;
}

class DzAlbum {
  DzAlbum({
    required this.id,
    required this.title,
    this.cover,
    this.released,
    this.type = 'album',
    this.tracks = 0,
    this.artist = '',
    this.artistId,
    this.spotifyId,
  });

  /// Релиз из Spotify (в Deezer его ещё нет).
  final String? spotifyId;
  final String artist;
  final String? artistId;
  final int id;
  final String title;
  final String? cover;
  final DateTime? released;

  /// album, single, ep, compile.
  final String type;
  final int tracks;

  String get typeLabel => switch (type) {
        'single' => 'Сингл',
        'ep' => 'EP',
        'compile' => 'Сборник',
        _ => 'Альбом',
      };
}

/// Каталог Deezer: открытый и без ключей — фото исполнителя, популярное,
/// альбомы, похожие. Треки играют так же, как найденные через поиск.
class DeezerCatalog {
  static final http.Client _http = http.Client();
  static final Map<String, Object?> _cache = {};

  static Future<Object?> _get(String path, [Map<String, String>? q]) async {
    final uri = Uri.https('api.deezer.com', path, q);
    final key = uri.toString();
    if (_cache.containsKey(key)) return _cache[key];
    final res = await _http.get(uri).timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) throw Exception('Deezer ответил ${res.statusCode}');
    final j = jsonDecode(utf8.decode(res.bodyBytes));
    if (j is Map && j['error'] != null) throw Exception('Deezer: ${j['error']}');
    _cache[key] = j;
    return j;
  }

  /// Забыть ответы (для проверки новых релизов).
  static void forget(String pathPart) => _cache.removeWhere((k, _) => k.contains(pathPart));

  static List<Map> _data(Object? j) =>
      j is Map ? (j['data'] as List? ?? const []).whereType<Map>().toList() : const [];

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll('ё', 'е')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

  /// Исполнитель по имени: точное совпадение, иначе самый популярный из найденных.
  static Future<DzArtist?> findArtist(String name) async {
    final list = _data(await _get('/search/artist', {'q': name, 'limit': '10'}));
    if (list.isEmpty) return null;
    final key = _norm(name);
    final exact = list.where((a) => _norm('${a['name']}') == key).toList()
      ..sort((a, b) => ((b['nb_fan'] as num?) ?? 0).compareTo((a['nb_fan'] as num?) ?? 0));
    final a = exact.isNotEmpty ? exact.first : null;
    if (a == null) return null;
    return _artist(a);
  }

  static DzArtist _artist(Map a) => DzArtist(
        id: (a['id'] as num).toInt(),
        name: '${a['name'] ?? ''}',
        picture: (a['picture_xl'] ?? a['picture_big'] ?? a['picture_medium']) as String?,
        fans: (a['nb_fan'] as num?)?.toInt() ?? 0,
        albums: (a['nb_album'] as num?)?.toInt() ?? 0,
      );

  static Track _track(Map it, {Map? album}) {
    final al = it['album'] is Map ? it['album'] as Map : (album ?? const {});
    final ar = it['artist'] is Map ? it['artist'] as Map : const {};
    return Track(
      id: Track.newId(),
      title: '${it['title'] ?? ''}',
      artist: '${ar['name'] ?? ''}',
      album: '${al['title'] ?? ''}',
      source: TrackSource.spotify,
      uri: 'deezer:${it['id']}',
      durationMs: (it['duration'] as num?) == null ? null : ((it['duration'] as num) * 1000).toInt(),
      artworkUrl: (al['cover_xl'] ?? al['cover_big'] ?? al['cover_medium']) as String?,
      coverChecked: true,
      addedAt: DateTime.now(),
    );
  }

  static Map<int, String>? _genreNames;

  /// Жанры исполнителя по его альбомам (самые частые, до двух).
  static Future<List<String>> artistGenres(String name) async {
    final a = await findArtist(name);
    if (a == null) return const [];
    _genreNames ??= {
      for (final g in _data(await _get('/genre')))
        (g['id'] as num).toInt(): '${g['name'] ?? ''}',
    };
    final count = <int, int>{};
    for (final al in _data(await _get('/artist/${a.id}/albums', {'limit': '12'}))) {
      final id = (al['genre_id'] as num?)?.toInt() ?? -1;
      if (id > 0) count[id] = (count[id] ?? 0) + 1;
    }
    final ids = count.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
    return [
      for (final e in ids.take(2))
        if ((_genreNames![e.key] ?? '').isNotEmpty && _genreNames![e.key] != 'All') _genreNames![e.key]!,
    ];
  }

  static Future<List<Track>> top(int artistId, {int limit = 10}) async => [
        for (final it in _data(await _get('/artist/$artistId/top', {'limit': '$limit'})))
          if ('${it['title'] ?? ''}'.isNotEmpty) _track(it),
      ];

  static Future<List<DzAlbum>> albums(int artistId, {String artist = ''}) async {
    final out = [
      for (final a in _data(await _get('/artist/$artistId/albums', {'limit': '100'})))
        DzAlbum(
          artist: artist,
          artistId: '$artistId',
          id: (a['id'] as num).toInt(),
          title: '${a['title'] ?? ''}',
          cover: (a['cover_xl'] ?? a['cover_big'] ?? a['cover_medium']) as String?,
          released: DateTime.tryParse('${a['release_date'] ?? ''}'),
          type: '${a['record_type'] ?? 'album'}',
        ),
    ];
    // Deezer бывает отстаёт на месяцы — добавляем релизы из Spotify.
    final extra = extraAlbums;
    if (extra != null && artist.isNotEmpty) {
      try {
        final have = {for (final a in out) _norm(a.title)};
        for (final a in await extra(artist)) {
          if (have.contains(_norm(a.title))) continue;
          out.add(a);
        }
      } catch (e) {
        debugPrint('[Релизы Spotify] $e');
      }
    }
    // Свежие сверху; повторы (переиздания с тем же названием) убираем.
    out.sort((a, b) => (b.released ?? DateTime(1900)).compareTo(a.released ?? DateTime(1900)));
    final seen = <String>{};
    return [
      for (final a in out)
        if (seen.add('${_norm(a.title)}|${a.type}')) a,
    ];
  }

  /// Релизы исполнителя из Spotify (подключается в main.dart).
  static Future<List<DzAlbum>> Function(String artist)? extraAlbums;

  /// Треки релиза из Spotify.
  static Future<List<Track>> Function(DzAlbum album)? extraTracks;

  /// Треки релиза — из Deezer или из Spotify.
  static Future<List<Track>> tracksOf(DzAlbum a) {
    final x = extraTracks;
    if (a.spotifyId != null && x != null) return x(a);
    return albumTracks(a.id);
  }

  static Future<List<DzArtist>> related(int artistId) async => [
        for (final a in _data(await _get('/artist/$artistId/related', {'limit': '12'}))) _artist(a),
      ];

  /// Треки альбома.
  static Future<List<Track>> albumTracks(int albumId) async {
    final j = await _get('/album/$albumId');
    if (j is! Map) return const [];
    final tracks = j['tracks'] is Map ? (j['tracks'] as Map)['data'] : null;
    return [
      for (final it in (tracks as List? ?? const []).whereType<Map>())
        if ('${it['title'] ?? ''}'.isNotEmpty) _track(it, album: j),
    ];
  }
}

/// Все треки исполнителя: популярное плюс треки всех его альбомов, без повторов.
Future<List<Track>> deezerAllTracks(int artistId, {void Function(int done, int total)? progress}) async {
  final albums = await DeezerCatalog.albums(artistId);
  final out = <Track>[];
  final seen = <String>{};
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
  var done = 0;
  for (var i = 0; i < albums.length; i += 4) {
    final chunk = albums.skip(i).take(4).toList();
    final lists = await Future.wait(chunk.map((a) => DeezerCatalog.tracksOf(a).catchError((_) => <Track>[])));
    for (final l in lists) {
      for (final t in l) {
        if (seen.add(norm(t.title))) out.add(t);
      }
    }
    done += chunk.length;
    progress?.call(done, albums.length);
  }
  return out;
}
