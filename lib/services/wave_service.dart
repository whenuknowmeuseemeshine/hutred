import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/track.dart';
import 'library_store.dart';
import 'local_profile.dart';
import 'player_service.dart';
import 'meta_clean.dart';
import 'soundcloud_source.dart';
import 'youtube_source.dart';

/// «Моя волна»: бесконечный поток похожей музыки по твоим лайкам
/// и прослушиваниям. Похожие треки берутся из рекомендаций SoundCloud,
/// дизлайки запоминаются и больше не попадаются.
class WaveService extends ChangeNotifier {
  WaveService({
    required this.store,
    required this.player,
    required this.soundcloud,
  }) {
    player.onEarlySkip = (track) {
      if (player.isRecommended(track) || isWaveTrack(track)) _onSkipped(track);
    };
  }

  final LibraryStore store;
  final PlayerService player;
  final SoundcloudSource soundcloud;

  final _rand = Random();

  // ---------- Пропуски, как в Яндекс Музыке ----------
  // Пропустил трек «Волны» в первые 30 секунд — его больше не предлагаем,
  // а похожее от того же исполнителя попадается реже.

  /// Исполнитель → сколько раз его быстро пропускали в «Волне».
  final Map<String, int> _skippedArtists = {};
  final Set<String> _skippedTracks = {};
  bool wasSkipped(Track t) => _skippedTracks.contains(_key(t));

  void _onSkipped(Track t) {
    if (!_skippedTracks.add(_key(t))) return;
    for (final a in artistsOf(t)) {
      final k = a.toLowerCase();
      _skippedArtists[k] = (_skippedArtists[k] ?? 0) + 1;
    }
    unawaited(_save());
  }

  /// Понравился трек — его исполнителя больше не «штрафуем» за пропуски.
  void forgiveArtist(Track t) {
    var changed = false;
    for (final a in artistsOf(t)) {
      changed |= _skippedArtists.remove(a.toLowerCase()) != null;
    }
    if (changed) unawaited(_save());
  }
  final Set<String> _disliked = {};

  /// Синхронизация скрытого и чёрного списка между устройствами:
  /// 'd:<ключ трека>' / 'b:<исполнитель>' → когда менялось и удалено ли.
  final Map<String, ({DateTime at, bool del})> _syncStamps = {};

  /// Вызывается, когда скрытое или чёрный список поменялись (для облака).
  VoidCallback? onSyncChange;

  void _mark(String id, {bool del = false}) {
    _syncStamps[id] = (at: DateTime.now().toUtc(), del: del);
    onSyncChange?.call();
  }

  /// Что отправить в облако: все записи с отметками времени.
  Map<String, dynamic> syncData() {
    final d = <String, dynamic>{};
    final b = <String, dynamic>{};
    final f = <String, dynamic>{};
    _syncStamps.forEach((id, st) {
      final key = id.substring(2);
      if (id.startsWith('d:')) {
        final info = _dislikedInfo[key];
        d[key] = {
          't': info?.title ?? '',
          'a': info?.artist ?? '',
          'at': st.at.toIso8601String(),
          if (st.del) 'x': true,
        };
      } else if (id.startsWith('f:')) {
        final x = _follows[key];
        f[key] = {
          'n': x?.name ?? '',
          if (x?.picture != null) 'p': x!.picture,
          'at': st.at.toIso8601String(),
          if (st.del) 'x': true,
        };
      } else if (id.startsWith('b:')) {
        b[key] = {
          'n': _blockedNames[key] ?? key,
          'at': st.at.toIso8601String(),
          if (st.del) 'x': true,
        };
      }
    });
    return {'d': d, 'b': b, 'f': f};
  }

  /// Изменения с другого устройства: по каждой записи побеждает более новая.
  Future<void> mergeRemote(Map<String, dynamic> data) async {
    var changed = false;
    void each(String prefix, Object? m, void Function(String key, Map v, bool del) apply) {
      if (m is! Map) return;
      m.forEach((k, v) {
        if (v is! Map) return;
        final at = DateTime.tryParse('${v['at']}')?.toUtc();
        if (at == null) return;
        final id = '$prefix:$k';
        final local = _syncStamps[id];
        if (local != null && !at.isAfter(local.at)) return;
        final del = v['x'] == true;
        _syncStamps[id] = (at: at, del: del);
        apply('$k', v, del);
        changed = true;
      });
    }

    each('d', data['d'], (key, v, del) {
      if (del) {
        _disliked.remove(key);
        _dislikedInfo.remove(key);
      } else {
        _disliked.add(key);
        final t = '${v['t'] ?? ''}';
        if (t.isNotEmpty) _dislikedInfo[key] = (title: t, artist: '${v['a'] ?? ''}');
      }
    });
    each('b', data['b'], (key, v, del) {
      if (del) {
        _blocked.remove(key);
        _blockedNames.remove(key);
      } else {
        _blocked.add(key);
        _blockedNames[key] = '${v['n'] ?? key}';
      }
    });
    each('f', data['f'], (key, v, del) {
      if (del) {
        _follows.remove(key);
      } else {
        _follows[key] = (name: '${v['n'] ?? ''}', picture: v['p'] as String?);
      }
    });
    if (changed) {
      await _save();
      notifyListeners();
    }
  }

  /// Название и исполнитель скрытых треков — чтобы показать их списком.
  final Map<String, ({String title, String artist})> _dislikedInfo = {};
  final Map<String, int> _dislikedArtists = {};

  /// Чёрный список: исполнители, которых не должно быть нигде, даже на фитах.
  final Set<String> _blocked = {};
  final Map<String, String> _blockedNames = {};
  final Set<String> _suggested = {};

  /// Любимые исполнители, выбранные при знакомстве: их треки — стартовые
  /// семена «Волны», пока своих лайков мало.
  final Map<String, List<Track>> _favArtists = {};

  List<String> get favoriteArtists => _favArtists.keys.toList();

  /// Подписки на исполнителей (id на Deezer → имя и фото): новые релизы
  /// приходят в «Что нового». Синхронизируются между устройствами.
  final Map<String, ({String name, String? picture})> _follows = {};

  List<({String id, String name, String? picture})> get follows => [
        for (final e in _follows.entries) (id: e.key, name: e.value.name, picture: e.value.picture),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  bool isFollowing(String deezerId) => _follows.containsKey(deezerId);

  Future<void> follow(String deezerId, String name, String? picture) async {
    _follows[deezerId] = (name: name, picture: picture);
    _mark('f:$deezerId');
    await _save();
    notifyListeners();
  }

  Future<void> unfollow(String deezerId) async {
    if (_follows.remove(deezerId) == null) return;
    _mark('f:$deezerId', del: true);
    await _save();
    notifyListeners();
  }

  Future<void> setFavoriteArtists(Map<String, List<Track>> artists) async {
    _favArtists
      ..clear()
      ..addAll(artists);
    await _save();
    notifyListeners();
  }
  final Map<String, String?> _scIdCache = {};
  File? _file;

  bool _active = false;
  bool _loading = false;
  String? _error;

  /// Волна включена и очередь всё ещё её (а не медиатека, поиск и т. п.).
  bool get _live => _active && identical(player.queueOwner, this);

  bool get active => _live;
  bool get loading => _loading;
  String? get error => _error;

  static String _key(Track t) => '${t.source.name}:${t.uri}';

  bool isWaveTrack(Track? t) => _live && t != null && _suggested.contains(_key(t));

  bool _loaded = false;
  String? _userId;

  /// Открывает волну аккаунта (null — без входа). Вкус, скрытые треки,
  /// подписки и любимые исполнители у каждого свои.
  Future<void> load({String? userId}) async {
    if (_loaded && userId == _userId) return;
    _loaded = true;
    _userId = userId;
    // Пока читаем чужой файл не трогаем: сохранять некуда.
    _file = null;
    stop();
    _skippedArtists.clear();
    _skippedTracks.clear();
    _disliked.clear();
    _dislikedInfo.clear();
    _dislikedArtists.clear();
    _syncStamps.clear();
    _blocked.clear();
    _blockedNames.clear();
    _suggested.clear();
    _favArtists.clear();
    _follows.clear();
    _recentArtists.clear();
    _recentRecs.clear();
    _origin.clear();
    _owned = null;
    _familiar = null;
    _error = null;
    final file = await LocalProfile.file('wave', userId);
    if (userId != _userId) return;
    await _read(file);
    _file = file;
    notifyListeners();
  }

  Future<void> _read(File file) async {
    try {
      if (!await file.exists()) return;
      final j = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      _disliked.addAll(List<String>.from(j['disliked'] as List? ?? const []));
      (j['dislikedInfo'] as Map? ?? const {}).forEach((k, v) {
        if (v is Map) {
          _dislikedInfo['$k'] = (title: '${v['title'] ?? ''}', artist: '${v['artist'] ?? ''}');
        }
      });
      (j['dislikedArtists'] as Map? ?? const {}).forEach((k, v) {
        _dislikedArtists['$k'] = (v as num).toInt();
      });
      (j['skippedArtists'] as Map? ?? const {}).forEach((k, v) {
        _skippedArtists['$k'] = (v as num).toInt();
      });
      _skippedTracks.addAll(List<String>.from(j['skippedTracks'] as List? ?? const []));
      (j['recentRecs'] as Map? ?? const {}).forEach((k, v) {
        if (v is num) _recentRecs['$k'] = v.toInt();
      });
      (j['favoriteArtists'] as Map? ?? const {}).forEach((k, v) {
        _favArtists['$k'] = [
          for (final t in (v as List? ?? const []))
            if (t is Map) Track.fromJson(Map<String, dynamic>.from(t)),
        ];
      });
      for (final name in List<String>.from(j['blockedArtists'] as List? ?? const [])) {
        _blocked.add(_norm(name));
        _blockedNames[_norm(name)] = name;
      }
      (j['follows'] as Map? ?? const {}).forEach((k, v) {
        if (v is Map) _follows['$k'] = (name: '${v['n'] ?? ''}', picture: v['p'] as String?);
      });
      (j['syncStamps'] as Map? ?? const {}).forEach((k, v) {
        if (v is! Map) return;
        final at = DateTime.tryParse('${v['at']}')?.toUtc();
        if (at != null) _syncStamps['$k'] = (at: at, del: v['x'] == true);
      });
      // Старые записи без отметки — «давние», любое новое изменение их перебьёт.
      final old = DateTime.utc(2020);
      for (final k in _disliked) {
        _syncStamps.putIfAbsent('d:$k', () => (at: old, del: false));
      }
      for (final k in _blocked) {
        _syncStamps.putIfAbsent('b:$k', () => (at: old, del: false));
      }
    } catch (e) {
      debugPrint('Волна: не удалось прочитать настройки: $e');
    }
  }

  Future<void> _save() async {
    try {
      await _file?.writeAsString(jsonEncode({
        'disliked': _disliked.toList(),
        'dislikedInfo': {
          for (final e in _dislikedInfo.entries)
            if (_disliked.contains(e.key)) e.key: {'title': e.value.title, 'artist': e.value.artist},
        },
        'dislikedArtists': _dislikedArtists,
        'blockedArtists': _blockedNames.values.toList(),
        'follows': {
          for (final e in _follows.entries)
            e.key: {'n': e.value.name, if (e.value.picture != null) 'p': e.value.picture},
        },
        'syncStamps': {
          for (final e in _syncStamps.entries)
            e.key: {'at': e.value.at.toIso8601String(), if (e.value.del) 'x': true},
        },
        'skippedArtists': _skippedArtists,
        'skippedTracks': _skippedTracks.toList(),
        'recentRecs': _recentRecs,
        'favoriteArtists': {
          for (final e in _favArtists.entries) e.key: [for (final t in e.value) t.toJson()],
        },
      }));
    } catch (_) {}
  }

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll('ё', 'е')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

  static final _split = RegExp(
    r'\s*[,&;]\s*|\s+(?:feat\.?|ft\.?|x|при участии|featuring)\s+',
    caseSensitive: false,
  );

  /// Все исполнители трека: из поля «исполнитель» и из «(feat. …)» в названии.
  static List<String> artistsOf(Track t) {
    final names = t.artist.split(_split).toList();
    final feat = RegExp(r'(?:feat\.?|ft\.?|при участии|w/)\s+([^\)\]]+)', caseSensitive: false)
        .firstMatch(t.title);
    if (feat != null) names.addAll(feat.group(1)!.split(_split));
    return names.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  }

  bool isDisliked(Track t) => _disliked.contains(_key(t));

  // Название (без мусора) → исполнители: чтобы не советовать то, что уже есть,
  // даже если у тебя этот трек с другой площадки.
  Map<String, Set<String>>? _owned;
  int _ownedFor = -1;

  static String _titleKey(String title) => _norm(MetaClean.clean(
      YoutubeSource.searchTitle(title)));

  /// Такой трек уже есть в медиатеке (или его версия с другой площадки).
  bool isOwnedLike(Track t) {
    if (store.findBySource(t.source, t.uri) != null) return true;
    if (_owned == null || _ownedFor != store.tracks.length) {
      _ownedFor = store.tracks.length;
      _owned = {};
      for (final o in store.tracks) {
        _owned!.putIfAbsent(_titleKey(o.title), () => {}).addAll(artistsOf(o).map(_norm));
      }
    }
    final key = _titleKey(t.title);
    if (key.isEmpty) return false;
    final mine = _owned![key];
    if (mine == null) return false;
    final theirs = artistsOf(t).map(_norm).toSet();
    // Совпало название и хоть один исполнитель (или исполнитель неизвестен).
    return mine.isEmpty ||
        theirs.isEmpty ||
        mine.contains(_norm(Track.unknownArtist)) ||
        mine.intersection(theirs).isNotEmpty;
  }

  /// Трек скрыт («не нравится») или кто-то из его исполнителей в чёрном списке.
  bool isBlocked(Track t) =>
      isDisliked(t) || (_blocked.isNotEmpty && artistsOf(t).any((a) => _blocked.contains(_norm(a))));

  bool isArtistBlocked(String name) => _blocked.contains(_norm(name));

  /// Исполнитель трека из чёрного списка (или null).
  String? blockedArtistOf(Track t) {
    for (final a in artistsOf(t)) {
      if (isArtistBlocked(a)) return _blockedNames[_norm(a)] ?? a;
    }
    return null;
  }

  /// Чёрный список исполнителей (как их написали).
  List<String> get blockedArtists => _blockedNames.values.toList()..sort();

  Future<void> blockArtist(String name) async {
    final n = _norm(name);
    if (n.isEmpty) return;
    _blocked.add(n);
    _blockedNames[n] = name.trim();
    _mark('b:$n');
    await _save();
    notifyListeners();
    final cur = player.current;
    if (cur != null && isBlocked(cur)) await player.next(userSkip: false);
  }

  Future<void> unblockArtist(String name) async {
    final n = _norm(name);
    _blocked.remove(n);
    _blockedNames.remove(n);
    _mark('b:$n', del: true);
    await _save();
    notifyListeners();
  }

  /// 👎 у трека: скрыть его (не будет играть в очередях и волне) или вернуть.
  Future<void> toggleDislike(Track t) async {
    final k = _key(t);
    if (_disliked.remove(k)) {
      _dislikedInfo.remove(k);
      _mark('d:$k', del: true);
      await _save();
      notifyListeners();
      return;
    }
    await dislike(t);
  }

  /// Треки, от которых отталкивается волна: лайки и часто слушаемые.
  List<({Track track, int weight})> _seeds() {
    final seeds = <({Track track, int weight})>[];
    for (final t in store.tracks) {
      final int w = (t.favorite ? 5 : 0) + (t.plays > 10 ? 10 : t.plays);
      if (w > 0) seeds.add((track: t, weight: w));
    }
    // Любимые исполнители со знакомства: заметны, пока своих лайков мало.
    final favWeight = seeds.length < 20 ? 6 : 2;
    for (final list in _favArtists.values) {
      for (final t in list) {
        seeds.add((track: t, weight: favWeight));
      }
    }
    if (seeds.isEmpty) {
      // Нет лайков — берём последние добавленные.
      final recent = List.of(store.tracks)
        ..sort((a, b) => b.addedAt.compareTo(a.addedAt));
      for (final t in recent.take(15)) {
        seeds.add((track: t, weight: 1));
      }
    }
    return seeds;
  }

  Track _pickWeighted(List<({Track track, int weight})> seeds) {
    final total = seeds.fold<int>(0, (s, e) => s + e.weight);
    var r = _rand.nextInt(total);
    for (final s in seeds) {
      r -= s.weight;
      if (r < 0) return s.track;
    }
    return seeds.last.track;
  }

  Future<String?> _scIdFor(Track seed) async {
    if (seed.source == TrackSource.soundcloud) return seed.uri;
    final k = _key(seed);
    if (_scIdCache.containsKey(k)) return _scIdCache[k];
    final m = await soundcloud.match(seed.artist, seed.title);
    return _scIdCache[k] = m?.uri;
  }

  /// Рекомендации по заданным трекам (для умного перемешивания).
  Future<List<Track>> recommendFrom(List<Track> tracks, {int size = 8}) =>
      _nextBatch(size: size, from: tracks);

  // ---------- Джем по треку и микс джема ----------
  // Волна, которая отталкивается не от всей медиатеки, а от заданных треков:
  // одного (джем по треку) или общих любимых треков всех в джеме.

  List<({Track track, int weight})>? _custom;
  String? _customLabel;
  bool _unfamiliar = false;

  /// Что сейчас играет вместо обычной волны: «Джем по треку «nuts»» и т. п.
  String? get radioLabel => _live ? _customLabel : null;

  /// Джем по треку: сначала сам трек, дальше — похожие на него.
  Future<void> startFromTrack(Track seed) => startCustom(
        [(track: seed, weight: 10)],
        label: 'Джем по треку «${seed.title}»',
        first: seed,
      );

  /// Волна по своему набору треков (вес — насколько сильно на него опираться).
  /// seeds == null — опора как у обычной волны (вся медиатека).
  /// unfamiliar — только исполнители, которых в медиатеке ещё нет.
  Future<void> startCustom(List<({Track track, int weight})>? seeds,
      {required String label,
      Track? first,
      bool unfamiliar = false,
      List<List<({Track track, int weight})>>? groups}) async {
    _custom = seeds;
    _groups = groups;
    _recentArtists.clear();
    _customLabel = label;
    _unfamiliar = unfamiliar;
    _loading = true;
    _error = null;
    notifyListeners();
    final who = _userId;
    try {
      final batch = await _nextBatch();
      if (who != _userId) return; // сменился аккаунт
      if (batch.isEmpty && first == null) {
        throw Exception('Не получилось подобрать треки. Проверь интернет и попробуй ещё раз');
      }
      _active = true;
      player.onQueueLow = _refillFn;
      if (first != null) _suggested.add(_key(first));
      await player.playTracks([if (first != null) first, ...batch], owner: this);
    } catch (e) {
      _error = e.toString().replaceFirst('Exception: ', '');
      _custom = null;
      _groups = null;
      _customLabel = null;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Исполнитель без «feat.», «x», «Official», «- Topic» и т. п. — чтобы
  /// «Artist», «Artist feat. Y» и канал «ArtistOfficial» считались одним.
  static String artistKey(String artist) {
    var a = artist.toLowerCase();
    a = a.split(RegExp(r'\s*(?:,|&|\+|\bfeat\.?|\bft\.?|\bx\b|\bи\b|\bwith\b|/)\s*')).first;
    a = a.replaceAll(RegExp(r'\b(official|music|vevo|records|- topic|topic)\b'), '');
    a = a.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
    return a.isEmpty ? artist.toLowerCase() : a;
  }

  /// Исполнители последних треков волны: подряд одного и того же не даём.
  final List<String> _recentArtists = [];
  static const _recentWindow = 14;

  /// Группы опор для джема: у каждого участника своя, треки чередуются.
  List<List<({Track track, int weight})>>? _groups;

  /// Чья группа подобрала трек (номер группы в миксе джема).
  final Map<String, int> _origin = {};
  int? originOf(Track t) => _origin[_key(t)];

  Future<List<Track>> _nextBatch({int size = 8, List<Track>? from}) async {
    final groups = from == null ? _groups : null;
    if (groups != null && groups.length > 1) {
      // Джем 50/50: рекомендации по вкусу каждого, по очереди.
      final per = (size / groups.length).ceil() + 1;
      final lists = <List<Track>>[];
      for (final (gi, g) in groups.indexed) {
        try {
          final got = await _recsFor(g, per);
          for (final t in got) {
            _origin[_key(t)] = gi;
          }
          lists.add(got);
        } catch (e) {
          debugPrint('Волна (участник): $e');
          lists.add(const []);
        }
      }
      final out = <Track>[];
      for (var i = 0; out.length < size; i++) {
        var any = false;
        for (final l in lists) {
          if (i < l.length) {
            out.add(l[i]);
            any = true;
          }
        }
        if (!any) break;
      }
      return out;
    }
    final seeds = from != null
        ? [for (final t in from) (track: t, weight: t.favorite ? 3 : 1)]
        : _custom ?? _seeds();
    return _recsFor(seeds, size, forWave: from == null);
  }

  // ---------- Память о советах ----------
  // Что уже советовали (волна и перемешивание) и когда. Хранится между
  // запусками: без неё после перезапуска снова шли те же самые треки.

  final Map<String, int> _recentRecs = {};

  /// Не советовать снова то, что советовали недавно: в первом проходе —
  /// за 10 дней, если кандидатов мало — хотя бы за последние полтора дня.
  static const _recMemoryStrict = Duration(days: 10);
  static const _recMemoryLoose = Duration(hours: 36);
  static const _recMemoryKeep = Duration(days: 21);

  bool _recentlyRecommended(String key, Duration within) {
    final at = _recentRecs[key];
    return at != null &&
        DateTime.now().millisecondsSinceEpoch - at < within.inMilliseconds;
  }

  void _rememberRecs(Iterable<Track> tracks) {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final t in tracks) {
      _recentRecs[_key(t)] = now;
    }
    final cut = now - _recMemoryKeep.inMilliseconds;
    _recentRecs.removeWhere((_, at) => at < cut);
    if (_recentRecs.length > 3000) {
      final old = _recentRecs.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
      for (final e in old.take(_recentRecs.length - 3000)) {
        _recentRecs.remove(e.key);
      }
    }
    unawaited(_save());
  }

  // ---------- Знакомые исполнители ----------

  Set<String>? _familiar;
  int _familiarFor = -1;

  static const _translit = {
    'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'д': 'd', 'е': 'e', 'ё': 'e',
    'ж': 'zh', 'з': 'z', 'и': 'i', 'й': 'i', 'к': 'k', 'л': 'l', 'м': 'm',
    'н': 'n', 'о': 'o', 'п': 'p', 'р': 'r', 'с': 's', 'т': 't', 'у': 'u',
    'ф': 'f', 'х': 'h', 'ц': 'c', 'ч': 'ch', 'ш': 'sh', 'щ': 'sh', 'ъ': '',
    'ы': 'y', 'ь': '', 'э': 'e', 'ю': 'yu', 'я': 'ya',
  };

  /// Ключи исполнителя для сравнения: «Моргенштерн» и «MORGENSHTERN»
  /// должны совпасть. Латиница сводится к похожему виду (sh/zh/ch, y→i).
  static Iterable<String> _artistKeys(String name) sync* {
    final k = artistKey(name);
    if (k.isEmpty) return;
    String loose(String s) => s
        .replaceAll('kh', 'h')
        .replaceAll('ck', 'k')
        .replaceAll('y', 'i')
        .replaceAll('j', 'i')
        .replaceAll('x', 'ks')
        .replaceAll('w', 'v')
        .replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
    final lat = k.split('').map((c) => _translit[c] ?? c).join();
    yield k;
    yield loose(lat);
  }

  /// Исполнители, которые уже есть в медиатеке (со всеми фитами) и
  /// которых выбрал при знакомстве.
  Set<String> _familiarArtists() {
    final n = store.tracks.length + _favArtists.length * 1000;
    final cached = _familiar;
    if (cached != null && _familiarFor == n) return cached;
    final out = <String>{};
    for (final t in store.tracks) {
      for (final a in artistsOf(t)) {
        out.addAll(_artistKeys(a));
      }
    }
    for (final list in _favArtists.values) {
      for (final t in list) {
        for (final a in artistsOf(t)) {
          out.addAll(_artistKeys(a));
        }
      }
    }
    _familiarFor = n;
    return _familiar = out;
  }

  bool _isFamiliar(Track t, Set<String> familiar) {
    for (final a in artistsOf(t)) {
      for (final k in _artistKeys(a)) {
        if (familiar.contains(k)) return true;
      }
    }
    return false;
  }

  /// Подбор треков.
  /// forWave — для «Моей волны» (учитывается режим и её память о показанном);
  /// иначе — для перемешивания и «похожего после плейлиста».
  Future<List<Track>> _recsFor(List<({Track track, int weight})> seeds, int size,
      {bool forWave = true}) async {
    if (seeds.isEmpty) {
      throw Exception(
          'Добавь в медиатеку несколько треков и добавь их в любимые — волна подстроится под них');
    }
    final who = _userId;
    final unfamiliar = forWave && _unfamiliar;
    final candidates = <Track>[];
    // Сколько разных опор «посоветовали» трек: чем больше, тем он ближе к вкусу.
    final votes = <String, int>{};
    final picked = <String>{};
    final seedArtists = <String>{};
    final attempts = unfamiliar ? 14 : 9;
    for (var attempt = 0; attempt < attempts && candidates.length < size * 6; attempt++) {
      final seed = _pickWeighted(seeds);
      if (!picked.add(seed.id) && picked.length < seeds.length) continue;
      // Опоры — от разных исполнителей, иначе всё похожее будет на одного.
      final sa = artistKey(seed.artist);
      if (!seedArtists.add(sa) && seedArtists.length < 4 && attempt < 6) continue;
      try {
        final id = await _scIdFor(seed);
        if (id == null) continue;
        for (final t in await soundcloud.related(id, limit: 40)) {
          final k = _key(t);
          votes[k] = (votes[k] ?? 0) + 1;
          if (votes[k] == 1) candidates.add(t);
        }
      } catch (e) {
        debugPrint('Волна: ${seed.title}: $e');
      }
    }

    if (who != _userId) return const [];

    final familiar = _familiarArtists();
    final isFam = {for (final t in candidates) _key(t): _isFamiliar(t, familiar)};
    final allowJunk = _allowedJunk();

    // Сколько в пачке может быть знакомых исполнителей — этим режимы и
    // отличаются: «Как обычно» — микс, «Незнакомое» — только новые.
    final famShare = !forWave
        ? 0.5
        : unfamiliar
            ? 0.0
            : _custom == null
                ? 0.35
                : 0.25;
    final famCap = (size * famShare).ceil();

    // Оценка: популярность, «голоса» опор, знакомые исполнители и заметная
    // доля случайности — чтобы каждый раз выходило по-разному.
    double score(Track t) {
      final st = SoundcloudSource.stats[t.uri];
      final plays = st == null || st.plays < 0 ? 5000 : st.plays;
      final likes = st == null || st.likes < 0 ? 50 : st.likes;
      var pop = log(plays + 10) / ln10; // 1 … ~7
      pop += min(1.0, log(likes + 1) / ln10 / 4);
      // В «Незнакомом» популярность важна меньше: ищем новое, а не хиты.
      var sc = unfamiliar ? pop * 0.5 : pop;
      sc += (votes[_key(t)] ?? 1) * (unfamiliar ? 0.5 : 0.9);
      if (isFam[_key(t)] == true && !unfamiliar) sc += 0.6;
      return sc + _rand.nextDouble() * (forWave ? 2.2 : 3.0);
    }

    candidates.removeWhere((t) => _junk(t, allowJunk));
    final scored = {for (final t in candidates) _key(t): score(t)};
    candidates.sort((a, b) => scored[_key(b)]!.compareTo(scored[_key(a)]!));
    final out = <Track>[];
    final used = <String>{};
    var famCount = 0;

    bool ok(Track t, {required bool strict}) {
      final k = _key(t);
      final raw = t.artist.toLowerCase();
      final artist = artistKey(t.artist);
      if (isBlocked(t)) return false;
      // В волне — не повторяем показанное за эту сессию.
      if (forWave && _suggested.contains(k)) return false;
      // И недавно советованное (в том числе в прошлые запуски).
      if (_recentlyRecommended(k, strict ? _recMemoryStrict : _recMemoryLoose)) return false;
      if ((_dislikedArtists[raw] ?? 0) >= 2) return false;
      // Быстро пропущенное — не предлагаем; часто пропускаемых — реже.
      if (_skippedTracks.contains(k)) return false;
      final skips = _skippedArtists[raw] ?? 0;
      if (strict && skips > 0 && _rand.nextDouble() < min(0.85, skips * 0.25)) return false;
      if (isOwnedLike(t)) return false;
      final fam = isFam[k] == true;
      if (unfamiliar && fam) return false;
      if (strict && fam && famCount >= famCap) return false;
      // Почти никем не слушанное — в первом проходе пропускаем.
      final st = SoundcloudSource.stats[t.uri];
      if (strict && !unfamiliar && st != null && st.plays >= 0 && st.plays < 3000 && !fam) {
        return false;
      }
      // Один исполнитель — не больше одного трека в пачке
      // и не чаще, чем раз в ~14 треков волны.
      if (used.contains(artist)) return false;
      if (strict && forWave && _recentArtists.contains(artist)) return false;
      return true;
    }

    for (final strict in const [true, false]) {
      for (final t in candidates) {
        if (out.length >= size) break;
        if (!ok(t, strict: strict) || out.contains(t)) continue;
        used.add(artistKey(t.artist));
        if (isFam[_key(t)] == true) famCount++;
        out.add(t);
      }
      if (out.length >= size ~/ 2 + 1) break;
    }
    if (forWave) {
      for (final t in out) {
        _suggested.add(_key(t));
        _recentArtists.add(artistKey(t.artist));
      }
      if (_recentArtists.length > _recentWindow) {
        _recentArtists.removeRange(0, _recentArtists.length - _recentWindow);
      }
    }
    _rememberRecs(out);
    // Порядок внутри пачки тоже перемешиваем: иначе первым всегда шёл бы
    // самый «весомый» трек.
    return out..shuffle(_rand);
  }

  /// Что обычно оказывается «хуетой» в похожих на SoundCloud: перезаливы с
  /// эффектами, минусовки, нарезки, часовые миксы.
  static final _junkPatterns = <String, RegExp>{
    'sped': RegExp(r'sped\s*up|speed\s*up|nightcore|ускор', caseSensitive: false),
    'slowed': RegExp(r'slowed|reverb|замедл', caseSensitive: false),
    'remix': RegExp(r'\bremix\b|рем[иі]кс|\bflip\b|\bbootleg\b|mashup', caseSensitive: false),
    'cover': RegExp(r'\bcover\b|кавер|караоке|karaoke|instrumental|минус', caseSensitive: false),
    'beat': RegExp(r'type\s*beat|(^|[\s(\[])бит($|[\s)\]])|free\s*beat|\(prod\.?\s*by[^)]*\)\s*\[?free', caseSensitive: false),
    'fx': RegExp(r'8d\b|bass\s*boost|tiktok|тикток|ringtone|рингтон|1\s*hour|10\s*hours|час(овая)?\s*версия|loop', caseSensitive: false),
    'mix': RegExp(r'\bdj\s*set|\bmixtape|\bmix\s*20\d\d|podcast|подкаст|live\s*set|сборник', caseSensitive: false),
  };

  /// Если такого в медиатеке много (≥3), значит, тебе это нравится — не режем.
  Set<String> _allowedJunk() {
    final out = <String>{};
    _junkPatterns.forEach((name, re) {
      var n = 0;
      for (final t in store.tracks) {
        if (re.hasMatch(t.title)) n++;
        if (n >= 3) {
          out.add(name);
          break;
        }
      }
    });
    return out;
  }

  bool _junk(Track t, Set<String> allowed) {
    final d = t.durationMs;
    if (d != null && (d < 90000 || d > 9 * 60000)) return true;
    for (final e in _junkPatterns.entries) {
      if (!allowed.contains(e.key) && e.value.hasMatch(t.title)) return true;
    }
    // Почти без прослушиваний и лайков — обычно чья-то заливка «для себя».
    final st = SoundcloudSource.stats[t.uri];
    if (st != null && st.plays >= 0 && st.plays < 300 && st.likes < 5) return true;
    return false;
  }

  Future<void> start() async {
    _custom = null;
    _groups = null;
    _recentArtists.clear();
    _customLabel = null;
    _unfamiliar = false;
    _loading = true;
    _error = null;
    notifyListeners();
    final who = _userId;
    try {
      final batch = await _nextBatch();
      if (who != _userId) return; // сменился аккаунт
      if (batch.isEmpty) {
        throw Exception('Не получилось подобрать треки. Проверь интернет и попробуй ещё раз');
      }
      _active = true;
      player.onQueueLow = _refillFn;
      await player.playTracks(batch, owner: this);
    } catch (e) {
      _error = e.toString().replaceFirst('Exception: ', '');
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  void stop() {
    _active = false;
    _custom = null;
    _groups = null;
    _customLabel = null;
    if (identical(player.onQueueLow, _refillFn)) player.onQueueLow = null;
    notifyListeners();
  }

  bool _refilling = false;

  Future<void>? _refillRun;
  late final Future<void> Function() _refillFn = _refill;

  /// Подкачка уже идёт — ждём её же, а не запускаем вторую.
  Future<void> _refill() {
    if (!_live || !isWaveTrack(player.current)) return Future.value();
    return _refillRun ??= _doRefill().whenComplete(() => _refillRun = null);
  }

  Future<void> _doRefill() async {
    // Волна дозаправляется, только пока играет она сама.
    if (_refilling) return;
    _refilling = true;
    final who = _userId;
    try {
      final batch = await _nextBatch();
      if (who != _userId) return; // сменился аккаунт
      // Джем по треку понемногу «плывёт»: сыгранные треки тоже становятся опорой.
      final c = _custom;
      if (c != null && c.length < 40) {
        final cur = player.current;
        if (cur != null) c.add((track: cur, weight: 2));
      }
      player.appendAll(batch);
    } catch (e) {
      debugPrint('Волна: $e');
    } finally {
      _refilling = false;
    }
  }

  /// ♥ — трек в медиатеку и избранное, волна будет чаще давать похожее.
  void like(Track t) {
    var saved = store.findBySource(t.source, t.uri);
    if (saved == null) {
      store.addTracks([t.copyWith(favorite: true)]);
      saved = store.findBySource(t.source, t.uri);
    } else if (!saved.favorite) {
      store.toggleFavorite(saved.id);
    }
    notifyListeners();
  }

  /// «Не нравится» — трек больше не попадётся, а после двух дизлайков
  /// исполнитель тоже исчезнет из волны.
  Future<void> dislike(Track t) async {
    _disliked.add(_key(t));
    _dislikedInfo[_key(t)] = (title: t.title, artist: t.artist);
    _mark('d:${_key(t)}');
    final a = t.artist.toLowerCase();
    _dislikedArtists[a] = (_dislikedArtists[a] ?? 0) + 1;
    await _save();
    notifyListeners();
    if (player.current?.id == t.id) await player.next(userSkip: false);
  }

  Future<void> resetDislikes() async {
    for (final k in _disliked) {
      _mark('d:$k', del: true);
    }
    _disliked.clear();
    _dislikedInfo.clear();
    _dislikedArtists.clear();
    await _save();
    notifyListeners();
  }

  int get dislikedCount => _disliked.length;

  /// Скрытые треки списком (ключ, название, исполнитель). У старых записей
  /// без сведений ищем трек в медиатеке.
  List<({String key, String title, String artist})> get dislikedTracks {
    if (_disliked.any((k) => !_dislikedInfo.containsKey(k))) {
      // Названия подтянутся в фоне (из медиатеки или SoundCloud).
      Future.microtask(resolveDislikedNames);
    }
    return [
      for (final k in _disliked)
        _dislikedInfo[k] != null
            ? (key: k, title: _dislikedInfo[k]!.title, artist: _dislikedInfo[k]!.artist)
            : (key: k, title: 'Загружаю название…', artist: k.split(':').first),
    ];
  }

  bool _resolving = false;

  /// Дописывает названия старым скрытым трекам с SoundCloud (без сведений).
  Future<void> resolveDislikedNames() async {
    if (_resolving) return;
    _resolving = true;
    var changed = false;
    try {
      final known = {for (final t in store.tracks) _key(t): t};
      for (final k in _disliked.toList()) {
        if (_dislikedInfo.containsKey(k)) continue;
        final t = known[k];
        if (t != null) {
          _dislikedInfo[k] = (title: t.title, artist: t.artist);
          changed = true;
          continue;
        }
        if (!k.startsWith('soundcloud:')) continue;
        try {
          final sc = await soundcloud.trackById(k.substring('soundcloud:'.length));
          if (sc != null) {
            _dislikedInfo[k] = (title: sc.title, artist: sc.artist);
            changed = true;
          }
        } catch (_) {}
      }
    } finally {
      _resolving = false;
    }
    if (changed) {
      await _save();
      notifyListeners();
    }
  }

  /// Вернуть один скрытый трек.
  Future<void> undislikeKey(String key) async {
    if (!_disliked.remove(key)) return;
    _dislikedInfo.remove(key);
    _mark('d:$key', del: true);
    await _save();
    notifyListeners();
  }
}
