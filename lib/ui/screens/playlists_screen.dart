import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/playlist.dart';
import '../../models/track.dart';
import '../../services/account_service.dart';
import '../../services/library_store.dart';
import '../../services/settings_store.dart';
import '../../services/offline_service.dart';
import '../../services/player_service.dart';
import '../../services/genre_service.dart';
import '../../services/playlist_sync.dart';
import '../actions.dart';
import '../theme.dart';
import '../widgets/artwork.dart';
import '../widgets/cover_color.dart';
import '../widgets/smooth_menu.dart';
import '../widgets/filter_field.dart';
import '../widgets/controls.dart' show ShuffleIcon;
import '../widgets/track_tile.dart';
import '../icons.dart';

class PlaylistsScreen extends StatelessWidget {
  const PlaylistsScreen({super.key});

  Future<void> _create(BuildContext context) async {
    final name = await AppActions.askText(context,
        title: 'Новый плейлист', hint: 'Название', action: 'Создать');
    if (name == null || !context.mounted) return;
    context.read<LibraryStore>().createPlaylist(name);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final favs = store.favorites;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Плейлисты'),
        actions: [
          IconButton(
            tooltip: 'Новый плейлист',
            onPressed: () => _create(context),
            icon: Icon(Ic.playlist_add),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 96),
        children: [
          ListTile(
            leading: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                gradient: LinearGradient(
                  colors: [
                    Theme.of(context).colorScheme.primary,
                    HSLColor.fromColor(Theme.of(context).colorScheme.primary)
                        .withLightness(0.3)
                        .toColor(),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Icon(Ic.favorite,
                  color: Theme.of(context).colorScheme.onPrimary),
            ),
            title: const Text('Любимые треки',
                style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(tracksWord(favs.length)),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const PlaylistDetailScreen(playlistId: null))),
          ),
          for (final p in store.playlists)
            ListTile(
              leading: PlaylistCollage(tracks: store.tracksOf(p), cover: p.cover),
              title: Text(p.name,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                  [
                    if (p.owner != null) p.owner!,
                    tracksWord(store.tracksOf(p).length),
                    if (p.description.isNotEmpty) p.description,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => PlaylistDetailScreen(playlistId: p.id))),
            ),
          if (store.playlists.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                children: [
                  const Text(
                    'Собирай треки из разных источников в один плейлист: '
                    'файлы, YouTube и радио вперемешку.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: HutredTheme.muted, height: 1.4),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: () => _create(context),
                    icon: Icon(Ic.playlist_add),
                    label: const Text('Создать плейлист'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Обложка плейлиста из первых четырёх треков.
class PlaylistCollage extends StatelessWidget {
  const PlaylistCollage({super.key, required this.tracks, this.cover, this.size = 52});
  final List<Track> tracks;
  final String? cover;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = cover;
    if (c != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular((size > 100 ? 8 : 4) * HutredStyle.of(context).artScale),
        child: Image(
          image: artworkProvider(c),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Artwork(
              track: tracks.isEmpty ? null : tracks.first, size: size, radius: 4),
        ),
      );
    }
    if (tracks.length < 4) {
      return Artwork(
          track: tracks.isEmpty ? null : tracks.first, size: size, radius: 4);
    }
    final half = size / 2;
    return ClipRRect(
      borderRadius: BorderRadius.circular((size > 100 ? 8 : 4) * HutredStyle.of(context).artScale),
      child: SizedBox.square(
        dimension: size,
        child: Wrap(
          children: [
            for (final t in tracks.take(4))
              Artwork(track: t, size: half, radius: 0),
          ],
        ),
      ),
    );
  }
}

/// Плейлист или «Любимые треки» (когда playlistId == null).
class PlaylistDetailScreen extends StatefulWidget {
  const PlaylistDetailScreen({super.key, required this.playlistId});
  final String? playlistId;

  @override
  State<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

enum _PSort { custom, title, artist, recent }

class _PlaylistDetailScreenState extends State<PlaylistDetailScreen> {
  String _q = '';

  /// Выбранный жанр-чип (null — все треки).
  String? _genre;
  _PSort _sort = _PSort.custom;
  // Поле поиска переезжает по дереву, когда список фильтруется: без ключа
  // оно пересоздавалось и съедало первую букву вместе с фокусом.
  final _searchKey = GlobalKey();
  String? get playlistId => widget.playlistId;

  @override
  void initState() {
    super.initState();
    // Чужой плейлист: сразу подтягиваем свежую версию от автора.
    final id = playlistId;
    final p = id == null ? null : context.read<LibraryStore>().playlistById(id);
    if (p != null && p.isFollowed) context.read<AccountService>().refreshFollowed();
  }

  Future<void> _edit(BuildContext context, Playlist p) async {
    final store = context.read<LibraryStore>();
    final res = await showDialog<_EditResult>(
      context: context,
      builder: (_) => _EditPlaylistDialog(playlist: p),
    );
    if (res == null || !context.mounted) return;
    if (res.delete) {
      final ok = await AppActions.confirm(context,
          title: 'Удалить плейлист?',
          body: '«${p.name}» будет удалён. Треки останутся в медиатеке.');
      if (ok && context.mounted) {
        Navigator.of(context).pop();
        store.deletePlaylist(p.id);
      }
      return;
    }
    String? cover;
    if (res.pickedCover != null) {
      try {
        cover = await context.read<AccountService>().saveCover(res.pickedCover!, 'playlist-${p.id}');
      } catch (_) {
        cover = res.pickedCover;
      }
    }
    store.updatePlaylist(p.id,
        name: res.name,
        description: res.description,
        cover: cover,
        removeCover: res.removeCover && cover == null);
  }

  static String _ago(DateTime? t) {
    if (t == null) return 'ещё не обновлялся';
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'обновлён только что';
    if (d.inHours < 1) return 'обновлён ${d.inMinutes} мин назад';
    if (d.inDays < 1) return 'обновлён ${d.inHours} ч назад';
    return 'обновлён ${d.inDays} дн. назад';
  }

  /// Привязка к оригиналу: вставить ссылку / обновить сейчас / отвязать.
  Future<void> _sourceDialog(BuildContext context, Playlist p) async {
    final sync = context.read<PlaylistSync>();
    final url = TextEditingController(text: p.sourceUrl ?? '');
    final action = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(p.isLinked ? 'Обновляется из ${p.sourceName}' : 'Обновлять из оригинала'),
        content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            p.isLinked
                ? 'Новые треки оригинала добавляются сами, убранные — убираются '
                    '(в медиатеке остаются). Свои добавленные треки не трогаем. '
                    'Сверка — при запуске и каждые 3 часа; ${_ago(p.syncedAt)}.'
                : 'Вставь ссылку на открытый плейлист Spotify, Яндекс Музыки, '
                    'YouTube или SoundCloud — этот плейлист будет обновляться вместе с ним.',
            style: const TextStyle(height: 1.4),
          ),
          const SizedBox(height: 14),
          TextField(
            // Ровная строка: буквы не прыгают при наборе.
            strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
            controller: url,
            readOnly: p.isLinked,
            decoration: const InputDecoration(
              labelText: 'Ссылка на оригинал',
              hintText: 'https://open.spotify.com/playlist/…',
            ),
          ),
        ])),
        actions: [
          if (p.isLinked)
            TextButton(onPressed: () => Navigator.pop(c, 'unlink'), child: const Text('Отвязать')),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Отмена')),
          FilledButton(
            onPressed: () => Navigator.pop(c, p.isLinked ? 'sync' : 'link'),
            child: Text(p.isLinked ? 'Обновить сейчас' : 'Привязать'),
          ),
        ],
      ),
    );
    final link = url.text.trim();
    url.dispose();
    if (action == null || !context.mounted) return;
    if (action == 'unlink') {
      sync.unlink(p.id);
      AppActions.toast(context, 'Плейлист больше не обновляется из ${p.sourceName}');
      return;
    }
    AppActions.toast(context, 'Сверяю с оригиналом…');
    try {
      final msg = action == 'link' ? await sync.link(p.id, link) : await sync.sync(p.id);
      if (context.mounted) AppActions.toast(context, msg);
    } catch (e) {
      if (context.mounted) {
        AppActions.toast(context, e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  Future<void> _share(BuildContext context, Playlist p, List<Track> tracks) async {
    final acc = context.read<AccountService>();
    if (!acc.signedIn) {
      AppActions.toast(context, 'Чтобы делиться, войди в аккаунт');
      return;
    }
    try {
      final link = await acc.sharePlaylist(p, tracks);
      await Clipboard.setData(ClipboardData(text: link));
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Ссылка скопирована'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(link, style: const TextStyle(fontFamily: 'monospace')),
              const SizedBox(height: 12),
              const Text(
                'Отправь её другу. В Hutred: «Добавить музыку» → «По ссылке» — '
                'плейлист появится у него и дальше будет обновляться сам, '
                'когда ты его меняешь. Ссылка у плейлиста всегда одна.',
                style: TextStyle(color: HutredTheme.muted),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Готово')),
          ],
        ),
      );
    } catch (e) {
      if (context.mounted) {
        AppActions.toast(context, 'Не удалось поделиться: ${'$e'.replaceFirst('Exception: ', '')}');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final player = context.watch<PlayerService>();
    final playlist = playlistId == null ? null : store.playlistById(playlistId!);
    if (playlistId != null && playlist == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('Плейлист удалён')));
    }
    final all = playlist == null ? store.favorites : store.tracksOf(playlist);
    // Поиск внутри плейлиста. Пока ищем — перетаскивать нельзя.
    final genres = context.watch<GenreService>();
    var tracks = _q.isEmpty ? all : all.where((t) => trackMatches(t, _q)).toList();
    if (_genre != null) tracks = tracks.where((t) => genres.of(t).contains(_genre)).toList();
    if (_sort != _PSort.custom) {
      tracks = [...tracks];
      switch (_sort) {
        case _PSort.title:
          tracks.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        case _PSort.artist:
          tracks.sort((a, b) => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()));
        case _PSort.recent:
          tracks.sort((a, b) => b.addedAt.compareTo(a.addedAt));
        case _PSort.custom:
          break;
      }
    }
    final filtered = _q.isNotEmpty || _genre != null || _sort != _PSort.custom;
    final genreList = genres.top(all);
    final name = playlist?.name ?? 'Любимые треки';
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final style = HutredStyle.of(context);
    final coverSize = style.glass ? (wide ? 168.0 : 220.0) : (wide ? 196.0 : 220.0);
    final scheme = Theme.of(context).colorScheme;
    final owner = playlist?.owner ?? context.watch<AccountService>().username ?? 'Ты';
    final meta = [
      tracksWord(all.length),
      if (totalDuration(all).isNotEmpty) totalDuration(all),
    ].join(', ');

    Widget cover = playlist == null
        ? Container(
            width: coverSize,
            height: coverSize,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10 * style.artScale),
              gradient: LinearGradient(
                colors: [
                  scheme.primary,
                  HSLColor.fromColor(scheme.primary).withLightness(0.3).toColor(),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Icon(Ic.favorite, size: coverSize * 0.4, color: scheme.onPrimary),
          )
        : GestureDetector(
            onTap: playlist.isFollowed ? null : () => _edit(context, playlist),
            child: PlaylistCollage(tracks: tracks, cover: playlist.cover, size: coverSize),
          );
    // Тень под обложкой: у «Стекла» — цветное свечение.
    cover = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10 * style.artScale),
        boxShadow: [
          BoxShadow(
            color: style.glass
                ? scheme.primary.withValues(alpha: 0.45)
                : Colors.black.withValues(alpha: 0.35),
            blurRadius: style.glass ? 24 : 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: cover,
    );

    final label = playlist?.isFollowed == true ? 'Плейлист (подписка)' : 'Плейлист';
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (style.glass)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(label,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFD8D4FE))),
          )
        else if (wide)
          Text(style.sharp ? label.toUpperCase() : label,
              style: TextStyle(
                  fontSize: style.sharp ? 11 : 13,
                  letterSpacing: style.sharp ? 1 : 0,
                  fontWeight: FontWeight.w600,
                  color: style.sharp ? scheme.primary : const Color(0xFFD4D4D4))),
        SizedBox(height: style.glass ? 10 : 8),
        Text(name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: style.display(wide ? (style.glass ? 44 : 64) : 26)),
        if ((playlist?.description ?? '').isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(playlist!.description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xFFA3A3A3))),
        ],
        const SizedBox(height: 8),
        // Как в Spotify: автор · число треков, общая длительность.
        Text.rich(
          TextSpan(children: [
            TextSpan(
                text: owner,
                style: const TextStyle(color: HutredTheme.text, fontWeight: FontWeight.w700)),
            TextSpan(text: ' · $meta'),
          ]),
          style: const TextStyle(color: Color(0xFFD4D4D4), fontSize: 13),
        ),
      ],
    );

    final header = Padding(
      padding: EdgeInsets.fromLTRB(wide ? 32 : 20, 8, wide ? 32 : 20, wide ? 24 : 12),
      child: wide
          ? Row(
              crossAxisAlignment:
                  style.glass ? CrossAxisAlignment.center : CrossAxisAlignment.end,
              children: [
                cover,
                const SizedBox(width: 28),
                Expanded(child: titleBlock),
              ],
            )
          // Телефон: обложка по центру, под ней название.
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: cover),
                const SizedBox(height: 20),
                titleBlock,
              ],
            ),
    );

    final canPlay = tracks.isNotEmpty;
    final listPlaying = player.playing && player.isFrom(tracks);
    void play() => player.playOrToggle(tracks);
    void shuffle() => player.shuffleList(tracks);
    // Перемешивание: значок показывает режим (обычное / с рекомендациями),
    // когда играет этот плейлист.
    final mine = player.isFrom(tracks);
    final shuffleBtn = IconButton(
      tooltip: !(mine && player.shuffle)
          ? 'Перемешать'
          : player.smartShuffle
              ? 'Перемешивание с рекомендациями'
              : 'Перемешивание включено',
      onPressed: canPlay ? shuffle : null,
      icon: ShuffleIcon(on: mine && player.shuffle, smart: mine && player.smartShuffle, size: 24),
    );

    // Большая кнопка «Слушать»: круг (Моно), капсула со словом (Стекло),
    // прямоугольник цвета акцента (Резкий).
    final playButton = style.glass
        ? FilledButton.icon(
            onPressed: canPlay ? play : null,
            icon: Icon(listPlaying ? Ic.pause_rounded : Ic.play_arrow_rounded),
            label: Text(listPlaying ? 'Пауза' : 'Слушать'),
          )
        : SizedBox(
            width: style.sharp ? 76 : 56,
            height: 56,
            child: FilledButton(
              onPressed: canPlay ? play : null,
              style: FilledButton.styleFrom(
                padding: EdgeInsets.zero,
                shape: style.sharp ? const RoundedRectangleBorder() : const CircleBorder(),
                backgroundColor: style.sharp ? scheme.primary : Colors.white,
                foregroundColor:
                    style.sharp ? HutredTheme.onAccent(scheme.primary) : Colors.black,
              ),
              child: Icon(listPlaying ? Ic.pause_rounded : Ic.play_arrow_rounded, size: 32),
            ),
          );

    Widget iconAction(String tip, IconData icon, VoidCallback? onTap, {Color? color}) =>
        IconButton(
          tooltip: tip,
          onPressed: onTap,
          icon: Icon(icon, size: 24, color: color ?? const Color(0xFFA3A3A3)),
        );

    final download = Builder(builder: (context) {
      final off = context.watch<OfflineService>();
      final pinned = off.isPinned(playlistId);
      final done = tracks.where(off.isDownloaded).length;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          iconAction(
            pinned ? 'Удалить загрузки' : 'Скачать для прослушивания без интернета',
            pinned ? Ic.arrow_circle_down_rounded : Ic.arrow_circle_down_outlined,
            tracks.isEmpty && !pinned ? null : () => off.pin(playlistId, !pinned),
            color: pinned ? scheme.primary : null,
          ),
          if (pinned && done < tracks.length)
            Text('$done/${tracks.length}',
                style: const TextStyle(color: HutredTheme.muted, fontSize: 12)),
        ],
      );
    });

    final unfollow = playlist != null && playlist.isFollowed
        ? iconAction('Убрать из моих плейлистов', Ic.remove_circle_outline, () async {
            final ok = await AppActions.confirm(context,
                title: 'Убрать плейлист?',
                body: '«${playlist.name}» пропадёт из твоих плейлистов. '
                    'Вернуть можно снова по ссылке или со страницы автора.',
                action: 'Убрать');
            if (ok && context.mounted) {
              Navigator.of(context).pop();
              store.deletePlaylist(playlist.id);
            }
          })
        : null;
    final edit = playlist != null && !playlist.isFollowed
        ? iconAction('Изменить: название, описание, обложка', Ic.edit_outlined,
            () => _edit(context, playlist))
        : null;
    final share = playlist != null
        ? iconAction('Поделиться ссылкой', Ic.ios_share, () => _share(context, playlist, all))
        : null;
    // Обновление из оригинала (Spotify и др.).
    final syncing = playlist != null && context.watch<PlaylistSync>().isSyncing(playlist.id);
    final sync = playlist != null && !playlist.isFollowed
        ? iconAction(
            syncing
                ? 'Обновляю из ${playlist.sourceName}…'
                : playlist.isLinked
                    ? 'Обновляется из ${playlist.sourceName}'
                    : 'Обновлять из Spotify или другого сервиса',
            playlist.isLinked ? Ic.cloud_sync_outlined : Ic.link,
            syncing ? null : () => _sourceDialog(context, playlist),
            color: playlist.isLinked ? scheme.primary : null,
          )
        : null;
    final settings = context.watch<SettingsStore>();
    final pinnedNav = playlist != null && settings.isPlaylistPinned(playlist.id);
    final pinNav = playlist != null
        ? iconAction(
            pinnedNav ? 'Убрать из меню слева' : 'Закрепить в меню слева',
            pinnedNav ? Ic.push_pin : Ic.push_pin_outlined,
            () {
              settings.setPlaylistPinned(playlist.id, !pinnedNav);
              AppActions.toast(context,
                  pinnedNav ? 'Убран из меню' : '«${playlist.name}» теперь в меню');
            },
            color: pinnedNav ? scheme.primary : null,
          )
        : null;
    final search = all.length > 8
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 230),
            child: FilterField(
              key: _searchKey,
              hint: 'Найти в плейлисте',
              onChanged: (v) => setState(() => _q = v.trim()),
            ),
          )
        : null;

    final Widget actions;
    if (style.glass) {
      actions = Padding(
        padding: EdgeInsets.fromLTRB(wide ? 32 : 20, 0, wide ? 32 : 20, 16),
        child: Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            playButton,
            OutlinedButton.icon(
              onPressed: canPlay ? shuffle : null,
              icon: Icon(Ic.shuffle, size: 16),
              label: const Text('Перемешать'),
            ),
            if (playlist != null)
              OutlinedButton.icon(
                onPressed: () => _share(context, playlist, all),
                icon: Icon(Ic.ios_share, size: 16),
                label: const Text('Поделиться'),
              ),
            download,
            if (sync != null) sync,
            if (edit != null) edit,
            if (unfollow != null) unfollow,
            if (search != null) search,
          ],
        ),
      );
    } else if (wide) {
      const sortNames = {
        _PSort.custom: 'Свой порядок',
        _PSort.title: 'По названию',
        _PSort.artist: 'По исполнителю',
        _PSort.recent: 'Недавно добавленные',
      };
      // Сортировка, как на телефоне — меню у кнопки.
      final sortBtn = Builder(
        builder: (btn) => TextButton.icon(
          onPressed: () async {
            final v = await showHMenuFor<_PSort>(btn, items: [
              HMenuItem(_PSort.custom, Ic.reorder, playlist == null ? 'Сначала новые' : 'Свой порядок'),
              HMenuItem(_PSort.title, Ic.sort_by_alpha, 'По названию'),
              HMenuItem(_PSort.artist, Ic.person_outline, 'По исполнителю'),
              HMenuItem(_PSort.recent, Ic.schedule, 'Недавно добавленные'),
            ]);
            if (v != null && mounted) setState(() => _sort = v);
          },
          icon: Icon(Ic.swap_vert, size: 18),
          label: Text(_sort == _PSort.custom && playlist == null
              ? 'Сначала новые'
              : sortNames[_sort]!),
        ),
      );
      actions = Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 16),
        child: Row(
          children: [
            playButton,
            const SizedBox(width: 12),
            shuffleBtn,
            download,
            if (share != null) share,
            if (pinNav != null) pinNav,
            if (sync != null) sync,
            if (edit != null) edit,
            if (unfollow != null) unfollow,
            const Spacer(),
            if (search != null) Flexible(child: search),
            const SizedBox(width: 8),
            sortBtn,
          ],
        ),
      );
    } else {
      // Телефон: слева скачать/поделиться, справа перемешать и «играть».
      actions = Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 20, 8),
        child: Column(
          children: [
            Row(
              children: [
                download,
                if (share != null) share,
            if (pinNav != null) pinNav,
                if (sync != null) sync,
                if (edit != null) edit,
                if (unfollow != null) unfollow,
                const Spacer(),
                shuffleBtn,
                const SizedBox(width: 8),
                playButton,
              ],
            ),
            if (search != null)
              Padding(
                padding: const EdgeInsets.only(left: 12, top: 8),
                child: Align(alignment: Alignment.centerLeft, child: search),
              ),
          ],
        ),
      );
    }

    // Жанры плейлиста чипами, как в Spotify: нажал — остались треки этого жанра.
    Widget genreChips(EdgeInsets pad) => SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: pad,
            itemCount: genreList.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final g = genreList[i];
              final on = _genre == g;
              return GestureDetector(
                onTap: () => setState(() => _genre = on ? null : g),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: on ? HutredTheme.text : const Color(0xFF2A2A2A),
                      borderRadius: BorderRadius.circular(style.sharp ? 0 : 18),
                    ),
                    child: Text(g,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: on ? Colors.black : HutredTheme.text)),
                  ),
                ),
              );
            },
          ),
        );

    Future<void> pickSort() async {
      final v = await showHSheet<_PSort>(context, items: [
        HMenuItem(_PSort.custom, Ic.reorder, playlist == null ? 'Сначала новые' : 'Свой порядок'),
        HMenuItem(_PSort.title, Ic.sort_by_alpha, 'По названию'),
        HMenuItem(_PSort.artist, Ic.person_outline, 'По исполнителю'),
        HMenuItem(_PSort.recent, Ic.schedule, 'Недавно добавленные'),
      ]);
      if (v != null && mounted) setState(() => _sort = v);
    }

    // Фон шапки: свой цвет или цвет обложки.
    Future<void> pickBackground() async {
      const presets = <(String, Color)>[
        ('#4553D6', Color(0xFF4553D6)),
        ('#7A3FD6', Color(0xFF7A3FD6)),
        ('#C2386F', Color(0xFFC2386F)),
        ('#B3261E', Color(0xFFB3261E)),
        ('#C2591A', Color(0xFFC2591A)),
        ('#B8901A', Color(0xFFB8901A)),
        ('#1E8C4E', Color(0xFF1E8C4E)),
        ('#127A80', Color(0xFF127A80)),
        ('#2D6CB5', Color(0xFF2D6CB5)),
        ('#4A4A4A', Color(0xFF4A4A4A)),
      ];
      final cur = settings.headerBg(playlistId) ?? (playlist == null ? '#4553D6' : 'cover');
      await showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Фон шапки', style: style.display(20)),
              const SizedBox(height: 16),
              Wrap(spacing: 14, runSpacing: 14, children: [
                // Из обложки — кружок с обложкой первого трека.
                GestureDetector(
                  onTap: () {
                    settings.setHeaderBg(playlistId, 'cover');
                    Navigator.pop(ctx);
                  },
                  child: Container(
                    width: 52,
                    height: 52,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: cur == 'cover' ? Colors.white : Colors.transparent, width: 2),
                    ),
                    child: ClipOval(
                      child: all.isEmpty
                          ? const ColoredBox(color: Color(0xFF3A3A3A))
                          : Artwork(track: all.firstWhere((t) => t.artworkUrl != null, orElse: () => all.first), radius: 0),
                    ),
                  ),
                ),
                for (final (hex, c) in presets)
                  GestureDetector(
                    onTap: () {
                      settings.setHeaderBg(playlistId, hex);
                      Navigator.pop(ctx);
                    },
                    child: Container(
                      width: 52,
                      height: 52,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: cur == hex ? Colors.white : Colors.transparent, width: 2),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [c, HSLColor.fromColor(c).withLightness(0.18).toColor()],
                          ),
                        ),
                      ),
                    ),
                  ),
              ]),
              const SizedBox(height: 10),
              const Text('Первый кружок — цвет из обложек плейлиста',
                  style: TextStyle(fontSize: 13, color: HutredTheme.muted)),
            ]),
          ),
        ),
      );
    }

    // Ещё действия плейлиста (на телефоне — в «⋯», как в Spotify).
    Future<void> moreActions() async {
      if (playlist == null) {
        await pickBackground();
        return;
      }
      final v = await showHSheet<String>(context,
          header: HSheetHeader(
            art: PlaylistCollage(tracks: all, cover: playlist.cover, size: 52),
            title: playlist.name,
            subtitle: tracksWord(all.length),
          ),
          items: [
            HMenuItem('bg', Ic.palette_outlined, 'Фон шапки'),
            HMenuItem('share', Ic.ios_share, 'Поделиться ссылкой'),
            if (!playlist.isFollowed) HMenuItem('edit', Ic.edit_outlined, 'Изменить: название, описание, обложка'),
            if (!playlist.isFollowed)
              HMenuItem('sync', playlist.isLinked ? Ic.cloud_sync_outlined : Ic.link,
                  playlist.isLinked ? 'Обновляется из ${playlist.sourceName}' : 'Обновлять из Spotify'),
            if (playlist.isFollowed) HMenuItem('unfollow', Ic.remove_circle_outline, 'Убрать из моих плейлистов'),
          ]);
      if (!mounted || v == null) return;
      switch (v) {
        case 'bg':
          pickBackground();
        case 'share':
          _share(context, playlist, all);
        case 'edit':
          _edit(context, playlist);
        case 'sync':
          _sourceDialog(context, playlist);
        case 'unfollow':
          final ok = await AppActions.confirm(context,
              title: 'Убрать плейлист?',
              body: '«${playlist.name}» пропадёт из твоих плейлистов.',
              action: 'Убрать');
          if (ok && context.mounted) {
            Navigator.of(context).pop();
            store.deletePlaylist(playlist.id);
          }
      }
    }

    // ---------- Телефон (Моно/Резкий): шапка как в Spotify ----------
    Widget phoneHeader(Color c) {
      final fill = Colors.white.withValues(alpha: 0.16);
      final r = BorderRadius.circular(style.sharp ? 0 : 6);
      return Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [c, c.withValues(alpha: 0.45), Colors.transparent],
            stops: const [0, 0.6, 1],
          ),
        ),
        padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + 8, 16, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Круглая «назад».
          GestureDetector(
            onTap: () => Navigator.of(context).maybePop(),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
              child: Icon(Ic.arrow_back_ios_new_rounded, size: 20, color: Colors.white),
            ),
          ),
          const SizedBox(height: 18),
          Row(children: [
            Expanded(
              child: Container(
                height: 40,
                decoration: BoxDecoration(color: fill, borderRadius: r),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(children: [
                  Icon(Ic.search, size: 20, color: Colors.white),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: _searchKey,
                      strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
                      onChanged: (v) => setState(() => _q = v.trim()),
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                        hintText: playlist == null ? 'Поиск по любимым трекам' : 'Поиск в плейлисте',
                        hintStyle: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: pickSort,
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: fill, borderRadius: r),
                child: const Text('Сортировка',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
          const SizedBox(height: 28),
          Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: style.display(30)),
          const SizedBox(height: 4),
          Text(
            playlist == null || playlist.owner == null
                ? tracksWord(all.length)
                : '$owner · ${tracksWord(all.length)}',
            style: const TextStyle(fontSize: 14, color: Color(0xFFBDBDBD)),
          ),
          const SizedBox(height: 6),
          Row(children: [
            download,
            IconButton(
                tooltip: playlist == null ? 'Фон шапки' : 'Ещё',
                onPressed: moreActions,
                icon: Icon(Ic.more_horiz, size: 26, color: const Color(0xFFBDBDBD)),
              ),
            const Spacer(),
            IconButton(
              tooltip: shuffleBtn.tooltip,
              onPressed: shuffleBtn.onPressed,
              icon: ShuffleIcon(
                  on: mine && player.shuffle, smart: mine && player.smartShuffle, size: 28),
            ),
            const SizedBox(width: 10),
            playButton,
          ]),
        ]),
      );
    }

    // Шапка таблицы (# · название · альбом · время) — на компьютере в Моно/Резком.
    final columns = wide && !style.glass && tracks.isNotEmpty
        ? Padding(
            padding: const EdgeInsets.fromLTRB(28, 0, 28, 8),
            child: Container(
              padding: const EdgeInsets.only(bottom: 10),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Color(0xFF1F1F1F))),
              ),
              child: const DefaultTextStyle(
                style: TextStyle(
                    color: Color(0xFF737373),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.4),
                child: Row(children: [
                  SizedBox(width: 40, child: Text('#')),
                  Expanded(flex: 10, child: Text('НАЗВАНИЕ')),
                  SizedBox(width: 16),
                  Expanded(flex: 8, child: Text('АЛЬБОМ')),
                  SizedBox(width: 132, child: Text('ВРЕМЯ', textAlign: TextAlign.center)),
                ]),
              ),
            ),
          )
        : const SizedBox.shrink();

    // Фон шапки: мягкий градиент сверху, как в макете.
    final top = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final headerAll = Container(
      padding: EdgeInsets.only(top: top),
      decoration: style.glass
          ? null
          : BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  style.mono
                      ? const Color(0xFF2A2A2A)
                      : scheme.primary.withValues(alpha: 0.22),
                  Colors.transparent,
                ],
              ),
            ),
      child: Column(children: [
        header,
        actions,
        if (genreList.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: genreChips(EdgeInsets.symmetric(horizontal: wide ? 32 : 20)),
          ),
        columns,
      ]),
    );

    // Плейлист связан с оригиналом: треки, добавленные вручную, помечаем —
    // синхронизация их не трогает.
    final fromSource = playlist != null && playlist.isLinked
        ? (playlist.sourceKeys?.values.toSet() ?? const <String>{})
        : null;
    bool ownTrack(Track t) => fromSource != null && !fromSource.contains(t.id);

    Widget tile(int i) => TrackTile(
          key: ValueKey(tracks[i].id),
          track: tracks[i],
          number: wide ? i + 1 : null,
          trailingAction: ownTrack(tracks[i])
              ? Tooltip(
                  message: 'Добавлен вами — при обновлении из оригинала останется',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Ic.person_outline,
                        size: 16, color: scheme.onSurface.withValues(alpha: 0.45)),
                  ),
                )
              : null,
          inFavorites: playlist == null,
          onTap: () => player.playTracks(tracks, start: i),
          // Телефон: смахнул влево — трек уходит из любимых (внизу «Вернуть»).
          onSwipeRemove: playlist == null ? () => store.unlike(tracks[i]) : null,
          // В «Любимых треках» «убрать» снимает ♥ — трек остаётся в медиатеке.
          onRemoveFromPlaylist: playlist == null
              ? () => store.toggleFavorite(tracks[i].id)
              : playlist.isFollowed
                  ? null
                  : () => store.removeFromPlaylist(playlist.id, tracks[i].id),
        );

    final empty = Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        playlist == null
            ? 'Добавь трек в любимые — он появится здесь'
            : 'Добавляй треки через меню трека → «Добавить в плейлист»',
        textAlign: TextAlign.center,
        style: const TextStyle(color: HutredTheme.muted),
      ),
    );

    final spotifyPhone = !wide && !style.glass;
    final Widget top0 = !spotifyPhone
        ? headerAll
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            () {
              final bg = settings.headerBg(playlistId) ?? (playlist == null ? '#4553D6' : 'cover');
              if (bg.startsWith('#') && bg.length == 7) {
                return phoneHeader(Color(int.parse('FF${bg.substring(1)}', radix: 16)));
              }
              return null;
            }() ?? Builder(builder: (context) {
                    final withArt = all.where((t) => t.artworkUrl != null);
                    if (withArt.isEmpty) return phoneHeader(const Color(0xFF3A3A3A));
                    return CoverColorBuilder(
                      track: withArt.first,
                      builder: (context, c) {
                        final h = HSLColor.fromColor(c);
                        return phoneHeader(h
                            .withLightness(h.lightness.clamp(0.22, 0.42).toDouble())
                            .toColor());
                      },
                    );
                  }),
            if (genreList.isNotEmpty) ...[
              const SizedBox(height: 4),
              genreChips(const EdgeInsets.symmetric(horizontal: 16)),
              const SizedBox(height: 12),
            ],
            if (playlist == null || !playlist.isFollowed)
              InkWell(
                onTap: () => AppActions.showAddSheet(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Row(children: [
                    Container(
                      width: 56,
                      height: 56,
                      color: const Color(0xFF2A2A2A),
                      child: Icon(Ic.add, size: 30, color: const Color(0xFFBDBDBD)),
                    ),
                    const SizedBox(width: 16),
                    const Text('Добавить треки', style: TextStyle(fontSize: 16)),
                  ]),
                ),
              ),
          ]);
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: spotifyPhone ? null : AppBar(backgroundColor: Colors.transparent),
      body: playlist == null || playlist.isFollowed || tracks.isEmpty || filtered
          ? ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                top0,
                if (all.isEmpty) empty,
                for (var i = 0; i < tracks.length; i++) tile(i),
              ],
            )
          : ReorderableListView.builder(
              padding: const EdgeInsets.only(bottom: 96),
              header: top0,
              itemCount: tracks.length,
              onReorder: (o, n) => store.reorderPlaylist(playlist.id, o, n),
              itemBuilder: (_, i) => tile(i),
            ),
    );
  }
}

class _EditResult {
  _EditResult({
    this.name,
    this.description,
    this.pickedCover,
    this.removeCover = false,
    this.delete = false,
  });
  final String? name;
  final String? description;
  final String? pickedCover;
  final bool removeCover;
  final bool delete;
}

/// Изменить плейлист: обложка, название, описание (и удалить — внизу).
class _EditPlaylistDialog extends StatefulWidget {
  const _EditPlaylistDialog({required this.playlist});
  final Playlist playlist;

  @override
  State<_EditPlaylistDialog> createState() => _EditPlaylistDialogState();
}

class _EditPlaylistDialogState extends State<_EditPlaylistDialog> {
  late final _name = TextEditingController(text: widget.playlist.name);
  late final _desc = TextEditingController(text: widget.playlist.description);
  String? _picked;
  bool _remove = false;

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = res?.files.single.path;
    if (path != null) {
      setState(() {
        _picked = path;
        _remove = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.read<LibraryStore>();
    final current = _remove ? null : (_picked ?? widget.playlist.cover);
    return AlertDialog(
      title: const Text('Сведения о плейлисте'),
      content: SizedBox(
        width: 460,
        child: Flex(
          // На телефоне обложка над полями, на компьютере — слева.
          direction: MediaQuery.sizeOf(context).width < 560 ? Axis.vertical : Axis.horizontal,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              // Без этого колонка тянется на всю высоту экрана.
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _pick,
                  child: PlaylistCollage(
                    tracks: store.tracksOf(widget.playlist),
                    cover: current,
                    size: 140,
                  ),
                ),
                const SizedBox(height: 6),
                TextButton(onPressed: _pick, child: const Text('Выбрать обложку')),
                if (current != null)
                  TextButton(
                    onPressed: () => setState(() {
                      _picked = null;
                      _remove = true;
                    }),
                    child: const Text('Убрать'),
                  ),
              ],
            ),
            const SizedBox(width: 16, height: 8),
            Flexible(
              fit: FlexFit.loose,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    // Ровная строка: буквы не прыгают при наборе.
                    strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
                    controller: _name,
                    decoration: const InputDecoration(labelText: 'Название'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    // Ровная строка: буквы не прыгают при наборе.
                    strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
                    controller: _desc,
                    minLines: 3,
                    maxLines: 5,
                    decoration: const InputDecoration(labelText: 'Описание'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          onPressed: () => Navigator.pop(context, _EditResult(delete: true)),
          child: const Text('Удалить плейлист'),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Отмена')),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                _EditResult(
                  name: _name.text,
                  description: _desc.text,
                  pickedCover: _picked,
                  removeCover: _remove,
                ),
              ),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ],
    );
  }
}
