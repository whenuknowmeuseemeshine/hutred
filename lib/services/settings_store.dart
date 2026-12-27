import 'dart:async';
import 'dart:math' show Random;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'local_profile.dart';

/// Готовый набор фоновых цветов.
class BackgroundPreset {
  const BackgroundPreset(this.id, this.name, this.ink, this.surface, this.raised);
  final String id;
  final String name;
  final Color ink;
  final Color surface;
  final Color raised;
}

const backgroundPresets = [
  BackgroundPreset('midnight', 'Полночь', Color(0xFF0D0F14), Color(0xFF151821), Color(0xFF1D212D)),
  BackgroundPreset('black', 'Чёрный', Color(0xFF000000), Color(0xFF0E0E0E), Color(0xFF1A1A1A)),
  BackgroundPreset('graphite', 'Графит', Color(0xFF18181A), Color(0xFF222225), Color(0xFF2D2D31)),
  BackgroundPreset('ocean', 'Океан', Color(0xFF09131F), Color(0xFF0F1D2E), Color(0xFF17293F)),
  BackgroundPreset('plum', 'Слива', Color(0xFF150D1B), Color(0xFF201528), Color(0xFF2C1E37)),
  BackgroundPreset('forest', 'Лес', Color(0xFF0B140F), Color(0xFF122019), Color(0xFF1B2C23)),
  BackgroundPreset('wine', 'Вино', Color(0xFF1A0B0E), Color(0xFF261216), Color(0xFF341A20)),
];

/// Стиль оформления: шрифт, скругления, фон. Цвета поверх него — свои.
class AppStyleInfo {
  const AppStyleInfo(this.id, this.name, this.hint, this.accent, this.background);
  final String id;
  final String name;
  final String hint;

  /// Цвет и фон, которые ставятся при выборе стиля (потом можно поменять).
  final Color accent;
  final String background;
}

const appStyles = [
  AppStyleInfo('mono', 'Моно', 'Чёрно-белый, спокойный', Color(0xFFEDEDED), 'black'),
  AppStyleInfo('glass', 'Стекло', 'Цветное свечение и мягкие формы', Color(0xFFA78BFA), 'midnight'),
  AppStyleInfo('sharp', 'Резкий', 'Крупный шрифт, острые углы', Color(0xFFD4FF3F), 'graphite'),
];

const accentPresets = <Color>[
  Color(0xFFFFB547), // янтарь
  Color(0xFF1ED760), // зелёный
  Color(0xFFFF4D5E), // красный
  Color(0xFFFF5FA2), // розовый
  Color(0xFFA78BFA), // фиолетовый
  Color(0xFF4DA3FF), // синий
  Color(0xFF2DD4BF), // бирюза
  Color(0xFFEDEDED), // белый
];

/// Настройки приложения: цвета и источники текстов/обложек.
class SettingsStore extends ChangeNotifier {
  // По умолчанию чёрно-белая тема: белый акцент на чёрном.
  Color _accent = const Color(0xFFEDEDED);
  String _backgroundId = 'black';
  String _style = 'mono';
  bool _youtubeLyrics = true;
  /// Брать треки с YouTube автоматически (поиск, волна, «где играть»). По умолчанию — нет: долго грузятся.
  bool _youtubeAuto = false;
  List<String> _sourceOrder = sourceNames.keys.toList();
  final Set<String> _sourcesOff = {};
  int _noticeSeen = 0;
  bool _monoLive = true;
  bool _widgetCover = true;
  bool _autoplayRecs = true;
  bool _startInTray = false;
  bool _geniusLyrics = true;
  bool _geniusCovers = true;
  bool _replaceYoutubeCovers = true;
  String _youtubeCookiesBrowser = '';
  double _volume = 1.0;
  bool _fullscreenCover = true;
  bool _fullscreenLyrics = true;
  bool _queuePanel = false;

  /// Фон шапки плейлиста на телефоне: id плейлиста ('fav' — любимые) →
  /// 'cover' (из обложки) или цвет '#rrggbb'.
  Map<String, String> _headerBg = {};
  static const defaultNavOrder = [
    'wave', 'library', 'search', 'playlists', 'jam', 'friends', 'transfer', 'settings'
  ];
  List<String> _navOrder = List.of(defaultNavOrder);

  /// Скрытые вкладки. null — ещё не настраивали: на телефоне по умолчанию
  /// видны только Волна, Медиатека, Плейлисты и Настройки.
  Set<String>? _hiddenTabs;
  static bool get _phone => Platform.isAndroid || Platform.isIOS;
  static const _phoneHidden = {'search', 'friends', 'transfer', 'playlists'};
  String? _waveBackground;
  /// История поиска — у каждого аккаунта своя (см. LocalProfile).
  final Map<String, List<String>> _histories = {};
  String _historyOf = LocalProfile.tag(null);
  List<String> _legacyHistory = [];
  List<String> get _searchHistory => _histories.putIfAbsent(_historyOf, () => []);
  String _aiBaseUrl = 'https://api.groq.com/openai/v1';
  String _aiKey = '';
  String _aiModel = 'whisper-large-v3';
  String _spotifyId = '';
  String _spotifySecret = '';
  bool _tintFromCover = false;
  bool _allowPhoneRotation = false;
  bool _cloudFiles = true;
  bool _spotifyCheck = true;
  bool _autoFavorite = true;
  bool _discordPresence = true;
  bool? _dpiBypass;
  String? _dpiStrategy;
  DateTime? _dpiTunedAt;
  bool _autoUpdate = true;
  bool _closeToTray = true;
  bool _crossfade = false;
  int _crossfadeMs = 6000;
  bool _fadePause = true;
  bool _gameMode = false;
  bool _guest = false;
  bool _dnsOnly = false;
  bool _shareOnline = true;
  String _relayMode = 'auto';
  String _vpnLink = '';
  List<String> _vpnServers = const [];
  int _vpnIndex = 0;
  bool _vpnOn = false;
  bool _likesMigrated = false;
  String _audioQuality = 'best';
  bool _wifiOnly = false;
  static const _defaultCacheLimitMb = 500;
  int _cacheLimitMb = _defaultCacheLimitMb;
  bool _discordTime = true;
  bool _discordButton = true;
  bool _discordHideOnPause = false;
  List<String> _lyricsOrder = const ['lrclib', 'youtube', 'genius'];
  bool _lyricsOnCover = true;
  String _vpnHwid = '';
  double _uiScale = 0;
  bool _eqOn = false;
  List<double> _eqGains = const [];
  bool _pickArtists = false;
  bool _pickTheme = false;
  String _discordAppId = '';
  File? _file;

  Color get accent => _accent;

  /// Сервер-посредник: auto, always или off.
  String get relayMode => _relayMode;
  set relayMode(String v) {
    _relayMode = v;
    _save();
  }

  /// Свой VPN-ключ (vless://, vmess://, trojan://, ss:// или ссылка-подписка).
  /// Работает только для трафика Hutred. Хранится только на этом устройстве.
  String get vpnLink => _vpnLink;
  List<String> get vpnServers => _vpnServers;
  int get vpnIndex => _vpnIndex;
  bool get vpnOn => _vpnOn;

  /// Плейлисты, закреплённые в меню рядом с вкладками. Они стоят в общем
  /// порядке вкладок как «pl:<id>» — их можно двигать в «Внешнем виде».
  List<String> get pinnedPlaylists => [
        for (final id in _navOrder)
          if (id.startsWith('pl:')) id.substring(3),
      ];
  bool isPlaylistPinned(String id) => _navOrder.contains('pl:$id');
  void setPlaylistPinned(String id, bool pinned) {
    _navOrder.remove('pl:$id');
    if (pinned) _insertBeforeSettings('pl:$id');
    _save();
  }

  void _insertBeforeSettings(String id) {
    final at = _navOrder.indexOf('settings');
    _navOrder.insert(at < 0 ? _navOrder.length : at, id);
  }

  /// Качество звука: best, normal или saver.
  String get audioQuality => _audioQuality;
  set audioQuality(String v) {
    _audioQuality = v;
    _save();
  }

  /// Качать загрузки только по Wi-Fi (телефон).
  bool get wifiOnly => _wifiOnly;
  set wifiOnly(bool v) {
    _wifiOnly = v;
    _save();
  }

  /// Лимит кэша прослушанного, МБ (0 — без лимита).
  int get cacheLimitMb => _cacheLimitMb;
  set cacheLimitMb(int v) {
    _cacheLimitMb = v;
    _save();
  }

  /// Discord: показывать время трека, кнопку «Слушать в Hutred», прятать на паузе.
  bool get discordTime => _discordTime;
  set discordTime(bool v) {
    _discordTime = v;
    _save();
  }

  bool get discordButton => _discordButton;
  set discordButton(bool v) {
    _discordButton = v;
    _save();
  }

  bool get discordHideOnPause => _discordHideOnPause;
  set discordHideOnPause(bool v) {
    _discordHideOnPause = v;
    _save();
  }

  /// Порядок источников текста: lrclib, youtube, genius.
  List<String> get lyricsOrder => _lyricsOrder;
  void moveLyricsSource(int from, int to) {
    final l = List.of(_lyricsOrder);
    if (to > from) to--;
    l.insert(to, l.removeAt(from));
    _lyricsOrder = l;
    _save();
  }

  /// Строка текста песни поверх обложки на экране плеера (телефон).
  bool get lyricsOnCover => _lyricsOnCover;
  set lyricsOnCover(bool v) {
    _lyricsOnCover = v;
    _save();
  }

  /// Уже перешли на «любимые = вся медиатека».
  bool get likesMigrated => _likesMigrated;
  set likesMigrated(bool v) {
    _likesMigrated = v;
    _save();
  }

  /// Масштаб интерфейса: 0 — на компьютере сам по размеру окна,
  /// на телефоне обычный размер (100 %). Свой на каждом устройстве.
  double get uiScale => _uiScale;
  set uiScale(double v) {
    _uiScale = v;
    _save();
  }

  /// Номер этого устройства для VPN-подписок с лимитом устройств.
  String get vpnHwid {
    if (_vpnHwid.isEmpty) {
      final r = Random.secure();
      _vpnHwid = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      _save();
    }
    return _vpnHwid;
  }
  void setVpn({String? link, List<String>? servers, int? index, bool? on}) {
    if (link != null) _vpnLink = link;
    if (servers != null) _vpnServers = servers;
    if (index != null) _vpnIndex = index;
    if (on != null) _vpnOn = on;
    _save();
  }

  /// Показывать друзьям, что я в сети и что слушаю.
  bool get shareOnline => _shareOnline;
  set shareOnline(bool v) {
    _shareOnline = v;
    _save();
  }

  /// Стиль, с которым запущено приложение: mono, glass или sharp.
  /// Меняется только после перезапуска — у стилей разная раскладка экранов.
  String get style => _activeStyle ?? _style;
  String? _activeStyle;

  /// Выбранный стиль (может ещё не действовать — до перезапуска).
  String get chosenStyle => _style;
  bool get styleRestartNeeded => _activeStyle != null && _activeStyle != _style;

  AppStyleInfo get styleInfo =>
      appStyles.firstWhere((x) => x.id == style, orElse: () => appStyles.first);

  /// Выбрать стиль; вместе с ним ставятся его цвет и фон (сразу),
  /// а раскладка — после перезапуска.
  void applyStyle(String id) {
    final info = appStyles.firstWhere((x) => x.id == id, orElse: () => appStyles.first);
    _style = info.id;
    _accent = info.accent;
    _backgroundId = info.background;
    _save();
  }

  /// Первый выбор стиля (до главного экрана) — действует сразу.
  void applyStyleNow(String id) {
    applyStyle(id);
    _activeStyle = _style;
  }
  BackgroundPreset get background {
    if (_backgroundId == 'custom') return customBackground;
    return backgroundPresets.firstWhere((b) => b.id == _backgroundId,
        orElse: () => backgroundPresets.first);
  }

  /// Свой цвет фона: из него делаются три оттенка (фон, панели, карточки).
  Color _customBg = const Color(0xFF14121C);
  Color get customBgColor => _customBg;

  BackgroundPreset get customBackground {
    final hsl = HSLColor.fromColor(_customBg);
    Color lift(double d) =>
        hsl.withLightness((hsl.lightness + d).clamp(0.0, 1.0)).toColor();
    return BackgroundPreset('custom', 'Свой цвет', _customBg, lift(0.04), lift(0.09));
  }

  set customBgColor(Color c) {
    // Фон тёмный: светлые цвета приглушаем, чтобы читался белый текст.
    final hsl = HSLColor.fromColor(c.withAlpha(255));
    _customBg = hsl.withLightness(hsl.lightness.clamp(0.0, 0.22)).toColor();
    _backgroundId = 'custom';
    _save();
  }
  bool get youtubeLyrics => _youtubeLyrics;
  /// Обычные пользователи настроек сети не видят: YouTube включает для всех
  /// админ (общая настройка net.youtube). Пока админ её не задал — включено.
  bool get youtubeAuto {
    if (adminDevice) return _youtubeAuto;
    final g = _shared['net'];
    return g is Map && g['youtube'] is bool ? g['youtube'] as bool : true;
  }

  /// Своё значение «Брать треки с YouTube» (у админа — раздаётся всем).
  bool get ownYoutubeAuto => _youtubeAuto;

  /// Это устройство админа: ему видны настройки сети, и его выбор — для всех.
  bool _adminDevice = false;
  bool get adminDevice => _adminDevice;
  set adminDevice(bool v) {
    if (v == _adminDevice) return;
    _adminDevice = v;
    notifyListeners();
  }

  /// Виджеты на рабочем столе: цвет под обложку (иначе — как стиль приложения).
  bool get widgetCover => _widgetCover;

  /// Плейлист закончился — включать похожие треки (как в Spotify).
  bool get autoplayRecs => _autoplayRecs;

  /// Компьютер: при запуске окно не показывать, только значок в трее.
  bool get startInTray => _startInTray;
  bool get geniusLyrics => _geniusLyrics;
  bool get geniusCovers => _geniusCovers;

  /// Менять превью YouTube (16:9, часто с надписями) на обложку с Genius.
  bool get replaceYoutubeCovers => _replaceYoutubeCovers;

  static bool get supportsPhoneRotation {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    final display = WidgetsBinding.instance.platformDispatcher.implicitView?.display;
    return display != null &&
        display.size.shortestSide / display.devicePixelRatio < 600;
  }

  bool get allowPhoneRotation => _allowPhoneRotation;

  set allowPhoneRotation(bool value) {
    if (_allowPhoneRotation == value) return;
    _allowPhoneRotation = value;
    unawaited(applyPhoneOrientation());
    unawaited(_save());
  }

  Future<void> applyPhoneOrientation() async {
    if (!supportsPhoneRotation) return;
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      if (_allowPhoneRotation) ...const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ],
    ]);
  }

  /// Подкрашивать экран плеера под цвет обложки.
  bool get tintFromCover => _tintFromCover;

  /// Загружать свои файлы в облако, чтобы они были на всех устройствах.
  bool get cloudFiles => _cloudFiles;

  /// Автоматически уточнять название, исполнителя и обложку через Spotify.
  bool get spotifyCheck => _spotifyCheck;

  /// Добавленные в медиатеку треки сразу отмечаются ♥ (как в Spotify).
  bool get autoFavorite => _autoFavorite;

  /// Обход блокировок (как zapret) для трафика Hutred.
  /// По умолчанию включён, если похоже, что компьютер в России
  /// (русский язык системы и московское время).
  /// Встроенный обход блокировок больше не нужен: из России музыку достаёт
  /// сервер Hutred. Выключен у всех (настройку убрали).
  bool get dpiBypass => false;
  set dpiBypass(bool v) {
    _dpiBypass = v;
    _save();
  }

  /// Подобранный способ обхода и когда его подбирали.
  String? get dpiStrategy => _dpiStrategy;
  DateTime? get dpiTunedAt => _dpiTunedAt;
  void setDpiStrategy(String s) {
    _dpiStrategy = s;
    _dpiTunedAt = DateTime.now();
    _save();
  }

  /// Плавный переход между треками, как в Spotify.
  bool get crossfade => _crossfade;
  set crossfade(bool v) {
    _crossfade = v;
    _save();
  }

  /// Длительность перехода, мс (0,1–12 с, шаг 0,1 с).
  int get crossfadeMs => _crossfadeMs;
  set crossfadeMs(int v) {
    final ms = ((v / 100).round() * 100).clamp(100, 12000);
    if (ms == _crossfadeMs) return;
    _crossfadeMs = ms;
    _save();
  }

  /// То же в секундах (для ползунков).
  double get crossfadeSec => _crossfadeMs / 1000;

  /// «0,5 с», «1,2 с», «6 с».
  String get crossfadeLabel {
    final tenths = _crossfadeMs ~/ 100;
    final whole = tenths ~/ 10, frac = tenths % 10;
    return frac == 0 ? '$whole с' : '$whole,$frac с';
  }

  /// Эквалайзер: включён ли и усиление полос (дБ).
  bool get eqOn => _eqOn;
  List<double> get eqGains => _eqGains;
  void setEqualizer(bool on, List<double> gains) {
    _eqOn = on;
    _eqGains = List.of(gains);
    _saveSoon();
  }

  /// Обход в режиме «только безопасный DNS» (без разрезания соединения).
  bool get dnsOnly => _dnsOnly;
  set dnsOnly(bool v) {
    _dnsOnly = v;
    _save();
  }

  /// Пользователь выбрал «без аккаунта» на приветственном экране.
  bool get guest => _guest;
  set guest(bool v) {
    _guest = v;
    _save();
  }

  /// Только что зарегистрировался — сначала предложить выбрать тему.
  bool get pickTheme => _pickTheme;
  set pickTheme(bool v) {
    _pickTheme = v;
    _save();
  }

  /// Только что зарегистрировался — спросить любимых исполнителей.
  bool get pickArtists => _pickArtists;
  set pickArtists(bool v) {
    _pickArtists = v;
    _save();
  }

  /// Пауза и продолжение плавно, без резкого обрыва звука.
  bool get fadePause => _fadePause;
  set fadePause(bool v) {
    _fadePause = v;
    _save();
  }

  bool get gameMode => _gameMode;
  set gameMode(bool v) {
    if (_gameMode == v) return;
    _gameMode = v;
    _save();
  }

  /// Крестик прячет окно в трей, музыка продолжает играть.
  bool get closeToTray => _closeToTray;
  set closeToTray(bool v) {
    _closeToTray = v;
    _save();
  }

  /// Обновляться автоматически (на Windows — тихо ставить новую версию).
  bool get autoUpdate => _autoUpdate;
  set autoUpdate(bool v) {
    _autoUpdate = v;
    _save();
  }

  /// Статус «Слушает Hutred» в Discord.
  bool get discordPresence => _discordPresence;
  set discordPresence(bool v) {
    _discordPresence = v;
    _save();
  }

  /// Application ID приложения в Discord Developer Portal
  /// (свой или тот, что админ раздал всем).
  String get discordAppId =>
      _discordAppId.isNotEmpty ? _discordAppId : _sharedStr('discord', 'appId');
  String get ownDiscordAppId => _discordAppId;
  set discordAppId(String v) {
    _discordAppId = v.trim();
    _save();
  }
  set autoFavorite(bool v) {
    _autoFavorite = v;
    _save();
  }
  set spotifyCheck(bool v) {
    _spotifyCheck = v;
    _save();
  }
  set cloudFiles(bool v) {
    _cloudFiles = v;
    _save();
  }

  /// Браузер, где выполнен вход в YouTube: firefox, chrome, edge или ''.
  String get youtubeCookiesBrowser => _youtubeCookiesBrowser;

  set youtubeCookiesBrowser(String v) {
    _youtubeCookiesBrowser = v;
    _save();
  }

  /// Свой фон вкладки «Волна» (путь к картинке или GIF), null — без фона.
  String? get waveBackground =>
      (_waveBackground != null && File(_waveBackground!).existsSync())
          ? _waveBackground
          : null;

  /// Копирует выбранную картинку к себе (оригинал можно удалить).
  Future<void> setWaveBackground(String? sourcePath) async {
    final old = _waveBackground;
    if (sourcePath == null) {
      _waveBackground = null;
    } else {
      final dir = await getApplicationSupportDirectory();
      final dot = sourcePath.lastIndexOf('.');
      final ext = dot < 0 ? 'png' : sourcePath.substring(dot + 1).toLowerCase();
      // Новое имя каждый раз, чтобы картинка не бралась из старого кэша.
      final target =
          '${dir.path}${Platform.pathSeparator}wave_bg_${DateTime.now().millisecondsSinceEpoch}.$ext';
      await File(sourcePath).copy(target);
      _waveBackground = target;
    }
    await _save();
    if (old != null && old != _waveBackground) {
      try {
        await File(old).delete();
      } catch (_) {}
    }
  }

  /// Порядок вкладок в боковой/нижней панели.
  List<String> get navOrder => List.unmodifiable(_navOrder);

  Set<String> get hiddenTabs =>
      _hiddenTabs ?? (_phone ? _phoneHidden : const {'playlists'});

  /// Вкладки, которые видны на панели (Настройки скрыть нельзя).
  /// Только сами вкладки, без закреплённых плейлистов.
  List<String> get visibleNav => _navOrder
      .where((t) => !t.startsWith('pl:') && (t == 'settings' || !hiddenTabs.contains(t)))
      .toList();

  /// Что показывать в меню по порядку: вкладки и закреплённые плейлисты.
  List<String> get navLayout => _navOrder
      .where((t) => t.startsWith('pl:') || t == 'settings' || !hiddenTabs.contains(t))
      .toList();

  bool isTabHidden(String id) => id != 'settings' && hiddenTabs.contains(id);

  void setTabHidden(String id, bool hidden) {
    if (id == 'settings') return;
    // Закреплённый плейлист «выключить» — значит открепить.
    if (id.startsWith('pl:')) {
      if (hidden) setPlaylistPinned(id.substring(3), false);
      return;
    }
    final h = Set.of(hiddenTabs);
    hidden ? h.add(id) : h.remove(id);
    _hiddenTabs = h;
    _save();
  }

  void reorderNav(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex--;
    final id = _navOrder.removeAt(oldIndex);
    _navOrder.insert(newIndex, id);
    _save();
  }

  void resetNavOrder() {
    final pinned = pinnedPlaylists;
    _navOrder = List.of(defaultNavOrder);
    for (final id in pinned) {
      _insertBeforeSettings('pl:$id');
    }
    _hiddenTabs = null;
    _save();
  }

  String? headerBg(String? playlistId) => _headerBg[playlistId ?? 'fav'];

  void setHeaderBg(String? playlistId, String? value) {
    final k = playlistId ?? 'fav';
    if (value == null) {
      _headerBg.remove(k);
    } else {
      _headerBg[k] = value;
    }
    _save();
  }

  /// Панель очереди справа в полноэкранном плеере (на компьютере).
  bool get queuePanel => _queuePanel;

  set queuePanel(bool v) {
    _queuePanel = v;
    _save();
  }

  /// Показывать обложку слева в полноэкранном плеере (на компьютере).
  bool get fullscreenCover => _fullscreenCover;

  /// Показывать текст в полноэкранном плеере (кнопка «Текст» прячет только его).
  bool get fullscreenLyrics => _fullscreenLyrics;
  set fullscreenLyrics(bool v) {
    _fullscreenLyrics = v;
    _save();
  }

  set fullscreenCover(bool v) {
    _fullscreenCover = v;
    _save();
  }

  /// Громкость плеера 0..1 — запоминается между запусками.
  double get volume => _volume;

  set volume(double v) {
    _volume = v.clamp(0.0, 1.0);
    _saveSoon();
  }

  Timer? _volumeTimer;

  // Ползунок двигается часто — пишем на диск не чаще раза в полсекунды.
  void _saveSoon() {
    _volumeTimer?.cancel();
    _volumeTimer = Timer(const Duration(milliseconds: 500), _save);
  }

  /// Открыть историю поиска аккаунта.
  Future<void> switchUser(String? userId) async {
    final tag = LocalProfile.tag(userId);
    if (_legacyHistory.isNotEmpty &&
        (_histories[tag]?.isEmpty ?? true) &&
        await LocalProfile.ownsLegacy(userId)) {
      _histories[tag] = _legacyHistory;
      _legacyHistory = [];
      _historyOf = tag;
      _save();
      notifyListeners();
      return;
    }
    if (_historyOf == tag) return;
    _historyOf = tag;
    notifyListeners();
  }

  List<String> get searchHistory => List.unmodifiable(_searchHistory);
  void rememberQuery(String q) {
    q = q.trim();
    if (q.length < 2) return;
    _searchHistory.removeWhere((e) => e.toLowerCase() == q.toLowerCase());
    _searchHistory.insert(0, q);
    if (_searchHistory.length > 15) _searchHistory.removeLast();
    _save();
  }

  void forgetQuery(String q) {
    _searchHistory.remove(q);
    _save();
  }

  void clearHistory() {
    _searchHistory.clear();
    _save();
  }

  /// Общие настройки, которые админ применил для всех (из облака).
  /// Свои значения важнее: общие используются, только если своих нет.
  Map<String, dynamic> _shared = const {};

  void applyShared(Map<String, dynamic> config) {
    _shared = config;
    notifyListeners();
  }

  String _sharedStr(String group, String key) {
    final g = _shared[group];
    return g is Map ? '${g[key] ?? ''}'.trim() : '';
  }

  bool _sharedBool(String group, String key) {
    final g = _shared[group];
    return g is Map && g[key] == true;
  }

  bool get _ownAi => _aiKey.isNotEmpty && _aiBaseUrl.isNotEmpty;

  /// ИИ-распознавание речи (OpenAI-совместимый Whisper API).
  String get aiBaseUrl => _ownAi ? _aiBaseUrl : _sharedStr('ai', 'baseUrl');
  String get aiKey => _ownAi ? _aiKey : _sharedStr('ai', 'key');
  String get aiModel {
    final m = _ownAi ? _aiModel : _sharedStr('ai', 'model');
    return m.isEmpty ? 'whisper-large-v3' : m;
  }
  /// ИИ админа: ключ хранится на сервере, приложение ходит через функцию.
  bool get cloudAi => _sharedBool('ai', 'enabled');
  bool get hasAi => (aiKey.isNotEmpty && aiBaseUrl.isNotEmpty) || cloudAi;

  /// Свои значения (для админа — их он отправляет всем).
  String get ownAiBaseUrl => _aiBaseUrl;
  String get ownAiKey => _aiKey;
  String get ownAiModel => _aiModel;
  String get ownSpotifyId => _spotifyId;
  String get ownSpotifySecret => _spotifySecret;

  void setAi({required String baseUrl, required String key, required String model}) {
    _aiBaseUrl = baseUrl.trim();
    _aiKey = key.trim();
    _aiModel = model.trim().isEmpty ? 'whisper-large-v3' : model.trim();
    _save();
  }

  /// Ключи своего приложения Spotify (для поиска обложек).
  bool get _ownSpotify => _spotifyId.isNotEmpty && _spotifySecret.isNotEmpty;
  String get spotifyId => _ownSpotify ? _spotifyId : _sharedStr('spotify', 'id');
  String get spotifySecret =>
      _ownSpotify ? _spotifySecret : _sharedStr('spotify', 'secret');
  /// Spotify админа: секрет на сервере, токен выдаёт функция.
  bool get cloudSpotify => _sharedBool('spotify', 'enabled');
  bool get hasSpotifyKeys =>
      (spotifyId.isNotEmpty && spotifySecret.isNotEmpty) || cloudSpotify;

  Future<void> load() async {
    try {
      final dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      _file = File('${dir.path}${Platform.pathSeparator}settings.json');
      _activeStyle = _style;
      if (!await _file!.exists()) return;
      final j = jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
      _accent = Color((j['accent'] as num?)?.toInt() ?? _accent.toARGB32());
      _backgroundId = j['background'] as String? ?? _backgroundId;
      _style = j['style'] as String? ?? 'mono';
      _activeStyle = _style;
      final cb = (j['customBg'] as num?)?.toInt();
      if (cb != null) _customBg = Color(cb);
      _youtubeLyrics = j['youtubeLyrics'] as bool? ?? true;
      _youtubeAuto = j['youtubeAuto'] as bool? ?? false;
      final saved = (j['sourceOrder'] as List? ?? const []).whereType<String>();
      _sourceOrder = {
        ...saved.where(sourceNames.containsKey),
        ...sourceNames.keys,
      }.toList();
      _sourcesOff
        ..clear()
        ..addAll((j['sourcesOff'] as List? ?? const [])
            .whereType<String>()
            .where(sourceNames.containsKey));
      _noticeSeen = (j['noticeSeen'] as num?)?.toInt() ?? 0;
      _monoLive = j['monoLive'] as bool? ?? true;
      _widgetCover = j['widgetCover'] as bool? ?? true;
      _autoplayRecs = j['autoplayRecs'] as bool? ?? true;
      _startInTray = j['startInTray'] as bool? ?? false;
      _geniusLyrics = j['geniusLyrics'] as bool? ?? true;
      _geniusCovers = j['geniusCovers'] as bool? ?? true;
      _replaceYoutubeCovers = j['replaceYoutubeCovers'] as bool? ?? true;
      _youtubeCookiesBrowser = j['youtubeCookiesBrowser'] as String? ?? '';
      _volume = ((j['volume'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0);
      _waveBackground = j['waveBackground'] as String?;
      _fullscreenCover = j['fullscreenCover'] as bool? ?? true;
      _fullscreenLyrics = j['fullscreenLyrics'] as bool? ?? true;
      _queuePanel = j['queuePanel'] as bool? ?? false;
      _headerBg = {
        for (final e in ((j['headerBg'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}',
      };
      final hidden = j['hiddenTabs'] as List?;
      if (hidden != null) _hiddenTabs = hidden.map((e) => '$e').toSet();
      final nav = (j['navOrder'] as List?)?.map((e) => '$e').toList();
      // Сохранённый порядок; новые вкладки встают перед «Настройками».
      if (nav != null) {
        final kept = nav
            .where((id) => defaultNavOrder.contains(id) || id.startsWith('pl:'))
            .toSet()
            .toList();
        for (final id in defaultNavOrder) {
          if (kept.contains(id)) continue;
          // Джем встаёт сразу после «Плейлистов», остальное новое — перед «Настройками».
          final after = id == 'jam' ? kept.indexOf('playlists') : -1;
          if (after >= 0) {
            kept.insert(after + 1, id);
            continue;
          }
          final at = kept.indexOf('settings');
          kept.insert(at < 0 ? kept.length : at, id);
        }
        _navOrder = kept;
      }
      _histories
        ..clear()
        ..addAll({
          for (final e in ((j['searchHistories'] as Map?) ?? const {}).entries)
            '${e.key}': [for (final q in (e.value as List? ?? const [])) '$q'],
        });
      _legacyHistory = [for (final q in (j['searchHistory'] as List? ?? const [])) '$q'];
      _aiBaseUrl = j['aiBaseUrl'] as String? ?? _aiBaseUrl;
      _aiKey = j['aiKey'] as String? ?? '';
      _aiModel = j['aiModel'] as String? ?? _aiModel;
      _spotifyId = j['spotifyId'] as String? ?? '';
      _spotifySecret = j['spotifySecret'] as String? ?? '';
      _tintFromCover = j['tintFromCover'] as bool? ?? false;
      _allowPhoneRotation = j['allowPhoneRotation'] as bool? ?? false;
      _cloudFiles = j['cloudFiles'] as bool? ?? true;
      _spotifyCheck = j['spotifyCheck'] as bool? ?? true;
      _autoFavorite = j['autoFavorite'] as bool? ?? true;
      _discordPresence = j['discordPresence'] as bool? ?? true;
      _dpiBypass = j['dpiBypass'] as bool?;
      _dpiStrategy = j['dpiStrategy'] as String?;
      _dpiTunedAt = DateTime.tryParse(j['dpiTunedAt'] as String? ?? '');
      _autoUpdate = j['autoUpdate'] as bool? ?? true;
      _closeToTray = j['closeToTray'] as bool? ?? true;
      _crossfade = j['crossfade'] as bool? ?? false;
      _crossfadeMs = ((j['crossfadeMs'] as num?)?.toInt() ??
              (((j['crossfadeSec'] as num?)?.toDouble() ?? 6) * 1000).round())
          .clamp(100, 12000);
      _fadePause = j['fadePause'] as bool? ?? true;
      _gameMode = j['gameMode'] as bool? ?? false;
      _guest = j['guest'] as bool? ?? false;
      _dnsOnly = j['dnsOnly'] as bool? ?? false;
      _shareOnline = j['shareOnline'] as bool? ?? true;
      _relayMode = j['relayMode'] as String? ?? 'auto';
      _vpnLink = j['vpnLink'] as String? ?? '';
      _vpnServers = [for (final v in (j['vpnServers'] as List? ?? const [])) '$v'];
      _vpnIndex = (j['vpnIndex'] as num?)?.toInt() ?? 0;
      _vpnOn = j['vpnOn'] as bool? ?? false;
      _likesMigrated = j['likesMigrated'] as bool? ?? false;
      _audioQuality = j['audioQuality'] as String? ?? 'best';
      _wifiOnly = j['wifiOnly'] as bool? ?? false;
      _cacheLimitMb = (j['cacheLimitMb'] as num?)?.toInt() ?? _defaultCacheLimitMb;
      _discordTime = j['discordTime'] as bool? ?? true;
      _discordButton = j['discordButton'] as bool? ?? true;
      _discordHideOnPause = j['discordHideOnPause'] as bool? ?? false;
      final lo = [for (final v in (j['lyricsOrder'] as List? ?? const [])) '$v'];
      if (lo.length == 3 && lo.toSet().containsAll(const ['lrclib', 'youtube', 'genius'])) {
        _lyricsOrder = lo;
      }
      _lyricsOnCover = j['lyricsOnCover'] as bool? ?? true;
      // Закреплённые раньше (до общего порядка) — встают перед «Настройками».
      for (final v in (j['pinnedPlaylists'] as List? ?? const [])) {
        if (!_navOrder.contains('pl:$v')) _insertBeforeSettings('pl:$v');
      }
      // Вкладка «Плейлисты» теперь скрыта по умолчанию: плейлисты — в Медиатеке,
      // нужные можно закрепить в меню. Один раз прячем её и у старых настроек.
      if (j['playlistsTabHidden'] != true && _hiddenTabs != null) {
        _hiddenTabs = {..._hiddenTabs!, 'playlists'};
      }
      _vpnHwid = j['vpnHwid'] as String? ?? '';
      _uiScale = (j['uiScale'] as num?)?.toDouble() ?? 0;
      _eqOn = j['eqOn'] as bool? ?? false;
      _eqGains = [for (final g in (j['eqGains'] as List? ?? const [])) (g as num).toDouble()];
      _pickArtists = j['pickArtists'] as bool? ?? false;
      _pickTheme = j['pickTheme'] as bool? ?? false;
      _discordAppId = j['discordAppId'] as String? ?? '';
    } catch (e) {
      debugPrint('Не удалось прочитать настройки: $e');
    }
  }

  Future<void> _save() async {
    notifyListeners();
    try {
      await _file?.writeAsString(jsonEncode({
        'accent': _accent.toARGB32(),
        'background': _backgroundId,
        'style': _style,
        'customBg': _customBg.toARGB32(),
        'youtubeLyrics': _youtubeLyrics,
        'youtubeAuto': _youtubeAuto,
        'sourceOrder': _sourceOrder,
        'sourcesOff': _sourcesOff.toList(),
        'noticeSeen': _noticeSeen,
        'monoLive': _monoLive,
        'widgetCover': _widgetCover,
        'autoplayRecs': _autoplayRecs,
        'startInTray': _startInTray,
        'geniusLyrics': _geniusLyrics,
        'geniusCovers': _geniusCovers,
        'replaceYoutubeCovers': _replaceYoutubeCovers,
        'tintFromCover': _tintFromCover,
        'allowPhoneRotation': _allowPhoneRotation,
        'cloudFiles': _cloudFiles,
        'spotifyCheck': _spotifyCheck,
        'autoFavorite': _autoFavorite,
        'discordPresence': _discordPresence,
        if (_dpiBypass != null) 'dpiBypass': _dpiBypass,
        if (_dpiStrategy != null) 'dpiStrategy': _dpiStrategy,
        if (_dpiTunedAt != null) 'dpiTunedAt': _dpiTunedAt!.toIso8601String(),
        'autoUpdate': _autoUpdate,
        'closeToTray': _closeToTray,
        'crossfade': _crossfade,
        'crossfadeMs': _crossfadeMs,
        // Для старых версий Hutred (целые секунды).
        'crossfadeSec': (_crossfadeMs / 1000).round().clamp(1, 12),
        'fadePause': _fadePause,
        'gameMode': _gameMode,
        'guest': _guest,
        'dnsOnly': _dnsOnly,
        'shareOnline': _shareOnline,
        'relayMode': _relayMode,
        'vpnLink': _vpnLink,
        'vpnServers': _vpnServers,
        'vpnIndex': _vpnIndex,
        'vpnOn': _vpnOn,
        'likesMigrated': _likesMigrated,
        'audioQuality': _audioQuality,
        'wifiOnly': _wifiOnly,
        'cacheLimitMb': _cacheLimitMb,
        'discordTime': _discordTime,
        'discordButton': _discordButton,
        'discordHideOnPause': _discordHideOnPause,
        'lyricsOrder': _lyricsOrder,
        'lyricsOnCover': _lyricsOnCover,
        // Для старых версий Hutred.
        'pinnedPlaylists': pinnedPlaylists,
        'playlistsTabHidden': true,
        'vpnHwid': _vpnHwid,
        'uiScale': _uiScale,
        'eqOn': _eqOn,
        'eqGains': _eqGains,
        'pickArtists': _pickArtists,
        'pickTheme': _pickTheme,
        'discordAppId': _discordAppId,
        'youtubeCookiesBrowser': _youtubeCookiesBrowser,
        'volume': _volume,
        'waveBackground': _waveBackground,
        'fullscreenCover': _fullscreenCover,
        'fullscreenLyrics': _fullscreenLyrics,
        'queuePanel': _queuePanel,
        'headerBg': _headerBg,
        'navOrder': _navOrder,
        if (_hiddenTabs != null) 'hiddenTabs': _hiddenTabs!.toList(),
        'searchHistory': _legacyHistory,
        'searchHistories': _histories,
        'aiBaseUrl': _aiBaseUrl,
        'aiKey': _aiKey,
        'aiModel': _aiModel,
        'spotifyId': _spotifyId,
        'spotifySecret': _spotifySecret,
      }));
    } catch (e) {
      debugPrint('Не удалось сохранить настройки: $e');
    }
  }

  set accent(Color c) {
    _accent = c.withAlpha(255);
    _save();
  }

  set backgroundId(String id) {
    _backgroundId = id;
    _save();
  }

  set youtubeAuto(bool v) {
    _youtubeAuto = v;
    _save();
  }

  // ---------- Где искать музыку ----------

  /// Источники и их порядок по умолчанию.
  static const sourceNames = {
    'spotify': 'Spotify',
    'soundcloud': 'SoundCloud',
    'youtube': 'YouTube',
    'mp3party': 'mp3party',
    'audius': 'Audius',
  };

  /// Порядок, который выбрал пользователь (вместе с выключенными).
  /// Spotify без ключей не работает — его не показываем.
  List<String> get sourceOrder => [
        for (final id in _sourceOrder)
          if (id != 'spotify' || hasSpotifyKeys) id,
      ];

  /// Источник включён? YouTube — та же настройка, что и раньше (youtubeAuto).
  bool sourceOn(String id) => switch (id) {
        'youtube' => youtubeAuto,
        'spotify' => hasSpotifyKeys && !_sourcesOff.contains(id),
        _ => !_sourcesOff.contains(id),
      };

  /// Включённые источники по порядку.
  List<String> get activeSources => sourceOrder.where(sourceOn).toList();

  void setSourceOn(String id, bool on) {
    if (id == 'youtube') {
      youtubeAuto = on;
      return;
    }
    on ? _sourcesOff.remove(id) : _sourcesOff.add(id);
    _save();
  }

  /// Подвинуть источник на строку выше (-1) или ниже (1).
  void moveSource(String id, int by) {
    final shown = sourceOrder;
    final to = shown.indexOf(id) + by;
    if (!shown.contains(id) || to < 0 || to >= shown.length) return;
    final a = _sourceOrder.indexOf(id), b = _sourceOrder.indexOf(shown[to]);
    _sourceOrder[a] = shown[to];
    _sourceOrder[b] = id;
    _save();
  }

  void putSourceFirst(String id) {
    if (!_sourceOrder.remove(id)) return;
    _sourceOrder.insert(0, id);
    _save();
  }

  /// Живой фон стиля «Моно» (пятна света и эквалайзер, как на сайте).
  bool get monoLive => _monoLive;
  set monoLive(bool v) {
    _monoLive = v;
    _save();
  }

  /// Какое разовое сообщение «что изменилось» уже показано (номер).
  int get noticeSeen => _noticeSeen;
  set noticeSeen(int v) {
    _noticeSeen = v;
    _save();
  }

  set widgetCover(bool v) {
    _widgetCover = v;
    _save();
  }

  set autoplayRecs(bool v) {
    _autoplayRecs = v;
    _save();
  }

  set startInTray(bool v) {
    _startInTray = v;
    _save();
  }

  set youtubeLyrics(bool v) {
    _youtubeLyrics = v;
    _save();
  }

  set geniusLyrics(bool v) {
    _geniusLyrics = v;
    _save();
  }

  set geniusCovers(bool v) {
    _geniusCovers = v;
    _save();
  }

  set replaceYoutubeCovers(bool v) {
    _replaceYoutubeCovers = v;
    _save();
  }

  set tintFromCover(bool v) {
    _tintFromCover = v;
    _save();
  }

  void setSpotifyKeys(String id, String secret) {
    _spotifyId = id.trim();
    _spotifySecret = secret.trim();
    _save();
  }

  void reset() {
    _accent = styleInfo.accent;
    _backgroundId = styleInfo.background;
    _save();
  }
}
