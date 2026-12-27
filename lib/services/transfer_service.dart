import 'dart:async';
import 'dart:convert';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;

import '../models/track.dart';
import 'audius_source.dart';
import 'mp3party_source.dart';
import 'genius_service.dart';
import 'import_service.dart';
import 'library_store.dart';
import 'meta_clean.dart';
import 'spotify_auth.dart';
import 'substitutes.dart';
import 'settings_store.dart';
import 'soundcloud_source.dart';
import 'spotify_service.dart';
import 'youtube_source.dart';

/// Одна строка переноса: что искали и что нашли.
class TransferItem {
  TransferItem(this.artist, this.title, {this.durationMs, this.found, this.replaceId});

  final String artist;
  final String title;
  final int? durationMs;

  /// Трек медиатеки из папки, который заменится найденным онлайн
  /// (id, плейлисты, «любимое» и прослушивания сохраняются).
  final String? replaceId;

  /// Найденный трек (null — ещё ищем или не нашли).
  Track? found;
  bool done = false;

  /// Включён в перенос (можно снять галочку).
  bool selected = true;

  String get label => artist.isEmpty ? title : '$artist — $title';
}

enum TransferStage { idle, reading, matching, ready }

/// Перенос треков с других площадок: Spotify, Яндекс Музыка, YouTube,
/// SoundCloud, текстовый список или CSV (например, из Exportify).
/// Каждый трек ищется на SoundCloud и YouTube.
class TransferService extends ChangeNotifier {
  TransferService({
    required this.store,
    required this.settings,
    required this.youtube,
    required this.soundcloud,
    required this.spotify,
    AudiusSource? audius,
    Mp3PartySource? mp3party,
  })  : audius = audius ?? AudiusSource(),
        mp3party = mp3party ?? Mp3PartySource();

  final LibraryStore store;
  final SettingsStore settings;
  final YoutubeSource youtube;
  final SoundcloudSource soundcloud;
  final SpotifyService spotify;
  final AudiusSource audius;
  final Mp3PartySource mp3party;
  final _http = http.Client();

  TransferStage stage = TransferStage.idle;
  String? error;

  /// «Войти через Spotify» — свои плейлисты читаются целиком.
  SpotifyAuth? spotifyAuth;

  /// Предупреждение без ошибки (например, список прочитан не целиком).
  String? notice;
  String suggestedName = 'Перенесённое';

  bool _partial = false;

  /// Перенос шёл по ссылке — новый плейлист можно привязать к оригиналу.
  String? sourceUrl;

  /// Ключ строки оригинала для сверки: «исполнитель|название» без мусора.
  static String keyOf(String artist, String title) =>
      '${MetaClean.norm(artist)}|${MetaClean.norm(MetaClean.clean(title))}';

  /// Прочитать список треков по ссылке, не трогая экран переноса.
  /// partial — список мог прийти не целиком (виджет Spotify без ключей
  /// показывает только первые 100 треков).
  Future<({String name, List<TransferItem> items, bool partial, String? notice})> readSource(
      String url) async {
    final keepName = suggestedName, keepNotice = notice;
    try {
      _partial = false;
      notice = null;
      final items = await _fromUrl(url.trim());
      return (name: suggestedName, items: items, partial: _partial, notice: notice);
    } finally {
      suggestedName = keepName;
      notice = keepNotice;
    }
  }

  /// Найти играемый трек для строки оригинала.
  Future<Track?> matchItem(TransferItem item) => _match(item);
  final List<TransferItem> items = [];
  int _token = 0;

  /// Где искать в первую очередь — первый включённый источник из настроек.
  /// Spotify даёт точные сведения и обложку, звук потом берётся с SC/YouTube.
  String get searchFirst => settings.activeSources.firstOrNull ?? '';

  int get doneCount => items.where((i) => i.done).length;
  int get foundCount => items.where((i) => i.found != null).length;
  int get selectedCount => items.where((i) => i.found != null && i.selected).length;

  void setSelected(TransferItem item, bool v) {
    item.selected = v;
    notifyListeners();
  }

  void setSearchFirst(String v) {
    settings.putSourceFirst(v);
    notifyListeners();
  }

  void reset() {
    _token++;
    sourceUrl = null;
    stage = TransferStage.idle;
    error = null;
    notice = null;
    items.clear();
    notifyListeners();
  }

  /// Ссылка, список строк или содержимое CSV.
  Future<void> start(String input, {String? fileName}) async {
    final token = ++_token;
    items.clear();
    error = null;
    notice = null;
    stage = TransferStage.reading;
    notifyListeners();
    try {
      final text = input.trim();
      final firstLine = text.split('\n').first.trim();
      final isUrl = !text.contains('\n') && firstLine.startsWith('http');
      List<TransferItem> list;
      sourceUrl = null;
      if (isUrl) {
        list = await _fromUrl(firstLine);
        sourceUrl = firstLine;
      } else if ((fileName != null && fileName.toLowerCase().endsWith('.csv')) ||
          _looksLikeCsv(text)) {
        list = _fromCsv(text);
        if (fileName != null) {
          suggestedName = fileName.replaceAll(RegExp(r'\.[^.]+$'), '').replaceAll('_', ' ');
        }
      } else {
        list = _fromLines(text);
        suggestedName = 'Перенесённое';
      }
      if (token != _token) return;
      if (list.isEmpty) throw Exception('Не нашёл ни одного трека в том, что ты вставил');
      items.addAll(list);
      stage = TransferStage.matching;
      notifyListeners();
      await _matchAll(token);
      if (token != _token) return;
      stage = TransferStage.ready;
    } catch (e) {
      if (token != _token) return;
      error = e.toString().replaceFirst('Exception: ', '');
      stage = items.isEmpty ? TransferStage.idle : TransferStage.ready;
    }
    notifyListeners();
  }

  /// Перенос из папки на компьютере: названия берутся из имён файлов.
  Future<void> startFolder(String dirPath) async {
    sourceUrl = null;
    final list = <TransferItem>[];
    final dir = Directory(dirPath);
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      final name = e.path.split(RegExp(r'[\\/]')).last;
      final dot = name.lastIndexOf('.');
      if (dot <= 0 || !ImportService.audioExtensions.contains(name.substring(dot + 1).toLowerCase())) {
        continue;
      }
      final t = ImportService().trackFromPath(e.path);
      list.add(TransferItem(t.artist == Track.unknownArtist ? '' : t.artist, t.title));
    }
    list.sort((a, b) => a.label.compareTo(b.label));
    suggestedName = dir.path.split(RegExp(r'[\\/]')).where((p) => p.isNotEmpty).last;
    await _run(list);
  }

  /// Треки медиатеки, привязанные к файлам: ищем их на Spotify / SoundCloud /
  /// YouTube и при сохранении заменяем, чтобы не зависеть от папки.
  List<Track> get localTracks =>
      [for (final t in store.tracks) if (t.source == TrackSource.local) t];

  Future<void> startRelink() async {
    sourceUrl = null;
    suggestedName = '';
    await _run([
      for (final t in localTracks)
        TransferItem(t.artist == Track.unknownArtist ? '' : t.artist, t.title,
            durationMs: t.durationMs, replaceId: t.id),
    ]);
  }

  bool get relinking => items.isNotEmpty && items.first.replaceId != null;

  Future<void> _run(List<TransferItem> list) async {
    final token = ++_token;
    items.clear();
    error = null;
    notice = null;
    if (list.isEmpty) {
      error = 'Не нашёл ни одного трека';
      stage = TransferStage.idle;
      notifyListeners();
      return;
    }
    items.addAll(list);
    stage = TransferStage.matching;
    notifyListeners();
    await _matchAll(token);
    if (token != _token) return;
    stage = TransferStage.ready;
    notifyListeners();
  }

  // ---------- Чтение источников ----------

  Future<List<TransferItem>> _fromUrl(String url) async {
    final u = url.toLowerCase();
    if (u.contains('spotify.com') || u.startsWith('spotify:')) {
      suggestedName = 'Из Spotify';
      // Виджет Spotify показывает только первые 100 треков, поэтому сначала
      // берём весь плейлист через API: своими ключами, а без них — через
      // сервер Hutred (нужен вход в аккаунт). Не вышло — тогда виджет.
      String? apiError;
      // Вошёл через Spotify — свои плейлисты Spotify отдаёт целиком.
      final auth = spotifyAuth;
      if (u.contains('playlist') && auth != null && auth.signedIn) {
        try {
          final token = await auth.token();
          if (token != null) {
            final list = await spotify.playlistWithToken(url, token);
            if (list.isNotEmpty) {
              return [
                for (final t in list) TransferItem(t.artist, t.title, durationMs: t.durationMs)
              ];
            }
          }
        } catch (e) {
          apiError = '$e'.replaceFirst('Exception: ', '');
        }
      }
      if (u.contains('playlist')) {
        try {
          final list = await spotify.listFromUrl(
              id: settings.spotifyId, secret: settings.spotifySecret, url: url);
          if (list.isNotEmpty) {
            return [
              for (final t in list) TransferItem(t.artist, t.title, durationMs: t.durationMs)
            ];
          }
        } catch (e) {
          apiError ??= '$e'.replaceFirst('Exception: ', '');
        }
      }
      final page = await spotify.listFromEmbed(url);
      suggestedName = page.name;
      if (page.partial) {
        _partial = true;
        // Не молчим: иначе кажется, что перенеслось всё.
        notice = 'Spotify отдал только первые ${page.tracks.length} треков'
            '${page.note != null ? ' (${page.note})' : ''}. Полностью плейлисты '
            'читаются с ключами Spotify — их задаёт админ в «Ключи Spotify»'
            '${apiError != null ? '. Ответ Spotify: $apiError' : ''}.';
      }
      return [
        for (final t in page.tracks) TransferItem(t.artist, t.title, durationMs: t.durationMs)
      ];
    }
    if (u.contains('music.yandex')) {
      suggestedName = 'Из Яндекс Музыки';
      return _fromYandex(url);
    }
    if (u.contains('youtube.com') || u.contains('youtu.be')) {
      suggestedName = 'Из YouTube';
      final tracks = YoutubeSource.isPlaylistUrl(url) || url.contains('list=')
          ? await youtube.fromPlaylistUrl(url)
          : [await youtube.fromVideoUrl(url)];
      return [for (final t in tracks) TransferItem(t.artist, t.title, found: t)..done = true];
    }
    if (u.contains('soundcloud.com')) {
      suggestedName = 'Из SoundCloud';
      final tracks = await soundcloud.fromUrl(url);
      return [for (final t in tracks) TransferItem(t.artist, t.title, found: t)..done = true];
    }
    throw Exception('Поддерживаются ссылки Spotify, Яндекс Музыки, YouTube и SoundCloud. '
        'Для других площадок вставь список «Исполнитель — Название» или CSV');
  }

  /// Открытый плейлист или альбом Яндекс Музыки.
  Future<List<TransferItem>> _fromYandex(String url) async {
    Uri api;
    final user = RegExp(r'users/([^/]+)/playlists/(\d+)').firstMatch(url);
    final uuid = RegExp(r'/playlists/([0-9a-fA-F-]{20,})').firstMatch(url);
    final album = RegExp(r'/album/(\d+)').firstMatch(url);
    if (user != null) {
      api = Uri.https('api.music.yandex.net', '/users/${user.group(1)}/playlists/${user.group(2)}');
    } else if (uuid != null) {
      api = Uri.https('api.music.yandex.net', '/playlist/${uuid.group(1)}');
    } else if (album != null) {
      api = Uri.https('api.music.yandex.net', '/albums/${album.group(1)}/with-tracks');
    } else {
      throw Exception('Нужна ссылка на открытый плейлист или альбом Яндекс Музыки');
    }
    final res = await _http.get(api).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Яндекс Музыка не отдала плейлист (код ${res.statusCode}). '
          'Проверь, что он открытый, или скопируй список треков текстом');
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    final result = data is Map ? data['result'] : null;
    if (result is! Map) throw Exception('Яндекс Музыка вернула пустой ответ');
    final name = result['title'] as String?;
    if (name != null && name.isNotEmpty) suggestedName = name;

    final raw = <Map>[];
    for (final e in (result['tracks'] as List? ?? const []).whereType<Map>()) {
      raw.add(e['track'] is Map ? e['track'] as Map : e);
    }
    for (final vol in (result['volumes'] as List? ?? const []).whereType<List>()) {
      raw.addAll(vol.whereType<Map>());
    }
    return [
      for (final t in raw)
        if ((t['title'] as String?)?.isNotEmpty == true)
          TransferItem(
            (t['artists'] as List? ?? const [])
                .whereType<Map>()
                .map((a) => a['name'] as String? ?? '')
                .where((a) => a.isNotEmpty)
                .join(', '),
            t['title'] as String,
            durationMs: (t['durationMs'] as num?)?.toInt(),
          ),
    ];
  }

  static final _sep = RegExp(r'\s+[—–-]\s+|\t');
  static final _numbering = RegExp(r'^\s*\d+[.)]\s*');

  List<TransferItem> _fromLines(String text) {
    final out = <TransferItem>[];
    for (var line in const LineSplitter().convert(text)) {
      line = line.replaceFirst(_numbering, '').trim();
      if (line.isEmpty) continue;
      final m = _sep.firstMatch(line);
      if (m == null) {
        out.add(TransferItem('', line));
      } else {
        out.add(TransferItem(
            line.substring(0, m.start).trim(), line.substring(m.end).trim()));
      }
    }
    return out;
  }

  static bool _looksLikeCsv(String text) {
    final head = text.split('\n').first.toLowerCase();
    return head.contains(',') &&
        (head.contains('track name') || head.contains('artist') || head.contains('title'));
  }

  List<TransferItem> _fromCsv(String text) {
    final rows = _parseCsv(text);
    if (rows.length < 2) return const [];
    final head = rows.first.map((h) => h.toLowerCase().trim()).toList();
    // Имена по приоритету: сначала точное совпадение, потом «содержит».
    int col(List<String> names) {
      for (final n in names) {
        final i = head.indexOf(n);
        if (i >= 0) return i;
      }
      for (final n in names) {
        final i = head.indexWhere((h) => h.contains(n) && !h.contains('uri'));
        if (i >= 0) return i;
      }
      return -1;
    }
    var titleCol = col(['track name', 'название', 'song', 'title', 'name']);
    final artistCol = col(['artist name(s)', 'artist name', 'artist', 'исполнитель']);
    if (titleCol == artistCol) titleCol = -1;
    if (titleCol < 0) {
      throw Exception('В CSV нет колонки с названием трека (Track Name / Title)');
    }
    final durCol = col(['duration (ms)', 'duration_ms']);
    return [
      for (final r in rows.skip(1))
        if (r.length > titleCol && r[titleCol].trim().isNotEmpty)
          TransferItem(
            artistCol >= 0 && r.length > artistCol
                ? r[artistCol].replaceAll(';', ', ').trim()
                : '',
            r[titleCol].trim(),
            durationMs: durCol >= 0 && r.length > durCol ? int.tryParse(r[durCol]) : null,
          ),
    ];
  }

  /// CSV с кавычками и запятыми внутри полей.
  static List<List<String>> _parseCsv(String text) {
    final rows = <List<String>>[];
    var row = <String>[];
    final field = StringBuffer();
    var quoted = false;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (quoted) {
        if (c == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            quoted = false;
          }
        } else {
          field.write(c);
        }
      } else if (c == '"') {
        quoted = true;
      } else if (c == ',') {
        row.add(field.toString());
        field.clear();
      } else if (c == '\n' || c == '\r') {
        if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        row.add(field.toString());
        field.clear();
        if (row.any((f) => f.isNotEmpty)) rows.add(row);
        row = <String>[];
      } else {
        field.write(c);
      }
    }
    row.add(field.toString());
    if (row.any((f) => f.isNotEmpty)) rows.add(row);
    return rows;
  }

  // ---------- Поиск треков ----------

  Future<void> _matchAll(int token) async {
    var next = 0;
    _silent.clear();
    Future<void> worker() async {
      while (token == _token) {
        final i = next++;
        if (i >= items.length) return;
        final item = items[i];
        if (item.done) continue;
        try {
          item.found = await _match(item);
        } catch (e) {
          debugPrint('[Перенос] ${item.label}: $e');
        }
        item.done = true;
        if (token == _token) notifyListeners();
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    if (token != _token || _silent.isEmpty || items.every((i) => i.found != null)) return;
    final names = _silent.map((id) => SettingsStore.sourceNames[id]).join(', ');
    notice = [
      if (notice case final String n) n,
      'Не ответили: $names. Из-за этого часть треков могла не найтись — попробуй ещё раз.',
    ].join(' ');
  }

  /// [playable] — нужен трек, который реально играет (SoundCloud/YouTube),
  /// а не запись из каталога Spotify.
  /// Последний поиск для воспроизведения не дозвался ни SoundCloud, ни YouTube.
  bool lastSearchUnreachable = false;

  Future<Track?> _match(TransferItem item, {bool playable = false}) async {
    // Имя файла чистим от «[audiovk.com]» и делим по тире, если надо.
    for (final q in MetaClean.queries(item.artist, item.title)) {
      final clean = TransferItem(q.artist, q.title, durationMs: item.durationMs);
      final found = playable ? await _matchPlayable(clean) : await _matchInOrder(clean);
      if (found != null || lastSearchUnreachable) return found;
    }
    return null;
  }

  /// Источники, которые не ответили за этот перенос: «не нашёл» из-за них
  /// может быть неправдой, об этом пишем в конце.
  final Set<String> _silent = {};

  /// Перенос: источники по порядку из настроек, выключенные пропускаем.
  Future<Track?> _matchInOrder(TransferItem item) async {
    lastSearchUnreachable = false;
    for (final id in settings.activeSources) {
      final find = switch (id) {
        'spotify' => _matchSpotify,
        'soundcloud' => _matchSoundcloud,
        'youtube' => _matchYoutube,
        'mp3party' => _matchMp3party,
        _ => _matchAudius,
      };
      try {
        final t = await find(item).timeout(const Duration(seconds: 25));
        if (t != null) return t;
      } catch (e) {
        _silent.add(id);
        debugPrint('[Перенос] $id, ${item.label}: $e');
      }
    }
    return null;
  }

  /// Для воспроизведения: только то, что играет сразу. mp3party сюда не входит.
  Future<Track?> _matchPlayable(TransferItem item) async {
    lastSearchUnreachable = false;
    final active = settings.activeSources;
    final yt = active.contains('youtube'), sc = active.contains('soundcloud');
    // Считаем, сколько основных источников (SoundCloud, YouTube) упало с
    // ошибкой: если все — пишем «нет связи», а не «не нашёл».
    var tried = 0, failed = 0;
    Future<Track?> safe(Future<Track?> Function(TransferItem) find, {bool core = true}) async {
      if (core) tried++;
      try {
        return await find(item).timeout(const Duration(seconds: 25));
      } catch (e) {
        if (core) failed++;
        debugPrint('[Поиск] ${item.artist} — ${item.title}: $e');
        return null;
      }
    }

    final none = Future<Track?>.value();
    final soundcloudMatch = sc ? safe(_matchSoundcloud) : none;
    final audiusMatch = active.contains('audius') ? safe(_matchAudius, core: false) : none;
    final Track? found;
    if (!yt) {
      found = await soundcloudMatch ?? await audiusMatch;
    } else {
      final youtubeMatch = safe(_matchYoutube);
      final youtubeFirst = !sc || active.indexOf('youtube') < active.indexOf('soundcloud');
      // Залитое самим исполнителем — сразу. Чужой перезалив с SoundCloud
      // (бывает испорчен) берём, только если на YouTube не нашлось.
      found = await _matchWithFallback([
        if (youtubeFirst) youtubeMatch,
        soundcloudMatch.then((t) =>
            t != null && SoundcloudSource.isOfficial(t.uri, item.artist) ? t : null),
        if (!youtubeFirst) youtubeMatch,
        soundcloudMatch,
        audiusMatch,
      ], wait: Duration(milliseconds: youtubeFirst ? 6000 : 1500));
    }
    lastSearchUnreachable = found == null && tried > 0 && failed == tried;
    return found;
  }

  /// Даём более приоритетным источникам фору после первого совпадения.
  Future<Track?> _matchWithFallback(List<Future<Track?>> searches,
      {Duration wait = const Duration(milliseconds: 1500)}) {
    final result = Completer<Track?>();
    final pending = {for (var index = 0; index < searches.length; index++) index};
    var bestPriority = searches.length;
    Track? best;
    Timer? grace;

    void complete() {
      grace?.cancel();
      result.complete(best);
    }

    for (var index = 0; index < searches.length; index++) {
      final priority = index;
      unawaited(searches[priority].then((track) {
        if (result.isCompleted) return;
        pending.remove(priority);
        if (track != null && priority < bestPriority) {
          best = track;
          bestPriority = priority;
        }

        if (pending.every((priority) => priority > bestPriority)) {
          complete();
        } else if (best != null) {
          grace ??= Timer(wait, complete);
        }
      }));
    }

    return result.future;
  }

  /// Трек из каталога Spotify: точные название, исполнитель и обложка.
  Future<Track?> _matchSpotify(TransferItem item) async {
    if (!settings.hasSpotifyKeys) return null;
    return spotify.bestMatch(
      id: settings.spotifyId,
      secret: settings.spotifySecret,
      artist: item.artist,
      title: item.title,
      durationMs: item.durationMs,
    );
  }

  Future<Track?> _matchSoundcloud(TransferItem item) =>
      // Превью и треки другой длины отсеивает сам поиск.
      soundcloud.match(item.artist, item.title, durationMs: item.durationMs);

  Future<Track?> _matchAudius(TransferItem item) =>
      audius.match(item.artist, item.title, durationMs: item.durationMs);

  /// Трек с mp3party, у которого правда есть файл. Название, альбом
  /// и обложку берём из каталога Spotify, если такой трек там есть.
  Future<Track?> _matchMp3party(TransferItem item) async {
    final want = Track(
      id: '',
      title: item.title,
      artist: item.artist,
      source: TrackSource.spotify,
      uri: '',
      durationMs: item.durationMs,
      addedAt: DateTime.fromMillisecondsSinceEpoch(0),
    );
    final scored = <(Track, double)>[
      for (final t in await mp3party.searchQueued('${item.artist} ${item.title}'.trim()))
        if (Substitutes.score(want, t) case final double s) (t, s),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    if (scored.isEmpty) return null;
    final found = scored.first.$1;
    if (!await mp3party.checkFile(found)) return null;
    try {
      final info = await _matchSpotify(item).timeout(const Duration(seconds: 6));
      if (info != null && Substitutes.score(want, info) != null) {
        return found.copyWith(
          title: info.title,
          artist: info.artist,
          album: info.album,
          artworkUrl: info.artworkUrl,
          durationMs: found.durationMs ?? info.durationMs,
        );
      }
    } catch (e) {
      debugPrint('[Перенос] сведения из Spotify: $e');
    }
    return found;
  }

  Future<Track?> _matchYoutube(TransferItem item) async {
    final q = item.artist.isEmpty ? item.title : '${item.artist} - ${item.title}';
    final found = await youtube.search(q);
    // Сначала — проверка, которая понимает «Исполнитель — AWAY (Official
    // Video)», латиницу и мусор в названии. Раньше короткие названия
    // («AWAY») не находились: одно слово из четырёх «не похоже».
    final want = Track(
      id: '',
      title: item.title,
      artist: item.artist,
      source: TrackSource.spotify,
      uri: '',
      durationMs: item.durationMs,
      addedAt: DateTime.fromMillisecondsSinceEpoch(0),
    );
    Track? sure;
    var sureScore = double.negativeInfinity;
    for (final t in found.take(8)) {
      if (youtube.isUnavailable(t.uri)) continue;
      final s = Substitutes.score(want, t);
      if (s != null && s > sureScore) {
        sureScore = s;
        sure = t;
      }
    }
    if (sure != null) return sure;
    Track? best;
    var bestScore = 0.0;
    for (final t in found.take(8)) {
      if (youtube.isUnavailable(t.uri) || !_durationOk(item, t)) continue;
      final score = GeniusService.similar(item.title, t.title) * 2 +
          (item.artist.isEmpty
              ? 1
              : GeniusService.similar(item.artist, '${t.artist} ${t.title}'));
      if (score > bestScore) {
        bestScore = score;
        best = t;
      }
    }
    return bestScore >= 2.0 ? best : null;
  }

  static bool _durationOk(TransferItem item, Track t) {
    if (item.durationMs == null || t.durationMs == null) return true;
    return (item.durationMs! - t.durationMs!).abs() < 20000;
  }

  // ---------- Треки из Spotify ----------

  final Map<String, Map<String, String>> _spotifyMatches = {};
  bool _matchesLoaded = false;
  final Map<String, Future<Track?>> _resolving = {};

  Future<File> _matchesFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}spotify_matches.json');
  }

  /// Где играть трек из Spotify: ищем на SoundCloud/YouTube один раз и запоминаем.
  Future<Track?> resolveSpotify(Track t) => _resolving.putIfAbsent(t.uri, () async {
        final r = await _resolveOnce(t);
        // Не нашли — не запоминаем: в следующий раз ищем снова.
        if (r == null) _resolving.remove(t.uri);
        return r;
      });

  Future<Track?> _resolveOnce(Track t) async {
    try {
      if (!_matchesLoaded) {
        _matchesLoaded = true;
        try {
          final f = await _matchesFile();
          if (await f.exists()) {
            final j = jsonDecode(await f.readAsString());
            if (j is Map) {
              j.forEach((k, v) {
                if (v is Map) _spotifyMatches['$k'] = Map<String, String>.from(v);
              });
            }
          }
        } catch (_) {}
      }
      final saved = _spotifyMatches[t.uri];
      if (saved != null) {
        final src = TrackSource.values.asNameMap()[saved['source']];
        final uri = saved['uri'];
        // Старые ошибочные записи «Spotify → Spotify» пропускаем.
        // Совпадение на YouTube пригодно, пока источник включён и ролик доступен.
        if (src != null &&
            uri != null &&
            src != TrackSource.spotify &&
            (src != TrackSource.youtube ||
                (settings.youtubeAuto && !youtube.isUnavailable(uri)))) {
          return Track(
            id: t.id,
            title: t.title,
            artist: t.artist,
            source: src,
            uri: uri,
            addedAt: t.addedAt,
          );
        }
      }
      // Только SoundCloud/YouTube: иначе трек из Spotify «находился» бы
      // снова в Spotify, и плеер искал бы его по кругу бесконечно.
      final found = await _match(
          TransferItem(t.artist, t.title, durationMs: t.durationMs),
          playable: true);
      if (found == null || found.source == TrackSource.spotify) return null;
      _spotifyMatches[t.uri] = {'source': found.source.name, 'uri': found.uri};
      try {
        await (await _matchesFile()).writeAsString(jsonEncode(_spotifyMatches));
      } catch (_) {}
      return found;
    } finally {
      // Неудачу не кэшируем навсегда — можно попробовать снова.
      _resolving.remove(t.uri);
    }
  }

  /// Играемая онлайн-копия трека (для джема: трек из файла у друга).
  Future<Track?> findPlayable(Track t) => _match(
        TransferItem(t.artist == Track.unknownArtist ? '' : t.artist, t.title,
            durationMs: t.durationMs),
        playable: true,
      );

  /// Повторить поиск для одной строки (например, на другой площадке).
  Future<void> retry(TransferItem item, {required String where}) async {
    item.done = false;
    notifyListeners();
    try {
      item.found = null;
      for (final q in MetaClean.queries(item.artist, item.title)) {
        final clean = TransferItem(q.artist, q.title, durationMs: item.durationMs);
        item.found = await switch (where) {
          'spotify' => _matchSpotify(clean),
          'youtube' => _matchYoutube(clean),
          'mp3party' => _matchMp3party(clean),
          _ => _matchSoundcloud(clean),
        };
        if (item.found != null) break;
      }
    } catch (_) {
      item.found = null;
    }
    item.done = true;
    notifyListeners();
  }

  /// Добавляет найденное в медиатеку и (по желанию) в новый плейлист.
  /// keepSynced — новый плейлист обновляется вместе с оригиналом по ссылке.
  ({int added, String? playlist}) save({String? playlistName, bool keepSynced = false}) {
    if (relinking) {
      var n = 0;
      for (final i in items) {
        final f = i.found;
        final old = i.replaceId == null ? null : store.byId(i.replaceId!);
        if (f == null || !i.selected || old == null) continue;
        store.updateTrack(old.copyWith(
          source: f.source,
          uri: f.uri,
          title: old.artist == Track.unknownArtist ? f.title : old.title,
          artist: old.artist == Track.unknownArtist ? f.artist : old.artist,
          album: f.album.isNotEmpty ? f.album : old.album,
          durationMs: f.durationMs ?? old.durationMs,
          artworkUrl: f.artworkUrl ?? old.artworkUrl,
        ));
        n++;
      }
      return (added: n, playlist: null);
    }
    final picked = [
      for (final i in items)
        if (i.found != null && i.selected) i.found!
    ];
    // Перенос в плейлист — без ♥: это плейлист, а не «любимые».
    final toPlaylist = playlistName != null && playlistName.trim().isNotEmpty;
    final added = store.addTracks(picked, like: toPlaylist ? false : null);
    // id уже сохранённых треков (у дубликатов id из медиатеки).
    final ids = [
      for (final t in picked) (store.findBySource(t.source, t.uri) ?? t).id,
    ];
    String? name;
    if (playlistName != null && playlistName.trim().isNotEmpty && ids.isNotEmpty) {
      final p = store.createPlaylist(playlistName);
      store.addToPlaylist(p.id, ids);
      name = p.name;
      final url = sourceUrl;
      if (keepSynced && url != null) {
        store.setPlaylistSource(p.id,
            sourceUrl: url,
            syncedAt: DateTime.now(),
            sourceKeys: {
              for (final i in items)
                keyOf(i.artist, i.title): i.found == null
                    ? ''
                    : !i.selected
                        ? '-'
                        : (store.findBySource(i.found!.source, i.found!.uri) ?? i.found!).id,
            });
      }
    }
    return (added: added, playlist: name);
  }
}
