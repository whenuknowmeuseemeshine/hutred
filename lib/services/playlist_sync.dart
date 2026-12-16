import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/playlist.dart';
import '../models/track.dart';
import 'library_store.dart';
import 'transfer_service.dart';

/// Плейлисты, привязанные к оригиналу (Spotify, Яндекс Музыка, YouTube,
/// SoundCloud), обновляются вместе с ним:
/// - новые треки оригинала находятся и добавляются;
/// - убранные из оригинала — убираются из плейлиста (в медиатеке остаются);
/// - порядок — как в оригинале, свои добавленные треки остаются в конце;
/// - трек, который сам убрал из плейлиста, обратно не возвращается.
class PlaylistSync extends ChangeNotifier {
  PlaylistSync({required this.store, required this.transfer});

  final LibraryStore store;
  final TransferService transfer;

  /// Как часто сверять сами (при запуске и потом раз в столько).
  static const every = Duration(hours: 3);

  final Set<String> _running = {};
  Timer? _timer;

  bool isSyncing(String playlistId) => _running.contains(playlistId);

  void start() {
    // Чуть погодя после запуска — чтобы не мешать загрузке.
    Timer(const Duration(seconds: 30), () => unawaited(syncDue()));
    _timer = Timer.periodic(const Duration(minutes: 30), (_) => unawaited(syncDue()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Сверить все привязанные плейлисты, которые давно не сверялись.
  Future<void> syncDue() async {
    final now = DateTime.now();
    final due = [
      for (final p in store.playlists)
        if (p.isLinked && !p.isFollowed &&
            (p.syncedAt == null || now.difference(p.syncedAt!) > every))
          p.id,
    ];
    for (final id in due) {
      try {
        await sync(id);
      } catch (e) {
        debugPrint('[Плейлист из оригинала] $id: $e');
      }
    }
  }

  /// Привязать плейлист к ссылке и сразу сверить.
  Future<String> link(String playlistId, String url) async {
    final u = url.trim();
    if (!u.startsWith('http') && !u.startsWith('spotify:')) {
      throw Exception('Нужна ссылка на плейлист Spotify, Яндекс Музыки, YouTube или SoundCloud');
    }
    store.setPlaylistSource(playlistId, sourceUrl: u, sourceKeys: const {});
    try {
      return await sync(playlistId);
    } catch (_) {
      // Ссылка не читается — не оставляем плейлист привязанным к ней.
      unlink(playlistId);
      rethrow;
    }
  }

  void unlink(String playlistId) => store.setPlaylistSource(playlistId, unlink: true);

  static bool _real(String? id) => id != null && id.length > 1;

  /// Сверить один плейлист. Возвращает итог для сообщения.
  Future<String> sync(String playlistId) async {
    final p0 = store.playlistById(playlistId);
    if (p0 == null || !p0.isLinked) return 'Плейлист не привязан к оригиналу';
    if (!_running.add(playlistId)) return 'Уже обновляется';
    notifyListeners();
    try {
      final src = await transfer.readSource(p0.sourceUrl!).timeout(const Duration(seconds: 45));
      // Пустой ответ — скорее сбой, чем пустой плейлист: ничего не трогаем.
      if (src.items.isEmpty) {
        throw Exception('Не удалось прочитать оригинал — проверь, что он открыт по ссылке');
      }

      final keys = <String>[];
      final itemOf = <String, TransferItem>{};
      for (final i in src.items) {
        final k = TransferService.keyOf(i.artist, i.title);
        if (itemOf.containsKey(k)) continue;
        keys.add(k);
        itemOf[k] = i;
      }
      final before = Map<String, String>.from(p0.sourceKeys ?? const {});
      final map = Map<String, String>.from(before);

      // Сам убрал трек из плейлиста — больше не добавляем.
      for (final e in before.entries) {
        if (_real(e.value) && !p0.trackIds.contains(e.value)) map[e.key] = '-';
      }

      // Уже есть в медиатеке с тем же исполнителем и названием —
      // берём его, а не ищем и не плодим дубликаты.
      final libByKey = <String, String>{};
      for (final t in store.tracks) {
        libByKey.putIfAbsent(TransferService.keyOf(t.artist, t.title), () => t.id);
      }
      // Сначала — треки этого же плейлиста (при первой привязке).
      for (final id in p0.trackIds) {
        final t = store.byId(id);
        if (t != null) libByKey[TransferService.keyOf(t.artist, t.title)] = t.id;
      }

      final pending = <String>[];
      for (final k in keys) {
        final v = map[k];
        if (v == '-' || _real(v)) continue;
        final known = libByKey[k];
        if (known != null) {
          map[k] = known;
        } else {
          pending.add(k);
        }
      }

      // Ищем новые треки по 3 одновременно.
      var added = 0;
      final queue = List.of(pending);
      Future<void> worker() async {
        while (queue.isNotEmpty) {
          final k = queue.removeLast();
          Track? found;
          try {
            found = await transfer.matchItem(itemOf[k]!).timeout(const Duration(seconds: 40));
          } catch (_) {}
          if (found == null) {
            map[k] = '';
            continue;
          }
          store.addTracks([found], like: false);
          map[k] = (store.findBySource(found.source, found.uri) ?? found).id;
          added++;
        }
      }
      await Future.wait([for (var i = 0; i < 3; i++) worker()]);

      // Убранное из оригинала. Если оригинал прочитан не целиком или
      // ответ подозрительно короткий — ничего не убираем (только добавляем).
      final keySet = keys.toSet();
      final known = before.values.where(_real).length;
      final trustRemovals = !src.partial && !(known >= 10 && keys.length < known * 0.6);
      final removedIds = <String>{};
      for (final k in map.keys.toList()) {
        if (keySet.contains(k) || !trustRemovals) continue;
        final v = map.remove(k);
        if (_real(v)) removedIds.add(v!);
      }

      // Пока искали, плейлист могли поменять — берём свежий.
      final cur = store.playlistById(playlistId);
      if (cur == null) return 'Плейлист удалён';
      final fromSource = <String>[];
      for (final k in keys) {
        final v = map[k];
        if (_real(v) && !fromSource.contains(v)) fromSource.add(v!);
      }
      // Не доверяем удалениям — всё, чего нет в прочитанной части, остаётся.
      final sourceIds = trustRemovals
          ? {...fromSource, ...removedIds, ...before.values.where(_real)}
          : fromSource.toSet();
      final own = [for (final id in cur.trackIds) if (!sourceIds.contains(id)) id];
      final next = [...fromSource, ...own];
      final removed = cur.trackIds.where((id) => removedIds.contains(id) && !next.contains(id)).length;

      store.setPlaylistSource(playlistId,
          trackIds: next, sourceKeys: map, syncedAt: DateTime.now());
      final missing = keys.where((k) => map[k] == '').length;
      final summary = _summary(cur, added: added, removed: removed, missing: missing);
      // Прочитали не весь оригинал — честно говорим, а не «всё совпадает».
      return src.partial && src.notice != null ? '$summary. ${src.notice}' : summary;
    } finally {
      _running.remove(playlistId);
      notifyListeners();
    }
  }

  static String _summary(Playlist p, {required int added, required int removed, required int missing}) {
    final parts = [
      if (added > 0) 'добавлено $added',
      if (removed > 0) 'убрано $removed',
      if (missing > 0) 'не нашлось $missing',
    ];
    return parts.isEmpty
        ? '«${p.name}» уже совпадает с оригиналом'
        : '«${p.name}»: ${parts.join(', ')}';
  }
}
