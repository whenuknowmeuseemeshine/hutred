import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'bg_downloads.dart';
import 'relay.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding, WidgetsBindingObserver, AppLifecycleState;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/track.dart';
import 'library_store.dart';
import 'dpi_bypass.dart';
import 'soundcloud_source.dart';
import 'youtube_source.dart';

/// Загрузки, как в Spotify: скачанные треки и их обложки лежат в папке
/// приложения (не в кэше, который можно очистить) и играют без интернета.
/// Можно скачать отдельный трек, плейлист или «Избранное» целиком —
/// тогда новые треки в них скачиваются сами.
class OfflineService extends ChangeNotifier {
  OfflineService({
    required this.store,
    required this.youtube,
    required this.soundcloud,
  }) {
    _instance = this;
    store.addListener(_onLibraryChanged);
  }

  /// Для обложек: виджету проще спросить напрямую.
  static OfflineService? _instance;
  static OfflineService? get instance => _instance;

  final LibraryStore store;
  final YoutubeSource youtube;
  final SoundcloudSource soundcloud;

  /// Где играть трек из Spotify (находит его на SoundCloud/YouTube).
  Future<Track?> Function(Track track)? resolveSpotify;

  /// Версия, которую пользователь выбрал в «Другая версия».
  Track Function(Track track)? preferred;

  /// Свой файл, которого нет на устройстве, — копия из облака.
  Future<String?> Function(Track track)? cloudFile;

  final _http = http.Client();
  Directory? _dir;
  File? _manifest;

  /// Ключ трека → {audio: путь, cover: путь}.
  final Map<String, Map<String, String>> _files = {};

  /// Плейлисты, которые скачиваются целиком ('favorites' — «Избранное»).
  final Set<String> _pinned = {};
  final Set<String> _youtubeImports = {};
  Future<void> _saving = Future<void>.value();
  bool _discardActive = false;

  final Set<String> _queue = {};
  // Телефон: что сейчас качает система (ключ → трек) и что качаем по-старому
  // (системе не отдать: свои файлы, ссылки, или фоновая загрузка не удалась).
  final Map<String, Track> _bg = {};
  final Set<String> _legacy = {};
  bool _bgPumping = false;
  final Set<String> _failed = {};
  String? _active;
  bool _online = true;
  Timer? _probe;
  _LifeWatch? _lifeWatch;

  static String keyOf(Track t) => '${t.source.name}:${t.uri}';

  bool get online => _online;
  /// Папка с загрузками.
  Directory? get folder => _dir;

  bool isDownloaded(Track t) => _files[keyOf(t)]?['audio'] != null;
  bool isDownloading(Track t) {
    if (_bg.containsKey(keyOf(t))) return true;
    final k = keyOf(t);
    return _active == k || _queue.contains(k);
  }

  bool isPinned(String? playlistId) => _pinned.contains(playlistId ?? 'favorites');

  /// Плейлист скачан: его скачивают целиком или все его треки уже на устройстве.
  bool isPlaylistDownloaded(String? playlistId) {
    if (isPinned(playlistId)) return true;
    final list = _tracksOf(playlistId ?? 'favorites');
    return list.isNotEmpty && list.every(isDownloaded);
  }

  /// Ключи треков, которые скачаны в составе скачанных плейлистов.
  Set<String> get playlistTrackKeys => {
        for (final id in _pinned) ..._tracksOf(id).map(keyOf),
      };
  int get count => _files.values.where((f) => f['audio'] != null).length;
  int get pending => _queue.length + _bg.length + (_active == null ? 0 : 1);

  /// Путь к скачанному звуку или null.
  String? audioFor(Track t) {
    final raw = _files[keyOf(t)]?['audio'];
    if (raw == null) return null;
    final p = fixPath(raw);
    return File(p).existsSync() ? p : null;
  }

  /// На iPhone после переустановки/обновления (SideStore, iloader) папка
  /// приложения получает новый адрес, и сохранённые полные пути
  /// перестают работать. Переносим путь в текущую папку приложения.
  static String fixPath(String p) {
    if (kIsWeb || !Platform.isIOS) return p;
    final m = RegExp(r'^.*?/Data/Application/[0-9A-Fa-f-]{36}').firstMatch(p);
    final home = Platform.environment['HOME'];
    if (m == null || home == null || p.startsWith(home)) return p;
    return home + p.substring(m.end);
  }

  Map<String, String>? _covers;

  /// Путь к скачанной обложке по её ссылке или null.
  String? coverForUrl(String url) {
    _covers ??= {
      for (final f in _files.values)
        if (f['coverUrl'] != null && f['cover'] != null) f['coverUrl']!: fixPath(f['cover']!),
    };
    return _covers![url];
  }

  @override
  void notifyListeners() {
    _covers = null;
    super.notifyListeners();
  }

  Future<void> load() async {
    try {
      final base = await getApplicationSupportDirectory();
      _dir = Directory('${base.path}${Platform.pathSeparator}offline');
      await _dir!.create(recursive: true);
      _manifest = File('${_dir!.path}${Platform.pathSeparator}downloads.json');
      if (await _manifest!.exists()) {
        final j = jsonDecode(await _manifest!.readAsString());
        if (j is Map) {
          (j['files'] as Map? ?? const {}).forEach((k, v) {
            if (v is Map) _files['$k'] = Map<String, String>.from(v);
          });
          _pinned.addAll(List<String>.from(j['pinned'] as List? ?? const []));
          _youtubeImports.addAll(
              List<String>.from(j['youtubeImports'] as List? ?? const []));
        }
      }
    } catch (e) {
      debugPrint('[Загрузки] $e');
    }
    unawaited(checkOnline());
    // Раз в 30 секунд проверяем, появился ли / пропал ли интернет.
    _probe = Timer.periodic(const Duration(seconds: 30), (_) => checkOnline());
    // Сеть сменилась (Wi-Fi ↔ мобильная, пропала и вернулась) или
    // приложение вернулось из фона — проверяем сразу, не ждём 30 секунд.
    _changeSub ??= Connectivity().onConnectivityChanged.listen((_) => _netChanged());
    WidgetsBinding.instance.addObserver(_lifeWatch = _LifeWatch(this));
    if (BgDownloads.supported) {
      unawaited(BgDownloads.start(
        onDone: _bgDone,
        onFailed: _bgFailed,
        active: (keys) {
          for (final k in keys) {
            final t = _findByKey(k);
            if (t != null) _bg[k] = t;
          }
          notifyListeners();
        },
      ));
    }
    _onLibraryChanged();
  }

  /// Система докачала трек (возможно, пока приложение было закрыто).
  Future<void> _bgDone(String k, String path) async {
    final t = _bg.remove(k) ?? _findByKey(k);
    try {
      final f = File(path);
      if (_dir == null || !await f.exists() || await f.length() < 1024) {
        _bgFailed(k);
        return;
      }
      final ext = await BgDownloads.sniffExtension(path);
      final safe = k.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final sep = Platform.pathSeparator;
      final dest = '${_dir!.path}$sep$safe.$ext';
      if (path != dest) {
        final old = File(dest);
        if (await old.exists()) await old.delete();
        await f.rename(dest);
      }
      final entry = <String, String>{'audio': dest};
      final art = t?.artworkUrl;
      if (art != null && art.startsWith('http')) {
        try {
          final r = await _http.get(Uri.parse(art)).timeout(const Duration(seconds: 15));
          if (r.statusCode == 200) {
            final cover = '${_dir!.path}$sep${safe}_cover.jpg';
            await File(cover).writeAsBytes(r.bodyBytes);
            entry['cover'] = cover;
            entry['coverUrl'] = art;
          }
        } catch (_) {}
      }
      _files[k] = entry;
      _extra.remove(k);
      _failed.remove(k);
      await _save();
    } catch (e) {
      debugPrint('[Загрузки] фон $k: $e');
    } finally {
      notifyListeners();
    }
  }

  /// Фоновая загрузка не вышла — качаем по-старому, пока приложение открыто.
  void _bgFailed(String k) {
    _bg.remove(k);
    if (_files.containsKey(k)) return;
    _legacy.add(k);
    _queue.add(k);
    notifyListeners();
    unawaited(_pump());
  }

  /// Телефон: отдаём очередь системному загрузчику (YouTube, SoundCloud и
  /// найденные для Spotify треки — через сервер Hutred).
  Future<void> _pumpBackground() async {
    if (_bgPumping) return;
    _bgPumping = true;
    try {
      // Порциями: для треков Spotify сначала ищем, где их играть.
      final batch = [for (final k in _queue) if (!_legacy.contains(k)) k].take(25).toList();
      if (batch.isEmpty) return;
      final items = <String, (String, String, String, String)>{};
      final tracks = <String, Track>{};
      for (final k in batch) {
        _queue.remove(k);
        final t = _findByKey(k);
        if (t == null) continue;
        var src = preferred?.call(t) ?? t;
        if (src.source == TrackSource.spotify) {
          try {
            src = await resolveSpotify?.call(src).timeout(const Duration(seconds: 40)) ?? t;
          } catch (_) {}
        }
        final kind = switch (src.source) {
          TrackSource.youtube => 'yt',
          TrackSource.soundcloud => 'sc',
          _ => null,
        };
        if (kind == null) {
          _legacy.add(k);
          _queue.add(k);
          continue;
        }
        final safe = k.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
        items[k] = (kind, src.uri, '${t.artist} — ${t.title}', '$safe.download');
        tracks[k] = t;
      }
      final ok = await BgDownloads.enqueue(items, wifiOnly: wifiOnly());
      for (final k in items.keys) {
        if (ok.contains(k)) {
          _bg[k] = tracks[k]!;
        } else {
          _legacy.add(k);
          _queue.add(k);
        }
      }
    } finally {
      _bgPumping = false;
      notifyListeners();
      // То, что системе не отдать, качаем как раньше.
      if (_queue.isNotEmpty) unawaited(_pump());
    }
  }

  StreamSubscription<List<ConnectivityResult>>? _changeSub;
  Timer? _settle;

  void _netChanged() {
    // Сети нужна секунда-другая, чтобы заработать по-настоящему.
    _settle?.cancel();
    _settle = Timer(const Duration(seconds: 2), () async {
      await DpiBypass.ensureAlive();
      await checkOnline();
    });
  }

  Future<void> _save() {
    return _saving = _saving.then((_) async {
      final manifest = _manifest;
      if (manifest == null) return;
      try {
        final tmp = File('${manifest.path}.tmp');
        await tmp.writeAsString(jsonEncode({
          'files': _files,
          'pinned': _pinned.toList(),
          'youtubeImports': _youtubeImports.toList(),
        }));
        await tmp.rename(manifest.path);
      } catch (e) {
        debugPrint('[Загрузки] Не удалось сохранить список: $e');
      }
    });
  }

  /// Быстрая проверка связи (без лишних пакетов).
  Future<bool> checkOnline() async {
    // Интернет есть, если удался хоть один способ: DNS или просто TCP до
    // Cloudflare/Google (DNS у оператора может висеть после смены сети).
    Future<bool> dns() async {
      final r = await InternetAddress.lookup('api.soundcloud.com');
      return r.isNotEmpty && r.first.rawAddress.isNotEmpty;
    }

    Future<bool> tcp(String ip) async {
      final s = await Socket.connect(ip, 443, timeout: const Duration(seconds: 4));
      s.destroy();
      return true;
    }

    // Неудача одного способа не должна «победить» в гонке — её задерживаем.
    Future<bool> late() => Future<bool>.delayed(const Duration(seconds: 5), () => false);
    Future<bool> race(Future<bool> f) =>
        f.then<bool>((v) => v ? Future<bool>.value(true) : late(), onError: (_) => late());

    var ok = false;
    try {
      ok = await Future.any<bool>([race(dns()), race(tcp('1.1.1.1')), race(tcp('8.8.8.8'))])
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      ok = false;
    }
    if (ok != _online) {
      _online = ok;
      debugPrint('[Сеть] ${ok ? 'есть' : 'нет'} интернета');
      notifyListeners();
      if (ok) {
        unawaited(DpiBypass.ensureAlive());
        _failed.removeAll(_youtubeImports);
        _onLibraryChanged();
        _pump();
      }
    }
    return ok;
  }

  // ---------- Что скачивать ----------

  void download(Track t) {
    final k = keyOf(t);
    if (isDownloaded(t) || _active == k || _bg.containsKey(k)) return;
    _failed.remove(k);
    _queue.add(k);
    notifyListeners();
    _pump();
  }

  void downloadAll(Iterable<Track> tracks) {
    for (final t in tracks) {
      final k = keyOf(t);
      if (!isDownloaded(t) && _active != k && !_failed.contains(k) && !_bg.containsKey(k)) {
        _queue.add(k);
      }
    }
    notifyListeners();
    _pump();
  }

  /// Импортированный с YouTube трек скачивается отдельно от плейлистов.
  Future<void> keepYoutubeImports(Iterable<Track> tracks) async {
    final missing = <Track>[];
    for (final t in tracks) {
      final key = keyOf(t);
      _youtubeImports.add(key);
      _failed.remove(key);
      if (_active == key) _discardActive = false;
      if (audioFor(t) == null) {
        _files.remove(key);
        missing.add(t);
      }
    }
    await _save();
    downloadAll(missing.where((t) => _youtubeImports.contains(keyOf(t))));
  }

  Future<void> remove(Track t) async {
    final k = keyOf(t);
    _queue.remove(k);
    _youtubeImports.remove(k);
    if (_active == k) _discardActive = true;
    final f = _files.remove(k);
    for (final p in [f?['audio'], f?['cover']]) {
      if (p == null) continue;
      try {
        await File(fixPath(p)).delete();
      } catch (_) {}
    }
    await _save();
    notifyListeners();
  }

  /// Скачать плейлист (null — «Избранное») целиком и докачивать новое.
  Future<void> pin(String? playlistId, bool on) async {
    final id = playlistId ?? 'favorites';
    if (on) {
      _pinned.add(id);
      downloadAll(_tracksOf(id));
    } else {
      _pinned.remove(id);
      // Убираем загрузки, которые больше ни одному скачанному плейлисту не нужны.
      final keep = {
        ..._youtubeImports,
        for (final p in _pinned) ..._tracksOf(p).map(keyOf),
      };
      for (final t in _tracksOf(id)) {
        if (!keep.contains(keyOf(t))) remove(t);
      }
    }
    notifyListeners();
    await _save();
  }

  List<Track> _tracksOf(String id) {
    if (id == 'favorites') return store.favorites;
    final p = store.playlistById(id);
    return p == null ? const [] : store.tracksOf(p);
  }

  void _onLibraryChanged() {
    if (_pinned.isEmpty && _youtubeImports.isEmpty) return;
    final want = <Track>[
      for (final p in _pinned) ..._tracksOf(p),
      for (final t in store.tracks)
        if (_youtubeImports.contains(keyOf(t))) t,
    ];
    final missing = want.where((t) =>
        !isDownloaded(t) && !isDownloading(t) && !_failed.contains(keyOf(t)));
    if (missing.isNotEmpty) downloadAll(missing);
  }

  Future<void> removeAll() async {
    _queue.clear();
    _pinned.clear();
    _youtubeImports.clear();
    _discardActive = true;
    _files.clear();
    try {
      if (_dir != null && await _dir!.exists()) {
        await _dir!.delete(recursive: true);
        await _dir!.create(recursive: true);
      }
    } catch (_) {}
    await _save();
    notifyListeners();
  }

  Future<int> sizeBytes() async {
    var total = 0;
    for (final f in _files.values) {
      for (final p in [f['audio'], f['cover']]) {
        if (p == null) continue;
        try {
          total += await File(p).length();
        } catch (_) {}
      }
    }
    return total;
  }

  // ---------- Сама загрузка (по одному треку) ----------

  Track? _findByKey(String k) {
    for (final t in store.tracks) {
      if (keyOf(t) == k) return t;
    }
    return _extra[k];
  }

  /// Треки не из медиатеки (например, из поиска), которые попросили скачать.
  final Map<String, Track> _extra = {};

  void downloadTrack(Track t) {
    if (store.findBySource(t.source, t.uri) == null) _extra[keyOf(t)] = t;
    download(t);
  }

  /// Качать только по Wi-Fi (на телефоне).
  bool Function() wifiOnly = () => false;

  /// Загрузки ждут Wi-Fi (сейчас мобильный интернет).
  bool waitingForWifi = false;
  StreamSubscription<List<ConnectivityResult>>? _netSub;

  Future<bool> _onCellular() async {
    if (!(Platform.isAndroid || Platform.isIOS)) return false;
    try {
      final r = await Connectivity().checkConnectivity();
      return r.contains(ConnectivityResult.mobile) &&
          !r.contains(ConnectivityResult.wifi) &&
          !r.contains(ConnectivityResult.ethernet);
    } catch (_) {
      return false;
    }
  }

  Future<void> _pump() async {
    if (_queue.isEmpty || !_online || _dir == null) return;
    // Телефон с сервером Hutred: качает система, даже когда приложение закрыто.
    if (BgDownloads.supported && HutredRelay.available &&
        _queue.any((k) => !_legacy.contains(k))) {
      await _pumpBackground();
      if (_queue.every((k) => !_legacy.contains(k))) return;
    }
    if (_active != null || _queue.isEmpty) return;
    if (wifiOnly() && await _onCellular()) {
      if (!waitingForWifi) {
        waitingForWifi = true;
        notifyListeners();
      }
      // Появится Wi-Fi — продолжим сами.
      _netSub ??= Connectivity().onConnectivityChanged.listen((_) => _pump());
      return;
    }
    if (waitingForWifi) {
      waitingForWifi = false;
      notifyListeners();
    }
    if (_active != null || _queue.isEmpty) return;
    final k = BgDownloads.supported && HutredRelay.available
        ? _queue.firstWhere(_legacy.contains, orElse: () => _queue.first)
        : _queue.first;
    _queue.remove(k);
    final t = _findByKey(k);
    if (t == null) {
      unawaited(_pump());
      return;
    }
    _active = k;
    _discardActive = false;
    notifyListeners();
    try {
      final audio = await _fetchAudio(preferred?.call(t) ?? t);
      if (_discardActive) return;
      if (audio == null) throw Exception('звук недоступен');
      final ext = audio.path.contains('.') ? audio.path.split('.').last : 'm4a';
      final safe = k.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final sep = Platform.pathSeparator;
      final dest = '${_dir!.path}$sep$safe.$ext';
      if (audio.path != dest) await audio.copy(dest);
      final entry = <String, String>{'audio': dest};
      final art = (_findByKey(k) ?? t).artworkUrl;
      if (art != null && art.startsWith('http')) {
        try {
          final r = await _http.get(Uri.parse(art)).timeout(const Duration(seconds: 15));
          if (r.statusCode == 200) {
            final cover = '${_dir!.path}$sep${safe}_cover.jpg';
            await File(cover).writeAsBytes(r.bodyBytes);
            entry['cover'] = cover;
            entry['coverUrl'] = art;
          }
        } catch (_) {}
      }
      if (_discardActive) {
        for (final path in [entry['audio'], entry['cover']]) {
          if (path == null) continue;
          try {
            await File(path).delete();
          } on FileSystemException {
            // Папка могла быть удалена при очистке загрузок.
          }
        }
        return;
      }
      _files[k] = entry;
      _extra.remove(k);
      await _save();
    } catch (e) {
      if (!_discardActive) _failed.add(k);
      debugPrint('[Загрузки] ${t.title}: $e');
    } finally {
      _active = null;
      notifyListeners();
      unawaited(_pump());
    }
  }

  Future<File?> _fetchAudio(Track t) async {
    switch (t.source) {
      case TrackSource.youtube:
        return youtube.cachedAudio(t.uri);
      case TrackSource.soundcloud:
        return soundcloud.cachedAudio(t.uri);
      case TrackSource.spotify:
        final found = await resolveSpotify?.call(t);
        return found == null || found.source == TrackSource.spotify
            ? null
            : _fetchAudio(found);
      case TrackSource.local:
        if (File(t.uri).existsSync()) return File(t.uri);
        final p = await cloudFile?.call(t);
        return p == null ? null : File(p);
      case TrackSource.url:
        final tmp = File('${_dir!.path}${Platform.pathSeparator}_download.tmp');
        final req = await _http.send(http.Request('GET', Uri.parse(t.uri)))
            .timeout(const Duration(seconds: 20));
        // Радио-потоки бесконечные — их не скачиваем.
        if (req.contentLength == null || req.statusCode != 200) return null;
        final sink = tmp.openWrite();
        await req.stream.pipe(sink);
        final ext = Uri.parse(t.uri).path.split('.').last;
        return tmp.rename('${tmp.path}.${ext.length <= 4 ? ext : 'mp3'}');
    }
  }

  @override
  void dispose() {
    _probe?.cancel();
    _settle?.cancel();
    _changeSub?.cancel();
    _netSub?.cancel();
    if (_lifeWatch case final watch?) WidgetsBinding.instance.removeObserver(watch);
    store.removeListener(_onLibraryChanged);
    if (identical(_instance, this)) _instance = null;
    _http.close();
    super.dispose();
  }
}

/// Приложение вернулось на экран — сразу проверяем связь.
class _LifeWatch with WidgetsBindingObserver {
  _LifeWatch(this.off);
  final OfflineService off;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) off._netChanged();
  }
}
