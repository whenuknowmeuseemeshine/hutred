import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/track.dart';
import 'account_service.dart';
import 'local_profile.dart';
import 'player_service.dart';

/// Учёт прослушиваний за год — основа для «Итогов года», как в Spotify.
///
/// Считается реально прослушанное время (пауза и перемотка не в счёт),
/// а «прослушивание» засчитывается, когда трек играл 30 секунд, — как
/// у Spotify. Каждое устройство ведёт свой счёт за год в файле и (если
/// есть аккаунт) отправляет его в облако; на экране итогов счёт всех
/// устройств складывается.
class ListeningStats extends ChangeNotifier with WidgetsBindingObserver {
  ListeningStats({required this.player, required this.account});

  final PlayerService player;
  final AccountService account;

  /// После скольких секунд трек считается прослушанным.
  static const minStreamMs = 30000;

  /// Таблица в Supabase (см. supabase/listening_stats.sql).
  static const _table = 'listening_stats';

  Directory? _dir;
  String _device = '';
  YearStats? _mine;
  bool _dirty = false;
  bool _cloudDirty = false;
  Timer? _saveTimer;
  Timer? _pushTimer;
  StreamSubscription<Duration>? _posSub;

  // Текущее прослушивание: трек, последняя позиция и сколько уже наиграно.
  String? _sessionId;
  Duration? _lastPos;
  DateTime? _lastAt;
  int _sessionMs = 0;
  bool _counted = false;

  /// Счёт этого устройства за текущий год.
  YearStats? get thisDevice => _mine;

  Future<void> start({String? userId}) async {
    try {
      final base = await getApplicationSupportDirectory();
      _root = Directory('${base.path}${Platform.pathSeparator}stats');
      await _root!.create(recursive: true);
      _device = await _loadDeviceId(base);
      await _open(userId);
    } catch (e) {
      debugPrint('[Итоги] $e');
      _mine = YearStats.empty(DateTime.now().year, _device);
    }
    _posSub = player.positionStream.listen(_onPosition);
    WidgetsBinding.instance.addObserver(this);
    _saveTimer = Timer.periodic(const Duration(seconds: 30), (_) => _save());
    // В облако — нечасто: счёт за год всё равно отправляется целиком.
    _pushTimer = Timer.periodic(const Duration(minutes: 5), (_) => unawaited(push()));
  }

  Directory? _root;
  String? _tag;

  /// Счёт у каждого аккаунта свой: папка stats/<id>.
  Future<void> _open(String? userId) async {
    final root = _root!;
    final tag = LocalProfile.tag(userId);
    if (tag == _tag) return;
    _save();
    _tag = tag;
    _mine = null; // пока открываем, ничего не считаем
    _sessionId = null;
    _dirty = false;
    _cloudDirty = false;
    final sep = Platform.pathSeparator;
    final dir = Directory('${root.path}$sep$tag');
    final fresh = !await dir.exists();
    await dir.create(recursive: true);
    // Старый общий счёт — владельцу устройства, один раз.
    final claimed = File('${root.path}${sep}claimed');
    if (fresh && !await claimed.exists() && await LocalProfile.ownsLegacy(userId)) {
      await for (final f in root.list()) {
        if (f is! File || !f.path.endsWith('.json')) continue;
        await f.copy('${dir.path}$sep${f.path.split(sep).last}');
      }
      await claimed.writeAsString(tag);
    }
    if (tag != _tag) return;
    _dir = dir;
    final year = DateTime.now().year;
    final mine = await _loadYear(year);
    if (tag == _tag) _mine = mine ?? YearStats.empty(year, _device);
  }

  Future<void> switchUser(String? userId) async {
    if (_root == null) return;
    try {
      await _open(userId);
    } catch (e) {
      debugPrint('[Итоги] $e');
      _mine ??= YearStats.empty(DateTime.now().year, _device);
    }
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _save();
      unawaited(push());
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _saveTimer?.cancel();
    _pushTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _save();
    super.dispose();
  }

  // ---------- Учёт ----------

  void _onPosition(Duration pos) {
    final t = player.current;
    if (t == null) return;
    final id = t.id;
    final last = _lastPos;
    final lastAt = _lastAt;
    final now = DateTime.now();
    _lastPos = pos;
    _lastAt = now;
    if (id != _sessionId) {
      _newSession(id);
      return;
    }
    if (last == null || lastAt == null || !player.playing) return;
    // Трек начался заново (повтор одного трека) — новое прослушивание.
    if (pos < last - const Duration(seconds: 2) && pos < const Duration(seconds: 5)) {
      _newSession(id);
      return;
    }
    final delta = (pos - last).inMilliseconds;
    final wall = now.difference(lastAt).inMilliseconds;
    // Считаем, только если позиция шла вместе с часами: перемотка —
    // это скачок позиции без хода времени. Редкие обновления в фоне
    // (позиция и часы ушли вперёд вместе) — честное прослушивание.
    if (delta <= 0 || delta > 60000 || delta > wall * 1.1 + 1000) return;
    _add(t, delta);
  }

  void _newSession(String id) {
    _sessionId = id;
    _sessionMs = 0;
    _counted = false;
  }

  void _add(Track t, int ms) {
    final now = DateTime.now();
    var r = _mine;
    if (r == null) return;
    // Наступил новый год — начинаем новый счёт, старый уже сохранён.
    if (r.year != now.year) {
      _save();
      r = _mine = YearStats.empty(now.year, _device);
    }
    _sessionMs += ms;
    final stream = !_counted && _sessionMs >= minStreamMs;
    if (stream) _counted = true;
    r.add(t, ms, now, stream: stream);
    _dirty = true;
    _cloudDirty = true;
    if (stream) notifyListeners();
  }

  // ---------- Файлы ----------

  File _fileFor(int year) =>
      File('${_dir!.path}${Platform.pathSeparator}year_$year.json');

  Future<YearStats?> _loadYear(int year) async {
    try {
      final f = _fileFor(year);
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return null;
      return YearStats.fromJson(Map<String, dynamic>.from(j));
    } catch (e) {
      debugPrint('[Итоги] файл за $year: $e');
      return null;
    }
  }

  void _save() {
    final r = _mine;
    if (!_dirty || r == null || _dir == null) return;
    _dirty = false;
    try {
      // Сначала во временный файл: оборванная запись не испортит счёт.
      final f = _fileFor(r.year);
      final part = File('${f.path}.part');
      part.writeAsStringSync(jsonEncode(r.toJson()), flush: true);
      part.renameSync(f.path);
    } catch (e) {
      _dirty = true;
      debugPrint('[Итоги] сохранить не удалось: $e');
    }
  }

  /// Тот же id устройства, что у пульта (device_sync), чтобы не плодить новых.
  Future<String> _loadDeviceId(Directory base) async {
    final f = File('${base.path}${Platform.pathSeparator}device_id');
    try {
      if (await f.exists()) {
        final id = (await f.readAsString()).trim();
        if (id.isNotEmpty) return id;
      }
      final r = Random.secure();
      final id = List.generate(12, (_) => r.nextInt(36).toRadixString(36)).join();
      await f.writeAsString(id);
      return id;
    } catch (_) {
      return 'dev${DateTime.now().microsecondsSinceEpoch}';
    }
  }

  // ---------- Облако ----------

  bool get _online => account.enabled && account.signedIn;

  /// Отправить свой счёт за год. Если таблицы ещё нет — молча ждём:
  /// счёт копится в файле и уйдёт целиком, когда таблица появится.
  Future<void> push() async {
    final r = _mine;
    final uid = account.user?.id;
    if (!_cloudDirty || r == null || uid == null || !_online || _device.isEmpty) return;
    // Открыт счёт другого аккаунта (идёт смена) — чужое не отправляем.
    if (_tag != LocalProfile.tag(uid)) return;
    _cloudDirty = false;
    try {
      await Supabase.instance.client.from(_table).upsert({
        'user_id': uid,
        'device_id': _device,
        'year': r.year,
        'data': r.toJson(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (e) {
      _cloudDirty = true;
      debugPrint('[Итоги] в облако не ушло: $e');
    }
  }

  /// Итоги за год со всех своих устройств (без облака — только это устройство).
  Future<YearStats> yearTotal(int year) async {
    _save();
    final own = year == _mine?.year ? _mine : await _loadYear(year);
    final parts = <YearStats>[if (own != null) own];
    final uid = account.user?.id;
    if (_online && uid != null) {
      unawaited(push());
      try {
        final rows = await Supabase.instance.client
            .from(_table)
            .select('device_id, data')
            .eq('user_id', uid)
            .eq('year', year);
        for (final row in rows) {
          // Своё устройство берём из файла — там самое свежее.
          if ('${row['device_id']}' == _device) continue;
          final d = row['data'];
          if (d is Map) parts.add(YearStats.fromJson(Map<String, dynamic>.from(d)));
        }
      } catch (e) {
        debugPrint('[Итоги] из облака не забрать: $e');
      }
    }
    return YearStats.merge(year, parts);
  }
}

/// Счёт за один год: сколько, что и когда слушал.
class YearStats {
  YearStats({
    required this.year,
    required this.device,
    this.ms = 0,
    this.plays = 0,
    DateTime? since,
    Map<String, TrackStat>? tracks,
    Map<String, ArtistStat>? artists,
    Map<String, int>? days,
    List<int>? hours,
    Map<String, int>? sources,
  })  : since = since ?? DateTime.now(),
        tracks = tracks ?? {},
        artists = artists ?? {},
        days = days ?? {},
        hours = hours ?? List.filled(24, 0),
        sources = sources ?? {};

  factory YearStats.empty(int year, String device) => YearStats(year: year, device: device);

  final int year;
  final String device;

  /// Сколько всего наиграно, мс.
  int ms;

  /// Сколько прослушиваний (трек играл 30+ секунд).
  int plays;

  /// С какого момента ведётся счёт.
  DateTime since;

  final Map<String, TrackStat> tracks;
  final Map<String, ArtistStat> artists;

  /// «ММ-ДД» → мс за день.
  final Map<String, int> days;

  /// Час дня (0–23) → мс.
  final List<int> hours;

  /// Источник (youtube, soundcloud, local…) → мс.
  final Map<String, int> sources;

  int get minutes => ms ~/ 60000;

  /// Ключ трека: у потоковых — источник и адрес, у своих файлов — сведения
  /// (у одного и того же файла на разных устройствах разные пути).
  static String keyOf(Track t) => t.source == TrackSource.local
      ? 'local:${t.artist.trim().toLowerCase()}|${t.title.trim().toLowerCase()}'
      : '${t.source.name}:${t.uri}';

  /// «quandor, yuilfff» → оба исполнителя получают своё.
  static List<String> artistsOf(String artist) {
    final parts = artist
        .split(RegExp(r'\s*(?:,|;|\s&\s|\sfeat\.?\s|\sft\.?\s)\s*', caseSensitive: false))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    return parts.isEmpty ? [artist.trim()] : parts;
  }

  static String _day(DateTime d) =>
      '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  void add(Track t, int addMs, DateTime at, {required bool stream}) {
    ms += addMs;
    if (stream) plays++;
    final key = keyOf(t);
    final art = t.artworkUrl;
    final ts = tracks.putIfAbsent(
        key,
        () => TrackStat(
              title: t.title,
              artist: t.artist,
              source: t.source.name,
              first: _day(at),
            ));
    ts.ms += addMs;
    if (stream) ts.plays++;
    // Сведения и обложку держим свежими (их могли поправить).
    ts.title = t.title;
    ts.artist = t.artist;
    if (art != null && art.startsWith('http')) ts.art = art;
    for (final a in artistsOf(t.artist)) {
      final st = artists.putIfAbsent(a.toLowerCase(), () => ArtistStat(name: a));
      st.ms += addMs;
      if (stream) st.plays++;
    }
    days.update(_day(at), (v) => v + addMs, ifAbsent: () => addMs);
    hours[at.hour] += addMs;
    sources.update(t.source.name, (v) => v + addMs, ifAbsent: () => addMs);
  }

  List<TrackStat> topTracks([int n = 5]) =>
      (tracks.values.toList()..sort((a, b) => b.plays != a.plays ? b.plays - a.plays : b.ms - a.ms))
          .take(n)
          .toList();

  List<ArtistStat> topArtists([int n = 5]) =>
      (artists.values.toList()..sort((a, b) => b.ms != a.ms ? b.ms - a.ms : b.plays - a.plays))
          .take(n)
          .toList();

  /// Час, когда слушаешь больше всего, или null, если пока пусто.
  int? get topHour {
    var best = -1;
    for (var h = 0; h < 24; h++) {
      if (hours[h] > 0 && (best < 0 || hours[h] > hours[best])) best = h;
    }
    return best < 0 ? null : best;
  }

  /// День с самым долгим прослушиванием: («ММ-ДД», мс).
  (String, int)? get topDay {
    if (days.isEmpty) return null;
    final e = days.entries.reduce((a, b) => b.value > a.value ? b : a);
    return (e.key, e.value);
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'year': year,
        'device': device,
        'ms': ms,
        'plays': plays,
        'since': since.toUtc().toIso8601String(),
        'tracks': {for (final e in tracks.entries) e.key: e.value.toJson()},
        'artists': {for (final e in artists.entries) e.key: e.value.toJson()},
        'days': days,
        'hours': hours,
        'sources': sources,
      };

  factory YearStats.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : {};
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    final hours = List<int>.filled(24, 0);
    final h = j['hours'];
    if (h is List) {
      for (var i = 0; i < 24 && i < h.length; i++) {
        hours[i] = n(h[i]);
      }
    }
    return YearStats(
      year: n(j['year']),
      device: '${j['device'] ?? ''}',
      ms: n(j['ms']),
      plays: n(j['plays']),
      since: DateTime.tryParse('${j['since']}')?.toLocal(),
      tracks: {
        for (final e in map(j['tracks']).entries)
          if (e.value is Map) e.key: TrackStat.fromJson(Map<String, dynamic>.from(e.value as Map)),
      },
      artists: {
        for (final e in map(j['artists']).entries)
          if (e.value is Map) e.key: ArtistStat.fromJson(Map<String, dynamic>.from(e.value as Map)),
      },
      days: {for (final e in map(j['days']).entries) e.key: n(e.value)},
      hours: hours,
      sources: {for (final e in map(j['sources']).entries) e.key: n(e.value)},
    );
  }

  /// Сложить счёт нескольких устройств.
  static YearStats merge(int year, List<YearStats> parts) {
    final out = YearStats(year: year, device: 'all');
    if (parts.isNotEmpty) {
      out.since = parts.map((p) => p.since).reduce((a, b) => a.isBefore(b) ? a : b);
    }
    for (final p in parts) {
      out.ms += p.ms;
      out.plays += p.plays;
      p.tracks.forEach((k, v) {
        final t = out.tracks.putIfAbsent(
            k, () => TrackStat(title: v.title, artist: v.artist, source: v.source, first: v.first));
        t.ms += v.ms;
        t.plays += v.plays;
        t.art ??= v.art;
        if (v.first.compareTo(t.first) < 0) t.first = v.first;
      });
      p.artists.forEach((k, v) {
        final a = out.artists.putIfAbsent(k, () => ArtistStat(name: v.name));
        a.ms += v.ms;
        a.plays += v.plays;
      });
      p.days.forEach((k, v) => out.days.update(k, (x) => x + v, ifAbsent: () => v));
      for (var i = 0; i < 24; i++) {
        out.hours[i] += p.hours[i];
      }
      p.sources.forEach((k, v) => out.sources.update(k, (x) => x + v, ifAbsent: () => v));
    }
    return out;
  }
}

class TrackStat {
  TrackStat({
    required this.title,
    required this.artist,
    required this.source,
    required this.first,
    this.art,
    this.ms = 0,
    this.plays = 0,
  });

  String title;
  String artist;
  final String source;

  /// Когда впервые послушал в этом году («ММ-ДД»).
  String first;
  String? art;
  int ms;
  int plays;

  Map<String, dynamic> toJson() => {
        't': title,
        'a': artist,
        's': source,
        'f': first,
        if (art != null) 'i': art,
        'ms': ms,
        'n': plays,
      };

  factory TrackStat.fromJson(Map<String, dynamic> j) => TrackStat(
        title: '${j['t'] ?? ''}',
        artist: '${j['a'] ?? ''}',
        source: '${j['s'] ?? ''}',
        first: '${j['f'] ?? '12-31'}',
        art: j['i'] as String?,
        ms: (j['ms'] as num?)?.toInt() ?? 0,
        plays: (j['n'] as num?)?.toInt() ?? 0,
      );
}

class ArtistStat {
  ArtistStat({required this.name, this.ms = 0, this.plays = 0});

  final String name;
  int ms;
  int plays;

  Map<String, dynamic> toJson() => {'name': name, 'ms': ms, 'n': plays};

  factory ArtistStat.fromJson(Map<String, dynamic> j) => ArtistStat(
        name: '${j['name'] ?? ''}',
        ms: (j['ms'] as num?)?.toInt() ?? 0,
        plays: (j['n'] as num?)?.toInt() ?? 0,
      );
}
