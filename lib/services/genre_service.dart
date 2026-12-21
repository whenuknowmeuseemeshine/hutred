import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';
import 'deezer_catalog.dart';
import 'soundcloud_source.dart';

/// Жанры треков — по исполнителю: сначала жанры, которые он сам ставит
/// своим трекам на SoundCloud (там почти весь андеграунд, а в России
/// SoundCloud идёт через наш сервер), потом каталог Deezer.
/// Ответы хранятся на устройстве — каждый исполнитель запрашивается один раз.
class GenreService extends ChangeNotifier {
  GenreService({this.soundcloud});
  final SoundcloudSource? soundcloud;

  static const _key = 'genres.v2';

  /// Исполнитель (в нижнем регистре) → жанры по-русски. Пустой список —
  /// «спрашивали, жанров нет», чтобы не спрашивать снова.
  final Map<String, List<String>> _byArtist = {};
  final Set<String> _queued = {};
  final List<String> _queue = [];
  bool _running = false;
  bool _loaded = false;
  Timer? _save;

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key);
      if (raw != null) {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        j.forEach((k, v) => _byArtist[k] = [for (final g in (v as List)) '$g']);
      }
    } catch (e) {
      debugPrint('[Жанры] не прочитал кэш: $e');
    }
    _loaded = true;
    _pump();
  }

  static String mainArtist(Track t) =>
      t.artist.split(RegExp(r'\s*(?:,|&|\bfeat\.?|\bft\.?)\s*')).first.trim();

  /// Жанры трека (может быть пусто, пока не узнали). Незнакомого исполнителя
  /// ставит в очередь — когда ответ придёт, слушатели обновятся.
  List<String> of(Track t) {
    final a = mainArtist(t);
    if (a.isEmpty || a == Track.unknownArtist) return const [];
    final k = a.toLowerCase();
    final g = _byArtist[k];
    if (g != null) return g;
    if (_queued.add(k)) {
      _queue.add(a);
      _pump();
    }
    return const [];
  }

  /// Самые частые жанры набора треков (для чипов), до [limit] штук.
  List<String> top(Iterable<Track> tracks, {int limit = 8}) {
    final count = <String, int>{};
    for (final t in tracks) {
      for (final g in of(t)) {
        count[g] = (count[g] ?? 0) + 1;
      }
    }
    final list = count.entries.where((e) => e.value >= 2).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in list.take(limit)) e.key];
  }

  Future<void> _pump() async {
    if (_running || !_loaded || _queue.isEmpty) return;
    _running = true;
    var changed = 0;
    try {
      while (_queue.isNotEmpty) {
        final a = _queue.removeAt(0);
        List<String> g;
        try {
          g = await _lookup(a);
        } catch (e) {
          // Нет сети или Deezer недоступен — спросим в другой раз.
          _queued.remove(a.toLowerCase());
          debugPrint('[Жанры] $a: $e');
          await Future.delayed(const Duration(seconds: 5));
          continue;
        }
        _byArtist[a.toLowerCase()] = g.toSet().toList();
        // Обновляем экран пачками, а не после каждого исполнителя.
        if (++changed % 8 == 0) notifyListeners();
        _saveSoon();
        // Не чаще ~5 запросов в секунду: у Deezer лимит 50 за 5 секунд.
        await Future.delayed(const Duration(milliseconds: 420));
      }
    } finally {
      _running = false;
      if (changed % 8 != 0) notifyListeners();
    }
  }

  Future<List<String>> _lookup(String artist) async {
    final out = <String>[];
    var scOk = false;
    if (soundcloud != null) {
      try {
        for (final raw in await soundcloud!.artistGenres(artist)) {
          for (final g in labels(raw)) {
            if (!out.contains(g)) out.add(g);
          }
        }
        scOk = true;
      } catch (e) {
        debugPrint('[Жанры] SoundCloud: $e');
      }
    }
    if (out.isEmpty) {
      try {
        for (final raw in await DeezerCatalog.artistGenres(artist)) {
          for (final g in labels(raw)) {
            if (!out.contains(g)) out.add(g);
          }
        }
      } catch (e) {
        // Оба источника не ответили — это сеть, а не «жанров нет»: спросим позже.
        if (!scOk) rethrow;
      }
    }
    return out.take(3).toList();
  }

  /// Строка жанра как её пишут на SoundCloud/Deezer («emo rap»,
  /// «Hip-hop & Rap», «Рэп») → понятные метки. Неизвестное отбрасываем:
  /// на SoundCloud в поле жанра пишут что угодно.
  static List<String> labels(String raw) {
    final g = raw.toLowerCase().replaceAll('ё', 'е');
    final out = <String>[];
    void add(bool hit, String label) {
      if (hit && !out.contains(label)) out.add(label);
    }

    bool has(List<String> ws) => ws.any(g.contains);
    add(has(['emo', 'эмо']), 'Эмо');
    add(has(['phonk', 'фонк']), 'Фонк');
    add(has(['drill', 'дрилл']), 'Дрилл');
    add(has(['hyperpop', 'гиперпоп', 'digicore']), 'Гиперпоп');
    add(has(['cloud', 'клауд']), 'Клауд');
    add(has(['trap', 'трэп', 'треп']), 'Трэп');
    add(has(['rap', 'hip', 'рэп', 'реп', 'хип']), 'Рэп');
    add(has(['r&b', 'rnb', 'r'n'b', 'soul', 'рнб']), 'R&B');
    add(has(['punk', 'панк']), 'Панк');
    add(has(['metal', 'метал']), 'Метал');
    add(has(['rock', 'рок']) && !g.contains('rocket'), 'Рок');
    add(has(['indie', 'инди']), 'Инди');
    add(has(['alternative', 'альтернатив']), 'Альтернатива');
    add(has(['lo-fi', 'lofi', 'лоуфай']), 'Лоу-фай');
    add(has(['ambient', 'эмбиент']), 'Эмбиент');
    add(has(['dubstep', 'дабстеп', 'bass']), 'Бейс');
    add(has(['house', 'techno', 'техно', 'edm', 'electro', 'электрон', 'dance', 'trance']),
        'Электроника');
    add(has(['pop', 'поп']) && !out.contains('Гиперпоп'), 'Поп');
    add(has(['jazz', 'джаз']), 'Джаз');
    add(has(['classical', 'классик']), 'Классика');
    add(has(['soundtrack', 'films', 'саундтрек']), 'Саундтреки');
    add(has(['chanson', 'шансон']), 'Шансон');
    add(has(['folk', 'фолк']), 'Фолк');
    add(has(['reggae', 'регги']), 'Регги');
    add(has(['k-pop', 'kpop', 'asian']), 'K-pop');
    add(has(['singer', 'songwriter', 'acoustic', 'акустик']), 'Акустика');
    return out;
  }

  void _saveSoon() {
    _save?.cancel();
    _save = Timer(const Duration(seconds: 3), () async {
      try {
        final p = await SharedPreferences.getInstance();
        await p.setString(_key, jsonEncode(_byArtist));
      } catch (_) {}
    });
  }

  /// Жанры Deezer по-русски.
  static String ru(String g) => switch (g.toLowerCase()) {
        'rap/hip hop' || 'rap' || 'hip hop' => 'Рэп',
        'pop' => 'Поп',
        'rock' => 'Рок',
        'alternative' => 'Альтернатива',
        'electro' || 'electronic' => 'Электроника',
        'dance' => 'Танцевальная',
        'r&b' => 'R&B',
        'metal' => 'Метал',
        'hard rock' => 'Хард-рок',
        'indie pop' => 'Инди-поп',
        'indie rock' || 'indie' => 'Инди',
        'techno/house' => 'Техно',
        'dubstep' => 'Дабстеп',
        'trance' => 'Транс',
        'soul & funk' || 'soul' || 'funk' => 'Соул',
        'jazz' => 'Джаз',
        'blues' => 'Блюз',
        'classical' => 'Классика',
        'reggae' => 'Регги',
        'folk' => 'Фолк',
        'country' => 'Кантри',
        'latin music' => 'Латино',
        'films/games' => 'Саундтреки',
        'singer & songwriter' => 'Авторская',
        'kids' => 'Детская',
        'chanson' => 'Шансон',
        'asian music' || 'k-pop' => 'K-pop',
        _ => g,
      };
}
