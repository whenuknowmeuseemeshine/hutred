import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/account_service.dart';
import '../services/friends_service.dart';
import '../services/jam_service.dart';
import '../services/library_store.dart';
import '../services/offline_service.dart';
import '../services/player_service.dart';
import '../services/settings_store.dart';
import 'screens/friends_screen.dart';
import 'screens/jam_screen.dart';
import 'screens/library_screen.dart';
import 'screens/now_playing_screen.dart';
import 'screens/playlists_screen.dart';
import 'screens/search_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/transfer_screen.dart';
import 'screens/wave_screen.dart';
import 'widgets/update_toast.dart';
import 'widgets/blurred_background.dart';
import 'widgets/mini_player.dart';
import '../main.dart' show hutredNavigatorKey;
import 'shell_nav.dart';
import 'theme.dart';
import 'icons.dart';

/// Каркас приложения: на широком экране боковая панель, на телефоне — нижняя.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  static _HomeShellState? _active;

  /// Открыть экран внутри текущей вкладки — так нижний бар с плеером
  /// остаётся видно. false — оболочки нет (тогда открывайте как обычно).
  static bool push(Route<void> route) {
    final shell = _active;
    final nav = shell?._navKeys[shell._current]?.currentState;
    if (shell == null || !shell.mounted || nav == null) return false;
    // Сверху открыт экран «Сейчас играет» или другой поверх вкладок — закрываем.
    hutredNavigatorKey.currentState?.popUntil((r) => r.isFirst);
    nav.push(route);
    return true;
  }

  @override
  State<HomeShell> createState() => _HomeShellState();
}

/// Все вкладки. Порядок пользователь меняет в Настройках.
final navTabs = {
  'wave': (icon: Ic.waves, selected: Ic.waves, label: 'Волна'),
  'library': (icon: Ic.library_music_outlined, selected: Ic.library_music_outlined, label: 'Медиатека'),
  'search': (icon: Ic.search, selected: Ic.search, label: 'Поиск'),
  'playlists': (icon: Ic.queue_music, selected: Ic.queue_music, label: 'Плейлисты'),
  'jam': (icon: Ic.graphic_eq, selected: Ic.graphic_eq, label: 'Джем'),
  'friends': (icon: Ic.people_outline, selected: Ic.people_outline, label: 'Друзья'),
  'transfer': (icon: Ic.move_to_inbox_outlined, selected: Ic.move_to_inbox_outlined, label: 'Перенос'),
  'settings': (icon: Ic.settings_outlined, selected: Ic.settings_outlined, label: 'Настройки'),
};

class _HomeShellState extends State<HomeShell> {
  String? _tabId;
  // Открытый из меню закреплённый плейлист: какой и на чьей вкладке.
  String? _openPl;
  Route<void>? _plRoute;
  String? _plTab;

  /// Закрыть плейлист, открытый из меню слева (переход на другую вкладку).
  void _closePinned() {
    final route = _plRoute;
    final nav = _plTab == null ? null : _navKeys[_plTab!]?.currentState;
    if (route != null && nav != null && route.isActive) nav.removeRoute(route);
    _plRoute = null;
    _plTab = null;
    if (_openPl != null) setState(() => _openPl = null);
  }
  final Map<String, GlobalKey<NavigatorState>> _navKeys = {
    for (final id in navTabs.keys) id: GlobalKey<NavigatorState>(),
  };

  static Widget _page(String id) => navPage(id);

  StreamSubscription<JamInvite>? _inviteSub;
  StreamSubscription<FriendInfo>? _requestSub;

  /// Разовое сообщение после переезда на свой сервер (декабрь 2026).
  Future<void> _moveNotice() async {
    final s = context.read<SettingsStore>();
    if (!mounted || s.noticeSeen >= 1) return;
    s.noticeSeen = 1;
    // Новым пользователям рассказывать не о чем.
    if (context.read<LibraryStore>().tracks.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Hutred переехал на свой сервер'),
        content: const Text(
            'Аккаунты, медиатека и плейлисты на месте, лимитов облака больше нет.\n\n'
            '• Аватарку и треки, которые ты загружал со своего устройства, нужно загрузить заново.\n'
            '• Если что-то не играет напрямую, музыку теперь достаёт сервер Hutred.\n'
            '• iPhone: в SideStore удали старый источник Hutred и добавь новый:\n'
            'hutred.netcraze.link/storage/v1/object/public/releases/sidestore.json'),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Понятно')),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    HomeShell._active = this;
    if (HutredTheme.desktop) HardwareKeyboard.instance.addHandler(_onEsc);
    WidgetsBinding.instance.addPostFrameCallback((_) => _moveNotice());
    // Новая заявка в друзья — всплывающим сообщением с кнопкой «Принять».
    _requestSub = context.read<FriendsService>().newRequests.listen((f) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: hutredToastDuration,
        persist: false,
        content: Text('${f.name} хочет добавить тебя в друзья'),
        action: SnackBarAction(
          label: 'Принять',
          onPressed: () => context.read<FriendsService>().accept(f),
        ),
      ));
    });
    // Приглашения в джем — всплывающим сообщением с кнопкой «Войти».
    _inviteSub = context.read<JamService>().invites.listen((inv) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: hutredToastDuration,
        persist: false,
        content: Text('${inv.fromName} зовёт тебя в джем'),
        action: SnackBarAction(
          label: 'Войти',
          onPressed: () async {
            try {
              await context.read<JamService>().join(inv.host);
              if (mounted) _openJam();
            } catch (_) {}
          },
        ),
      ));
    });
  }

  /// Esc закрывает открытую страницу (аккаунт, исполнитель, плейлист…).
  /// Окна и меню закрываются сами — их не трогаем, чтобы не закрыть два слоя.
  bool _onEsc(KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape) return false;
    final root = hutredNavigatorKey.currentState;
    if (root != null) {
      Route<dynamic>? top;
      root.popUntil((r) {
        top = r;
        return true;
      });
      if (top is PopupRoute) return false;
      if (root.canPop()) {
        root.maybePop();
        return true;
      }
    }
    if (_openPl != null) {
      _closePinned();
      return true;
    }
    final nav = _navKeys[_current]?.currentState;
    if (nav != null && nav.canPop()) {
      nav.maybePop();
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onEsc);
    if (HomeShell._active == this) HomeShell._active = null;
    _requestSub?.cancel();
    _inviteSub?.cancel();
    super.dispose();
  }

  /// Джем: своя вкладка, а если её скрыли — открываем поверх текущей.
  void _openJam() {
    if (_order.contains('jam')) {
      setState(() => _tabId = 'jam');
    } else {
      _navKeys[_current]!.currentState?.push(MaterialPageRoute(builder: (_) => const JamScreen()));
    }
  }

  List<String> get _order => context.read<SettingsStore>().visibleNav;

  String get _current {
    final id = _tabId;
    // Вкладку скрыли, пока она была открыта, — возвращаемся на первую.
    return id != null && _order.contains(id) ? id : _order.first;
  }

  int get _tab {
    final i = _order.indexOf(_current);
    return i < 0 ? 0 : i;
  }

  void _select(int i) {
    final id = _order[i];
    if (id == _current) {
      // Повторное нажатие на вкладку возвращает к её началу.
      _navKeys[id]!.currentState?.popUntil((r) => r.isFirst);
    } else {
      setState(() => _tabId = id);
    }
  }

  Widget _stack(String? bg) {
    final order = _order;
    return IndexedStack(
      index: _tab,
      children: [
        for (final id in order)
          TickerMode(
            key: ValueKey(id),
            enabled: id == _current,
            child: _TabBackground(
              // На «Волне» свой, чёткий фон; на остальных — размытый.
              imagePath: id == 'wave' ? null : bg,
              child: Navigator(
                key: _navKeys[id],
                onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => _page(id)),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    final order = settings.visibleNav;
    final wide = MediaQuery.sizeOf(context).width >= 800;
    final extended = MediaQuery.sizeOf(context).width >= 1150;

    final body = PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final nav = _navKeys[_current]!.currentState;
        if (nav != null && nav.canPop()) {
          nav.pop();
        } else if (_tab != 0) {
          setState(() => _tabId = order.first);
        } else {
          SystemNavigator.pop();
        }
      },
      child: Builder(builder: (context) {
        // Полоски сверху не должны залезать под кнопки окна: если хоть одна
        // показана, отступ сверху берут они, а содержимое под ними — без отступа.
        final inJam = context.watch<JamService>().active;
        final banner = inJam || !context.watch<OfflineService>().online;
        final top = MediaQuery.paddingOf(context).top;
        final body = _KeyboardShortcuts(child: _stack(settings.waveBackground));
        return Stack(children: [
          Column(
            children: [
              if (banner) SizedBox(height: top),
              if (inJam) _JamBanner(onTap: _openJam),
              const _OfflineBanner(),
              Expanded(
                child: banner
                    ? MediaQuery.removePadding(context: context, removeTop: true, child: body)
                    : body,
              ),
            ],
          ),
          // Плашка обновления — своя у каждого стиля.
          const UpdateToast(),
        ]);
      }),
    );

    final style = HutredStyle.of(context);
    // Закреплённые плейлисты стоят в общем порядке вкладок (его меняют
    // во «Внешнем виде»), с обложкой вместо значка — как в Spotify.
    final lib = context.watch<LibraryStore>();
    final friendsBadge = context.watch<FriendsService>().incoming.length;
    NavItem? navItem(String id) {
      if (id.startsWith('pl:')) {
        final p = lib.playlistById(id.substring(3));
        if (p == null) return null; // плейлист удалили
        return (
          id: id,
          icon: Ic.queue_music,
          label: p.name,
          badge: 0,
          art: PlaylistCollage(tracks: lib.tracksOf(p), cover: p.cover, size: 26),
        );
      }
      final tab = navTabs[id];
      if (tab == null) return null;
      return (
        id: id,
        icon: tab.icon,
        label: tab.label,
        badge: id == 'friends' ? friendsBadge : 0,
        art: null,
      );
    }

    final items = <NavItem>[
      for (final id in settings.navLayout)
        if (navItem(id) case final it?) it,
    ];
    void onSelect(String id) {
      if (id.startsWith('pl:')) {
        if (_openPl == id) return;
        _closePinned();
        final route = MaterialPageRoute<void>(
            builder: (_) => PlaylistDetailScreen(playlistId: id.substring(3)));
        _plRoute = route;
        _plTab = _current;
        setState(() => _openPl = id);
        _navKeys[_current]!.currentState?.push(route);
        // Закрыли кнопкой «назад» — снимаем подсветку в меню.
        route.popped.then((_) {
          if (mounted && identical(_plRoute, route)) {
            _plRoute = null;
            _plTab = null;
            setState(() => _openPl = null);
          }
        });
        return;
      }
      // Любая вкладка закрывает открытый из меню плейлист.
      final wasPinned = _openPl != null;
      _closePinned();
      final i = order.indexOf(id);
      if (wasPinned && order[i] == _current) return;
      _select(i);
    }

    if (wide) {
      // Три раскладки по макетам: A — боковая панель, B — стеклянные панели,
      // C — меню сверху.
      if (style.glass) {
        return Scaffold(
          body: Padding(
            padding: EdgeInsets.fromLTRB(12, MediaQuery.paddingOf(context).top + 4, 12, 12),
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: Row(
                children: [
                  GlassRail(items: items, selected: _openPl ?? _current, onSelect: onSelect),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(child: GlassPanel(child: body)),
                        const MiniPlayer(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      if (style.sharp) {
        return Scaffold(
          body: Column(
            children: [
              SharpTopNav(items: items, selected: _openPl ?? _current, onSelect: onSelect),
              Expanded(
                child: MediaQuery.removePadding(
                    context: context, removeTop: true, child: body),
              ),
              const MiniPlayer(),
            ],
          ),
        );
      }
      // Как в макете: нижний бар на всю ширину окна, боковая панель над ним.
      return Scaffold(
        body: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  MonoSidebar(
                    items: items,
                    selected: _openPl ?? _current,
                    onSelect: onSelect,
                    compact: !extended,
                  ),
                  Expanded(child: body),
                ],
              ),
            ),
            const MiniPlayer(),
          ],
        ),
      );
    }

    final hideMiniPlayer =
        !HutredTheme.desktop && MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      body: Column(
        children: [
          Expanded(child: body),
          if (!hideMiniPlayer) const MiniPlayer(),
        ],
      ),
      // На телефоне плейлисты живут в Медиатеке, а перенос — в Настройках:
      // так меню помещается в одну строку.
      bottomNavigationBar: PhoneNav(
        items: [
          for (final i in items)
            if (i.id != 'playlists' && i.id != 'transfer' && !i.id.startsWith('pl:')) i
        ],
        selected: _openPl ?? _current,
        onSelect: onSelect,
      ),
    );
  }
}

/// Горячие клавиши на десктопе: Ctrl+Пробел — пауза, Ctrl+→/← — треки,
/// Ctrl+L — открыть плеер с текстом.
class _KeyboardShortcuts extends StatelessWidget {
  const _KeyboardShortcuts({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final player = context.read<PlayerService>();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space, control: true): player.togglePlay,
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause): player.togglePlay,
        const SingleActivator(LogicalKeyboardKey.arrowRight, control: true): player.next,
        const SingleActivator(LogicalKeyboardKey.mediaTrackNext): player.next,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true): player.previous,
        const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious): player.previous,
        const SingleActivator(LogicalKeyboardKey.keyL, control: true): () {
          if (player.current != null) NowPlayingScreen.open(context);
        },
      },
      child: Focus(autofocus: true, child: child),
    );
  }
}

/// Размытый свой фон под вкладкой: страницы и шапки становятся прозрачными.
class _TabBackground extends StatelessWidget {
  const _TabBackground({required this.imagePath, required this.child});
  final String? imagePath;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (imagePath == null) return child;
    final theme = Theme.of(context);
    return BlurredBackground(
      imagePath: imagePath,
      child: Theme(
        data: theme.copyWith(
          scaffoldBackgroundColor: Colors.transparent,
          appBarTheme: theme.appBarTheme.copyWith(backgroundColor: Colors.transparent),
        ),
        child: child,
      ),
    );
  }
}


/// Полоска «Джем»: с кем слушаешь, нажатие открывает экран джема.
class _JamBanner extends StatelessWidget {
  const _JamBanner({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final jam = context.watch<JamService>();
    final others = jam.members.where((m) => m.uid != context.read<AccountService>().user?.id);
    final who = others.isEmpty
        ? 'пока никого — позови друзей'
        : others.map((m) => m.name).take(3).join(', ');
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Color.alphaBlend(scheme.primary.withValues(alpha: 0.18), scheme.surface),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            Icon(Ic.graphic_eq_rounded, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Джем: $who',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            ),
            Icon(Ic.chevron_right, size: 18),
          ]),
        ),
      ),
    );
  }
}

/// Полоска «Нет интернета», пока связи нет.
class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner();

  @override
  Widget build(BuildContext context) {
    final off = context.watch<OfflineService>();
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      child: off.online
          ? const SizedBox(width: double.infinity)
          : Material(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: InkWell(
                onTap: off.checkOnline,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      Icon(Ic.cloud_off, size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Нет интернета — играют скачанные треки (${off.count}). '
                          'Нажми, чтобы проверить снова.',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

/// Экран вкладки (его можно открыть и из Настроек, если вкладка скрыта).
Widget navPage(String id) => switch (id) {
      'wave' => const WaveScreen(),
      'library' => const LibraryScreen(),
      'search' => const SearchScreen(),
      'playlists' => const PlaylistsScreen(),
      'transfer' => const TransferScreen(),
      'friends' => const FriendsScreen(),
      'jam' => const JamScreen(),
      _ => const SettingsScreen(),
    };
