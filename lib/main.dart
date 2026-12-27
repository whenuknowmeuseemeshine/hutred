import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'services/deezer_catalog.dart';
import 'services/widget_sync.dart';
import 'services/xray_vpn.dart';
import 'ui/screens/account_screen.dart';
import 'services/deep_links.dart';
import 'services/device_sync.dart';
import 'services/releases_service.dart';
import 'services/jam_service.dart';
import 'services/relay.dart';
import 'services/account_service.dart';
import 'services/ai_sync_service.dart';
import 'services/cover_service.dart';
import 'services/desktop_tray.dart';
import 'services/dpi_bypass.dart';
import 'services/discord_presence.dart';
import 'services/friends_service.dart';
import 'services/genius_service.dart';
import 'services/duration_probe.dart';
import 'services/library_store.dart';
import 'services/listening_stats.dart';
import 'services/local_profile.dart';
import 'services/media_session.dart';
import 'services/offline_service.dart';
import 'services/lyrics_service.dart';
import 'services/player_service.dart';
import 'services/playlist_sync.dart';
import 'services/playback_sources.dart';
import 'services/settings_store.dart';
import 'services/soundcloud_source.dart';
import 'services/substitutes.dart';
import 'services/spotify_service.dart';
import 'services/spotify_auth.dart';
import 'services/track_fixes.dart';
import 'services/genre_service.dart';
import 'services/update_service.dart';
import 'services/transfer_service.dart';
import 'services/wave_service.dart';
import 'services/youtube_source.dart';
import 'services/yt_dlp.dart';
import 'ui/widgets/glass_backdrop.dart';
import 'ui/widgets/mono_live_backdrop.dart';
import 'services/audio_levels.dart';
import 'ui/home_shell.dart';
import 'ui/substitute_prompt.dart';
import 'ui/icons.dart';
import 'ui/missing_file.dart';
import 'ui/spotify_check.dart';
import 'ui/theme.dart';
import 'ui/welcome.dart';
import 'ui/widgets/title_bar.dart';

/// Навигатор приложения — чтобы показывать диалоги из сервисов.
final hutredNavigatorKey = GlobalKey<NavigatorState>();

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // На Windows и Linux звук идёт через media_kit (libmpv);
  // на Android, iOS и macOS just_audio использует системный плеер.
  JustAudioMediaKit.ensureInitialized(linux: true, windows: true);

  // Обход блокировок: ставится до создания любых сетевых клиентов.
  await DpiBypass.install();
  final settings = SettingsStore();
  final store = LibraryStore();
  final account = AccountService(store: store, settings: settings);
  // Аккаунт решает, чью медиатеку открыть (без входа — локальную).
  await settings.load();
  await settings.applyPhoneOrientation();
  // Набор значков — по стилю, выбранному при запуске.
  Ic.style = settings.style;
  DpiBypass.splitHello = !settings.dnsOnly;
  DpiBypass.strategy = settings.dpiStrategy ?? 'split';
  if (settings.dpiStrategy != null) {
    DpiBypass.status.value = 'Способ: ${DpiBypass.strategyLabel(settings.dpiStrategy!)}';
  }
  DpiBypass.watchZapret(() => settings.dpiBypass);
  // Способ обхода подбирается сам: при первом включении и раз в неделю
  // (провайдеры меняют настройки блокировок).
  final tuned = settings.dpiTunedAt;
  // Свой VPN-ключ: поднимаем ядро Xray в фоне, музыка пока идёт напрямую.
  XrayVpn.hwid = settings.vpnHwid;
  if (settings.vpnOn && settings.vpnServers.isNotEmpty && XrayVpn.supported) {
    final i = settings.vpnIndex.clamp(0, settings.vpnServers.length - 1);
    final s = XrayVpn.parse(settings.vpnServers[i]);
    if (s != null) unawaited(XrayVpn.start(s));
  }
  if (settings.dpiBypass &&
      !settings.vpnOn &&
      !settings.dnsOnly &&
      (tuned == null || DateTime.now().difference(tuned) > const Duration(days: 7))) {
    unawaited(Future<void>.delayed(const Duration(seconds: 8), () async {
      if (!DpiBypass.enabled) return;
      settings.setDpiStrategy(await DpiBypass.autotune());
    }));
  }
  settings.addListener(() {
    DpiBypass.splitHello = !settings.dnsOnly;
    DpiBypass.refresh(settings.dpiBypass);
  });
  await account.init();
  // Админ поменял ключи Spotify/ИИ/Discord — они сразу уходят всем.
  Timer? keysDebounce;
  settings.addListener(() {
    keysDebounce?.cancel();
    keysDebounce = Timer(const Duration(seconds: 2), account.shareAdminKeys);
  });
  // Добавленные треки сразу в любимые (можно выключить в настройках).
  store.autoFavorite = settings.autoFavorite;
  settings.addListener(() => store.autoFavorite = settings.autoFavorite);
  // Исправления треков от админа (текст, тайминги, сведения).
  final fixes = TrackFixes(account: account, store: store);
  await fixes.load();
  final friends = FriendsService(account: account);
  if (account.signedIn) friends.refresh();

  final youtube =
      YoutubeSource(cookiesBrowser: () => settings.youtubeCookiesBrowser);
  final genius = GeniusService();
  final spotify = SpotifyService();
  final soundcloud = SoundcloudSource();
  // late: колбэки ниже ссылаются на сам плеер.
  late final PlayerService player;
  player = PlayerService(
    youtube: youtube,
    soundcloud: soundcloud,
    onVolumeChanged: (v) => settings.volume = v,
    // Счётчик прослушиваний — по нему подстраивается «Моя волна».
    onStarted: (track) {
      final stored = store.byId(track.id);
      if (stored != null) store.updateTrack(stored.copyWith(plays: stored.plays + 1));
      // Если админ исправил этот трек — подтягиваем правку.
      fixes.check(track).then((fixed) {
        if (fixed != null) player.refreshTrack(fixed);
      });
    },
    // Длительность локальных файлов узнаём при первом проигрывании.
    onDurationKnown: (track, d) {
      final stored = store.byId(track.id);
      if (stored != null && stored.durationMs == null) {
        store.updateTrack(stored.copyWith(durationMs: d.inMilliseconds));
      }
    },
  );
  player.playbackSources = await PlaybackSources.load();
  // Громкость с прошлого запуска.
  await player.setVolume(settings.volume, remember: false);
  player.crossfadeMs = () => settings.crossfade ? settings.crossfadeMs : 0;
  player.fadeOnPause = () => settings.fadePause;
  // Эквалайзер (Android).
  unawaited(player.setEqualizer(settings.eqOn, settings.eqGains));
  // Трек в шторке Android и в «Исполняется» на iPhone.
  await MediaSession.init(player);
  // Последний трек и место в нём — с прошлого запуска (на паузе).
  // Личные данные — того, кто вошёл: у каждого аккаунта на устройстве свои.
  final localUser = await account.localUserId();
  await settings.switchUser(localUser);
  unawaited(LocalProfile.file('player_state', localUser).then(player.restoreState));

  final covers = CoverService(
    genius: genius,
    spotify: spotify,
    itunes: ItunesService(),
    soundcloud: soundcloud,
    store: store,
    settings: settings,
    player: player,
  );

  final wave = WaveService(store: store, player: player, soundcloud: soundcloud);
  await wave.load(userId: localUser);
  // Скрытые треки и чёрный список — через облако на все устройства.
  account.wave = wave;
  // Ссылка «сбросить пароль» из письма — сразу просим новый пароль.
  account.onPasswordRecovery = () {
    Future<void> show([int tries = 0]) async {
      final ctx = hutredNavigatorKey.currentContext;
      if (ctx == null) {
        if (tries < 20) Future.delayed(const Duration(milliseconds: 300), () => show(tries + 1));
        return;
      }
      await showNewPasswordDialog(ctx, recovery: true);
    }

    unawaited(show());
  };
  // Умное перемешивание берёт похожие треки из «Моей волны».
  player.recommend = (seeds, count) => wave.recommendFrom(seeds, size: count);
  // Скрытые треки и исполнители из чёрного списка не играют.
  player.isBlocked = (track) => wave.isBlocked(track) ||
      ((player.isRecommended(track) || wave.isWaveTrack(track)) && wave.wasSkipped(track));
  player.blockedArtist = wave.blockedArtistOf;
  // Сервер-посредник: для тех, у кого музыкальные сервисы заблокированы.
  HutredRelay.mode = () => settings.relayMode;
  HutredRelay.token = () {
    try {
      return account.user == null
          ? null
          : Supabase.instance.client.auth.currentSession?.accessToken;
    } catch (_) {
      return null;
    }
  };
  // Джем: слушать вместе с друзьями.
  final jam = JamService(account: account, player: player, store: store, wave: wave)
    ..shareOnline = (() => settings.shareOnline);
  // Заявка в друзья: друг узнаёт сразу, а не через минуту.
  friends.onRequestSent = jam.pingFriendRequest;
  jam.friendRequests.listen((_) => friends.refresh(quiet: true));
  // Длительность своих файлов, у которых её нет.
  DurationProbe(store);
  // Любимые = вся медиатека (как в Spotify): один раз ставим ♥ всем трекам.
  if (!settings.likesMigrated) {
    store.likeEverything();
    settings.likesMigrated = true;
  }
  // Сняли ♥ — трек уходит из медиатеки, но его можно вернуть.
  store.onUnliked = (t, undo) {
    hutredMessengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('«${t.title}» убран из медиатеки'),
        duration: hutredToastDuration,
        persist: false,
        action: SnackBarAction(label: 'Вернуть', onPressed: undo),
      ));
  };
  // Ошибки плеера (не играет трек, исполнитель в чёрном списке) — внизу экрана.
  String? lastPlayerError;
  player.addListener(() {
    final e = player.error;
    if (player.loading) {
      lastPlayerError = null;
      return;
    }
    if (e != null && e != lastPlayerError) {
      final trackId = player.current?.id;
      hutredMessengerKey.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(e),
          duration: hutredToastDuration,
          persist: false,
          action: player.canRetry ? SnackBarAction(
            label: 'Повторить',
            onPressed: () {
              if (player.current?.id == trackId && player.error == e) player.retry();
            },
          ) : null,
        ));
    }
    lastPlayerError = e;
  });
  // Не советовать то, что уже есть в медиатеке (в том числе с другой площадки).
  player.isDuplicate = wave.isOwnedLike;
  // «Войти через Spotify» — свои плейлисты читаются целиком.
  final spotifyAuth = SpotifyAuth();
  await spotifyAuth.load(userId: localUser);
  final transfer = TransferService(
    store: store,
    settings: settings,
    youtube: youtube,
    soundcloud: soundcloud,
    spotify: spotify,
  )..spotifyAuth = spotifyAuth;
  // Треки из Spotify играют с SoundCloud/YouTube.
  player.resolveSpotify = transfer.resolveSpotify;
  player.searchUnreachable = () => transfer.lastSearchUnreachable;
  // Плейлисты, привязанные к оригиналу (Spotify и др.), обновляются сами.
  final playlistSync = PlaylistSync(store: store, transfer: transfer)..start();
  // В джеме трек из файла хозяина гости слушают онлайн-копию.
  jam.findOnline = transfer.findPlayable;
  // Загрузки: скачанное играет без интернета.
  final offline = OfflineService(store: store, youtube: youtube, soundcloud: soundcloud)
    ..resolveSpotify = transfer.resolveSpotify
    ..cloudFile = account.cloudFileFor;
  offline.preferred = (t) => player.playbackSources?.pinnedFor(t) ?? t;
  offline.wifiOnly = () => settings.wifiOnly;
  await offline.load();
  // Качество звука и лимит кэша — из настроек, меняются на лету.
  void applyAudioPrefs() {
    LyricsService.order = settings.lyricsOrder;
    YoutubeSource.quality = settings.audioQuality;
    YoutubeSource.cacheLimitBytes = settings.cacheLimitMb * 1024 * 1024;
  }
  applyAudioPrefs();
  settings.addListener(applyAudioPrefs);
  // После каждого нового трека подрезаем кэш до лимита.
  String? lastTrimmed;
  player.addListener(() {
    final id = player.current?.id;
    if (id == null || id == lastTrimmed || YoutubeSource.cacheLimitBytes <= 0) return;
    lastTrimmed = id;
    unawaited(() async {
      await YoutubeSource.trimCaches(
          [await YoutubeSource.cacheDir(), await SoundcloudSource.cacheDir()]);
    }());
  });
  player.offlineAudio = offline.audioFor;
  // Свой файл не заиграл — убираем копии и пробуем снова (или онлайн).
  player.forgetFile = (t) async {
    if (offline.audioFor(t) != null) await offline.remove(t);
    await account.forgetCloudFile(t);
  };
  player.findOnline = transfer.findPlayable;
  store.addListener(player.refreshMarks);
  player.isSaved = (t) => store.byId(t.id) != null || store.findBySource(t.source, t.uri) != null;
  player.isOffline = () => !offline.online;
  // Интернет вернулся, а аккаунт потерялся (запуск без сети) — восстанавливаем.
  offline.addListener(() {
    if (offline.online && !account.signedIn) unawaited(account.recoverSession());
  });
  // Трей: крестик прячет окно, при автозапуске окно вообще не показываем.
  // Свой yt-dlp (Windows) раз в сутки обновляется в фоне.
  unawaited(getApplicationSupportDirectory().then(YtDlp.selfUpdate));
  await DesktopTray.init(
    player: player,
    settings: settings,
    // Только по настройке «Запускать в трее». Автозапуск с Windows сам
    // окно не показывает (--minimized) — тогда его покажем мы, если
    // настройка выключена.
    startHidden: settings.startInTray,
  );
  // Медиаклавиши Windows (Fn+F9 и т.п.) работают и при свёрнутом окне.
  if (!kIsWeb && Platform.isWindows) {
    const MethodChannel('hutred/media_keys').setMethodCallHandler((call) async {
      switch (call.method) {
        case 'playPause':
          await player.togglePlay();
        case 'next':
          await player.next();
        case 'previous':
          await player.previous();
        case 'stop':
          if (player.playing) await player.togglePlay();
      }
    });
  }
  // Автообновление (сборки из облака).
  final updates = UpdateService(settings: settings, player: player);
  final genres = GenreService(soundcloud: soundcloud)..load();
  await updates.start();
  // Файл трека переместили — спросим, где он теперь.
  MissingFiles(navigatorKey: hutredNavigatorKey, store: store, player: player);
  // Свои устройства: пульт и перенос музыки, как в Spotify.
  final devices = DeviceSync(account: account, player: player);
  // Учёт прослушиваний для «Итогов года».
  final stats = ListeningStats(player: player, account: account);
  await stats.start(userId: localUser);
  // Вошли в другой аккаунт — волна, очередь, «Недавно играли», история поиска,
  // итоги и вход в Spotify открываются его, а не прошлого пользователя.
  Future<void> openUser(String? uid) async {
    await player.switchState(await LocalProfile.file('player_state', uid));
    await wave.load(userId: uid);
    await settings.switchUser(uid);
    await stats.switchUser(uid);
    await spotifyAuth.switchUser(uid);
  }

  account.onUserChanged = openUser;
  // Пока приложение запускалось, аккаунт мог смениться.
  final userNow = await account.localUserId();
  if (userNow != localUser) await openUser(userNow);
  // «Что нового»: релизы исполнителей, на которых подписан.
  final releases = ReleasesService(wave: wave);
  player.youtubeAllowed = () => settings.youtubeAuto;
  // Трек не играет — ищем его в другом месте и спрашиваем, включить ли оттуда.
  final substitutes = Substitutes(soundcloud: soundcloud, youtube: youtube);
  final substitutePrompt = SubstitutePrompt(navigatorKey: hutredNavigatorKey, player: player);
  player.findSubstitutes =
      (t) => substitutes.find(t,
          youtubeAllowed: settings.youtubeAuto,
          soundcloudAllowed: settings.sourceOn('soundcloud'));
  player.onSubstitutesFound = (t, options) => unawaited(substitutePrompt.offer(t, options));
  player.autoplayAllowed = () => settings.autoplayRecs;
  // Новые релизы исполнителей: Deezer иногда отстаёт — добираем из Spotify.
  DeezerCatalog.extraAlbums = (artist) async {
    if (!settings.hasSpotifyKeys) return const [];
    final list = await spotify.artistAlbums(artist, id: settings.spotifyId, secret: settings.spotifySecret);
    return [
      for (final a in list)
        DzAlbum(
          id: -(a.id.hashCode.abs() + 1),
          title: a.title,
          cover: a.cover,
          released: a.released,
          type: a.type == 'single' ? (a.tracks > 1 ? 'ep' : 'single') : a.type,
          tracks: a.tracks,
          artist: artist,
          spotifyId: a.id,
        ),
    ];
  };
  DeezerCatalog.extraTracks = (a) => spotify.albumTracks(a.spotifyId!,
      id: settings.spotifyId, secret: settings.spotifySecret, cover: a.cover, album: a.title);
  player.isWaveQueue = () => wave.isWaveTrack(player.current);
  // Ссылки hutred:// с сайта открывают трек в приложении.
  // Виджеты на рабочем столе телефона.
  final widgets = WidgetSync(player: player, store: store, settings: settings, wave: wave);
  DeepLinks.onWidget = widgets.command;
  unawaited(widgets.start());
  unawaited(DeepLinks.start(store: store, player: player));
  // Статус «Слушает Hutred» в Discord (на компьютере).
  DiscordPresence(player: player, settings: settings);
  final spotifyCheck = SpotifyCheck(
    covers: covers,
    store: store,
    settings: settings,
    spotify: spotify,
    player: player,
  );
  // Свои файлы: если на устройстве нет — качаем копию из облака.
  player.cloudFile = account.cloudFileFor;

  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: store),
      ChangeNotifierProvider.value(value: account),
      ChangeNotifierProvider.value(value: friends),
      Provider.value(value: fixes),
      ChangeNotifierProvider.value(value: player),
      Provider.value(value: youtube),
      Provider.value(value: genius),
      Provider.value(value: spotify),
      Provider.value(value: soundcloud),
      ChangeNotifierProvider.value(value: wave),
      ChangeNotifierProvider.value(value: jam),
      ChangeNotifierProvider.value(value: devices),
      ChangeNotifierProvider.value(value: stats),
      ChangeNotifierProvider.value(value: releases),
      Provider.value(value: covers),
      ChangeNotifierProvider.value(value: transfer),
      ChangeNotifierProvider.value(value: playlistSync),
      ChangeNotifierProvider.value(value: spotifyAuth),
      ChangeNotifierProvider.value(value: offline),
      Provider.value(value: spotifyCheck),
      ChangeNotifierProvider.value(value: updates),
      ChangeNotifierProvider.value(value: genres),
      Provider(create: (_) => AiSyncService()),
      Provider(create: (_) => LyricsService(youtube: youtube, genius: genius)),
    ],
    child: !kIsWeb && Platform.isWindows
        ? const _WindowsVisualActivity(child: HutredApp())
        : const HutredApp(),
  ));
}

/// Окно Hutred видно, но в фокусе другая программа (игра, браузер).
/// Тогда «вечные» анимации (полоски-эквалайзер, шарик волны) стоят.
final hutredWindowUnfocused = ValueNotifier<bool>(false);

/// Пока активна другая программа (например, игра), Hutred не отнимает
/// у неё видеокарту, но и не «замирает», как раньше:
/// - не в фокусе — прогресс и строки текста обновляются 4 раза в секунду
///   (в игровом режиме 2), смена трека видна, вечные анимации стоят;
/// - свёрнут или в трее — не рисуем вообще.
class _WindowsVisualActivity extends StatefulWidget {
  const _WindowsVisualActivity({required this.child});

  final Widget child;

  @override
  State<_WindowsVisualActivity> createState() => _WindowsVisualActivityState();
}

class _WindowsVisualActivityState extends State<_WindowsVisualActivity>
    with WidgetsBindingObserver {
  AppLifecycleState? _state;
  late final SettingsStore _settings = context.read<SettingsStore>();

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _state = binding.lifecycleState;
    binding.addObserver(this);
    _settings.addListener(_apply);
    _apply();
  }

  /// Окно в фокусе (или состояние ещё неизвестно).
  bool get _focused => _state == null || _state == AppLifecycleState.resumed;

  /// Окно видно, но в фокусе другая программа.
  bool get _unfocused => _state == AppLifecycleState.inactive;

  VisualsLevel get _level {
    if (_focused) return VisualsLevel.full;
    if (_unfocused) return _settings.gameMode ? VisualsLevel.economy : VisualsLevel.reduced;
    return VisualsLevel.off;
  }

  void _apply() {
    if (!mounted) return;
    final level = _level;
    context.read<PlayerService>().setVisualsLevel(level);
    hutredWindowUnfocused.value = level == VisualsLevel.reduced || level == VisualsLevel.economy;
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == _state) return;
    _state = state;
    _apply();
  }

  @override
  void dispose() {
    _settings.removeListener(_apply);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Совсем без анимаций — только когда окна не видно.
  @override
  Widget build(BuildContext context) =>
      TickerMode(enabled: _level != VisualsLevel.off, child: widget.child);
}

/// Для сообщений внизу экрана из любого места (например, из плеера).
final hutredMessengerKey = GlobalKey<ScaffoldMessengerState>();

class HutredApp extends StatelessWidget {
  const HutredApp({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    return MaterialApp(
      title: 'Hutred',
      navigatorKey: hutredNavigatorKey,
      scaffoldMessengerKey: hutredMessengerKey,
      debugShowCheckedModeBanner: false,
      theme: HutredTheme.build(settings.accent, settings.background, settings.style,
          settings.style == 'mono' && settings.monoLive),
      themeAnimationDuration: const Duration(milliseconds: 250),
      home: const _Gate(),
      builder: (context, child) {
        if (settings.style == 'glass') {
          child = GlassBackdrop(
              accent: settings.accent, ink: settings.background.ink, child: child!);
        }
        if (settings.style == 'mono' && settings.monoLive) {
          child = MonoLiveBackdrop(
            ink: settings.background.ink,
            playing: context.select<PlayerService, bool>((p) => p.playing),
            levels: () {
              final p = context.read<PlayerService>();
              return AudioLevels.at(p.position, p.duration);
            },
            child: child!,
          );
        }
        child = _UiScale(scale: settings.uiScale, child: child!);
        if (!HutredTheme.desktop) {
          // Как в Spotify и iOS: начал листать — клавиатура убирается сама.
          child = NotificationListener<ScrollStartNotification>(
            onNotification: _hideKeyboardOnScroll,
            child: child!,
          );
        }
        if (!HutredTheme.desktop || !Platform.isWindows) return child!;
        // Приложение занимает всё окно, полоса лежит поверх него, а
        // содержимому сообщаем «отступ сверху», как для строки состояния.
        final mq = MediaQuery.of(context);
        const h = HutredTitleBar.height;
        return Stack(children: [
          ValueListenableBuilder<bool>(
            valueListenable: hutredWindowUnfocused,
            child: child,
            builder: (context, unfocused, child) => MediaQuery(
              data: mq.copyWith(
                padding: mq.padding.copyWith(top: mq.padding.top + h),
                viewPadding: mq.viewPadding.copyWith(top: mq.viewPadding.top + h),
                // Игровой режим или окно не в фокусе — без вечных анимаций.
                disableAnimations: mq.disableAnimations || settings.gameMode || unfocused,
              ),
              child: child!,
            ),
          ),
          const Positioned(top: 0, left: 0, right: 0, child: HutredTitleBar()),
        ]);
      },
    );
  }
}


/// Пальцем начали листать список вверх-вниз — прячем клавиатуру.
/// Не трогаем прокрутку внутри самого поля ввода (многострочный текст)
/// и сдвиг рядов вбок (фильтры-«чипсы»).
bool _hideKeyboardOnScroll(ScrollStartNotification n) {
  if (n.dragDetails == null || n.metrics.axis != Axis.vertical) return false;
  if (n.context?.findAncestorWidgetOfExactType<EditableText>() != null) return false;
  final focus = FocusManager.instance.primaryFocus;
  if (focus?.context?.findAncestorStateOfType<EditableTextState>() != null) {
    focus!.unfocus();
  }
  return false;
}

/// На большом окне (во весь экран на широком мониторе) всё становится
/// крупнее, чтобы не оставалось пустых полей. [scale] 0 — по ширине окна.
class _UiScale extends StatelessWidget {
  const _UiScale({required this.scale, required this.child});
  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final mq = MediaQuery.of(context);
      // Авто: по ширине и высоте окна, чтобы во весь экран на большом
      // мониторе интерфейс заполнял его, а не терялся посередине.
      final auto = [box.maxWidth / 1440, box.maxHeight / 840].reduce((a, b) => a < b ? a : b);
      // Телефон: «Авто» нет, 0 — обычный размер. Крупнее — только пока
      // остаётся 320 точек в ширину, иначе строкам не хватит места.
      final s = !HutredTheme.desktop
          ? math.min(scale > 0 ? scale.clamp(0.8, 1.2).toDouble() : 1.0,
              math.max(1.0, math.min(box.maxWidth, box.maxHeight) / 320))
          : scale > 0
              ? scale
              : auto.clamp(1.0, 1.6).toDouble();
      if ((s - 1).abs() < 0.01 || !box.hasBoundedWidth || !box.hasBoundedHeight) return child;
      final size = Size(box.maxWidth / s, box.maxHeight / s);
      return MediaQuery(
        data: mq.copyWith(
          size: size,
          devicePixelRatio: mq.devicePixelRatio * s,
          padding: mq.padding / s,
          viewPadding: mq.viewPadding / s,
          viewInsets: mq.viewInsets / s,
        ),
        // Рамка ровно во всё окно: иначе при свободных ограничениях
        // FittedBox сжимается до размера содержимого и справа/снизу
        // остаётся чёрная полоса.
        child: SizedBox(
          width: box.maxWidth,
          height: box.maxHeight,
          child: FittedBox(
            fit: BoxFit.fill,
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(size: size, child: child),
          ),
        ),
      );
    });
  }
}

/// Что показать при запуске: вход → «кого слушаешь» → само приложение.
class _Gate extends StatelessWidget {
  const _Gate();

  @override
  Widget build(BuildContext context) {
    final acc = context.watch<AccountService>();
    final settings = context.watch<SettingsStore>();
    if (acc.enabled && !acc.signedIn && !settings.guest) return const WelcomeScreen();
    if (acc.signedIn && settings.pickTheme) return const ThemePickerScreen();
    if (acc.signedIn && settings.pickArtists) return const ArtistPickerScreen();
    return const HomeShell();
  }
}
