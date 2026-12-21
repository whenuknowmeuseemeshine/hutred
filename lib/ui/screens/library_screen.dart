import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../services/import_service.dart';
import '../../services/account_service.dart';
import '../../services/library_store.dart';
import '../../services/settings_store.dart';
import '../spotify_check.dart';
import '../../services/offline_service.dart';
import '../../services/player_service.dart';
import '../actions.dart';
import '../theme.dart';
import '../widgets/account_button.dart';
import '../widgets/controls.dart';
import '../widgets/favorites_card.dart';
import '../widgets/filter_field.dart';
import '../widgets/logo.dart';
import '../widgets/track_tile.dart';
import '../icons.dart';
import '../widgets/style_bits.dart';
import '../../models/playlist.dart';
import 'playlists_screen.dart';
import 'artist_screen.dart';
import 'releases_screen.dart';
import '../widgets/artwork.dart';
import '../widgets/settings_kit.dart';
import '../widgets/h_controls.dart';

enum _Sort { recent, title, artist }

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

enum _Tab { tracks, playlists, artists, albums, downloaded }

/// Что показать в «Скачанных»: всё, отдельные треки или скачанные плейлисты.
enum _Dl { all, tracks, playlists }

class _LibraryScreenState extends State<LibraryScreen> {
  _Sort _sort = _Sort.recent;
  TrackSource? _source;
  String _q = '';
  _Tab _tab = _Tab.tracks;
  _Dl _dl = _Dl.all;

  /// Телефон, как в Spotify: по умолчанию — подборки (любимые, плейлисты,
  /// исполнители, альбомы), а все треки — по чипу «Треки».
  bool _phoneAll = true;

  /// Телефон: подборки плиткой вместо списка.
  bool _phoneGrid = false;

  /// Телефон: открыта строка поиска.
  bool _searchOpen = false;

  /// Режим выбора: id выбранных треков (null — режим выключен).
  Set<String>? _sel;

  /// Пробить выбранные треки по Spotify и подставить их сведения.
  Future<void> _spotifyFix(List<Track> picked) async {
    final check = context.read<SpotifyCheck>();
    final messenger = ScaffoldMessenger.of(context);
    final progress = ValueNotifier<String>('Сверяю со Spotify…');
    messenger.showSnackBar(SnackBar(
      duration: const Duration(minutes: 30),
      content: ValueListenableBuilder<String>(
        valueListenable: progress,
        builder: (_, v, __) => Text(v),
      ),
    ));
    final n = await check.applyAll(
        picked, (d, t) => progress.value = 'Сверяю со Spotify… $d из $t');
    messenger.hideCurrentSnackBar();
    if (!mounted) return;
    AppActions.toast(
        context,
        n == 0
            ? 'В Spotify ничего не нашлось'
            : 'Обновлены сведения: ${tracksWord(n)} из ${picked.length}. '
                'Тексты для них найдутся заново при включении.');
    setState(() => _sel = null);
  }

  void _toggle(String id) => setState(() {
        if (!_sel!.remove(id)) _sel!.add(id);
      });

  /// Шапка в режиме выбора: сколько выбрано и что с ними сделать.
  AppBar _selectionBar(List<Track> visible, LibraryStore store, OfflineService offline) {
    final picked = visible.where((t) => _sel!.contains(t.id)).toList();
    final all = picked.length == visible.length && visible.isNotEmpty;
    final allFav = picked.isNotEmpty && picked.every((t) => t.favorite);
    final none = picked.isEmpty;
    final actions = <IconButton>[
      IconButton(
        tooltip: all ? 'Снять выбор со всех' : 'Выбрать все',
        onPressed: () => setState(() {
          if (all) {
            _sel!.clear();
          } else {
            _sel!.addAll(visible.map((t) => t.id));
          }
        }),
        icon: Icon(all ? Ic.deselect : Ic.select_all),
      ),
      IconButton(
        tooltip: allFav ? 'Убрать из любимых' : 'В любимые',
        onPressed: none
            ? null
            : () {
                store.setFavorite(picked.map((t) => t.id), !allFav);
                AppActions.toast(context,
                    allFav ? 'Убрано из любимых' : 'В любимых: ${tracksWord(picked.length)}');
              },
        icon: Icon(allFav ? Ic.favorite : Ic.favorite_border),
      ),
      if (context.read<SettingsStore>().hasSpotifyKeys)
        IconButton(
          tooltip: 'Сведения из Spotify: точные название, исполнитель, альбом и обложка',
          onPressed: none ? null : () => _spotifyFix(picked),
          icon: Icon(Ic.graphic_eq),
        ),
      IconButton(
        tooltip: 'Добавить в плейлист',
        onPressed: none ? null : () => AppActions.addManyToPlaylistDialog(context, picked),
        icon: Icon(Ic.playlist_add),
      ),
      IconButton(
        tooltip: 'Скачать',
        onPressed: none
            ? null
            : () {
                offline.downloadAll(picked);
                AppActions.toast(context, 'Скачиваю: ${tracksWord(picked.length)}');
              },
        icon: Icon(Ic.download_outlined),
      ),
      IconButton(
        tooltip: 'Удалить из медиатеки',
        onPressed: none
            ? null
            : () async {
                final ok = await AppActions.confirm(context,
                    title: 'Удалить ${tracksWord(picked.length)}?',
                    body: 'Они пропадут из медиатеки и всех плейлистов. '
                        'Файлы на диске останутся.');
                if (!ok) return;
                store.removeTracks(picked.map((t) => t.id));
                setState(() => _sel = null);
              },
        icon: Icon(Ic.delete_outline),
      ),
    ];
    return AppBar(
      leading: IconButton(
        tooltip: 'Отменить выбор',
        onPressed: () => setState(() => _sel = null),
        icon: Icon(Ic.close),
      ),
      title: Text(none ? 'Выбери треки' : 'Выбрано: ${picked.length}',
          maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        if (MediaQuery.sizeOf(context).width < 520) ...[
          actions.first,
          PopupMenuButton<VoidCallback>(
            tooltip: 'Действия с выбранными треками',
            onSelected: (run) => run(),
            itemBuilder: (_) => [
              for (final action in actions.skip(1))
                PopupMenuItem(
                  value: action.onPressed,
                  enabled: action.onPressed != null,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: action.icon,
                    title: Text(action.tooltip!),
                  ),
                ),
            ],
          ),
        ] else ...actions,
        const SizedBox(width: 8),
      ],
    );
  }

  static final _sortLabels = {
    _Sort.recent: ('Недавно добавленные', Ic.schedule),
    _Sort.title: ('По названию', Ic.sort_by_alpha),
    _Sort.artist: ('По исполнителю', Ic.person_outline),
  };

  /// Пункт меню в том же стиле, что и меню трека: значок + текст + галочка.
  PopupMenuItem<T> _item<T>(T value, IconData icon, String text, bool selected) =>
      PopupMenuItem<T>(
        value: value,
        height: 40,
        child: Row(
          children: [
            Icon(icon, size: 18, color: Colors.white70),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
            if (selected)
              Icon(Ic.check, size: 18, color: Theme.of(context).colorScheme.primary),
          ],
        ),
      );

  /// Кнопка-«выпадашка»: подпись текущего выбора и стрелка вниз.
  Widget _dropdown<T>({
    required IconData icon,
    required String label,
    required List<PopupMenuEntry<T>> Function() items,
    required ValueChanged<T> onSelected,
    required String tooltip,
  }) {
    return PopupMenuButton<T>(
      tooltip: tooltip,
      onSelected: onSelected,
      itemBuilder: (_) => items(),
      // Меню открывается под кнопкой и такое же скруглённое.
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      constraints: const BoxConstraints(minWidth: 220),
      // Подсветка при наведении — по форме кнопки, а не квадратом.
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16),
            const SizedBox(width: 8),
            Flexible(
              child: Text(label,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 4),
            Icon(Ic.expand_more, size: 18),
          ],
        ),
      ),
    );
  }

  /// Медиатека = любимые треки (как в Spotify).
  /// Смахнул трек вправо — он уходит из медиатеки (внизу «Вернуть»).
  /// Только во вкладке треков: в «Скачанных» строка после этого осталась бы.
  VoidCallback? _swipeRemove(Track t) => _tab == _Tab.tracks
      ? () => context.read<LibraryStore>().unlike(t)
      : null;

  List<Track> _visible(LibraryStore store, OfflineService offline) {
    // «Скачанные» — все скачанные треки, даже те, что только в плейлистах.
    final base = _tab == _Tab.downloaded ? store.tracks : store.favorites;
    // «Треки» в скачанных — скачанные по одному, не в составе плейлиста.
    final inPlaylists = _tab == _Tab.downloaded && _dl == _Dl.tracks
        ? offline.playlistTrackKeys
        : const <String>{};
    var list = base.where((t) {
      if (_tab == _Tab.downloaded && !offline.isDownloaded(t)) return false;
      if (inPlaylists.contains(OfflineService.keyOf(t))) return false;
      if (_source != null && t.source != _source) return false;
      if (_q.isNotEmpty && !trackMatches(t, _q)) return false;
      return true;
    }).toList();
    switch (_sort) {
      case _Sort.recent:
        list.sort((a, b) => b.addedAt.compareTo(a.addedAt));
      case _Sort.title:
        list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      case _Sort.artist:
        list.sort((a, b) {
          final c = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
          return c != 0 ? c : a.album.compareTo(b.album);
        });
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final player = context.watch<PlayerService>();
    final offline = context.watch<OfflineService>();
    final favs = store.favorites;
    final tracks = _visible(store, offline);
    final st = HutredStyle.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 800;
    final pad = stylePagePadding(context);
    final downloaded = favs.where(offline.isDownloaded).length;
    final dur = totalDuration(favs);
    final sources = TrackSource.values.where((src) => favs.any((t) => t.source == src)).toList();
    final artists = _groupArtists(favs);
    final albums = _groupAlbums(favs);

    // ---------- Шапка ----------
    final header = Padding(
      padding: EdgeInsets.fromLTRB(
          pad.left, MediaQuery.paddingOf(context).top + pad.top, pad.right, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!wide) ...[
            const HutredLogo(size: 34),
            const SizedBox(width: 12),
          ],
          Expanded(
            flex: 3,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(st.sharp ? 'МЕДИАТЕКА' : 'Медиатека', style: st.display(wide ? 46 : 28)),
              ),
              if (wide) ...[
                const SizedBox(height: 4),
                Text(
                  [tracksWord(favs.length), if (dur.isNotEmpty) dur, if (downloaded > 0) '$downloaded скачано']
                      .join(' · '),
                  style: st.sharp
                      ? st.caption(color: HutredTheme.muted)
                      : const TextStyle(color: HutredTheme.muted, fontSize: 13),
                ),
              ],
            ]),
          ),
          if (!wide) const AccountButton(),
          if (wide) const ReleasesBell(),
          if (wide && (_tab == _Tab.tracks || _tab == _Tab.downloaded))
            Expanded(
              flex: 2,
              child: Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterField(
                    width: 260,
                    hint: 'Найти в медиатеке',
                    onChanged: (v) => setState(() => _q = v.trim()),
                  ),
                ),
              ),
            ),
          if (favs.isNotEmpty && (_tab == _Tab.tracks || _tab == _Tab.downloaded))
            IconButton(
              tooltip: 'Выбрать несколько',
              onPressed: () => setState(() => _sel = {}),
              icon: Icon(Ic.checklist_rtl, size: 20),
            ),
          const SizedBox(width: 4),
          StyleButton(
            label: _tab == _Tab.playlists ? 'Новый плейлист' : 'Добавить',
            icon: Ic.add,
            primary: _tab == _Tab.playlists,
            onPressed: () => _tab == _Tab.playlists
                ? _newPlaylist(context, store)
                : AppActions.showAddSheet(context),
          ),
        ],
      ),
    );

    // ---------- Вкладки ----------
    final tabs = Padding(
      padding: EdgeInsets.fromLTRB(pad.left, 0, pad.right, 18),
      child: _LibTabs(
        selected: _tab,
        onSelect: (t) => setState(() {
          _tab = t;
          _sel = null;
        }),
        counts: {
          _Tab.tracks: favs.length,
          _Tab.playlists: store.playlists.length,
          _Tab.artists: artists.length,
          _Tab.albums: albums.length,
          _Tab.downloaded: downloaded,
        },
      ),
    );

    final listTab = _tab == _Tab.tracks || _tab == _Tab.downloaded;

    // ---------- Верх вкладки «Треки»: любимые и «часто слушаешь» ----------
    Widget? hero;
    if (_tab == _Tab.tracks && _q.isEmpty && _source == null && _sel == null) {
      // «Недавно играли»: последние включённые треки; пока их нет — что слушаешь чаще.
      var often = player.recent.take(6).toList();
      var oftenTitle = 'Недавно играли';
      if (often.length < 2) {
        final top = List.of(favs)..sort((a, b) => b.plays.compareTo(a.plays));
        often = top.where((t) => t.plays > 0).take(6).toList();
        oftenTitle = 'Часто слушаешь';
      }
      final card = FavoritesCard(
        favorites: favs,
        subtitle: '${tracksWord(favs.length)}${dur.isEmpty ? '' : ' · $dur'}',
        height: wide ? 220 : 196,
        onOpen: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const PlaylistDetailScreen(playlistId: null))),
      );
      hero = Padding(
        padding: EdgeInsets.fromLTRB(pad.left, 0, pad.right, 22),
        child: LayoutBuilder(builder: (context, box) => wide &&
                box.maxWidth >= 760 && often.isNotEmpty
            ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 520, child: card),
                const SizedBox(width: 20),
                Expanded(child: _Often(title: oftenTitle, tracks: often, all: favs)),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                card,
                if (often.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _Often(title: oftenTitle, tracks: often, all: favs, strip: true),
                ],
              ])),
      );
    }

    // ---------- Заголовок списка ----------
    final listHead = Padding(
      padding: EdgeInsets.fromLTRB(pad.left, 0, pad.right - 8, 8),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          Text(
            _tab == _Tab.downloaded
                ? (st.sharp ? 'СКАЧАННЫЕ' : 'Скачанные')
                : (st.sharp ? 'ВСЕ ТРЕКИ' : 'Все треки'),
            style: st.display(20),
          ),
          Text(tracksWord(tracks.length),
              style: const TextStyle(color: HutredTheme.muted, fontSize: 13)),
          const SizedBox(width: 8),
          _dropdown<_Sort>(
            tooltip: 'Сортировка',
            icon: _sortLabels[_sort]!.$2,
            label: _sortLabels[_sort]!.$1,
            onSelected: (v) => setState(() => _sort = v),
            items: () => [
              for (final e in _sortLabels.entries)
                _item(e.key, e.value.$2, e.value.$1, _sort == e.key),
            ],
          ),
          if (sources.length > 1)
            _dropdown<int>(
              tooltip: 'Откуда трек',
              icon: Ic.library_music_outlined,
              label: _source == null ? 'Все источники' : sourceLabel(_source!),
              onSelected: (v) => setState(() => _source = v < 0 ? null : TrackSource.values[v]),
              items: () => [
                _item(-1, Ic.library_music_outlined, 'Все источники', _source == null),
                for (final src in sources)
                  _item(src.index, Ic.library_music_outlined, sourceLabel(src), _source == src),
              ],
            ),
          if (!wide)
            SizedBox(
              width: 200,
              child: FilterField(hint: 'Найти', onChanged: (v) => setState(() => _q = v.trim())),
            ),
        ],
      ),
    );
    final listActions = Padding(
      padding: EdgeInsets.fromLTRB(pad.left, 0, pad.right - 8, 6),
      child: Row(children: [
        const Spacer(),
        Builder(builder: (context) {
          final pinned = offline.isPinned(null);
          return IconButton(
            tooltip: pinned
                ? 'Медиатека скачана — нажми, чтобы удалить загрузки'
                : 'Скачать всю медиатеку (новые лайки тоже скачаются)',
            onPressed: favs.isEmpty && !pinned
                ? null
                : () {
                    offline.pin(null, !pinned);
                    AppActions.toast(context,
                        pinned ? 'Загрузки удалены' : 'Скачиваю: ${tracksWord(favs.length)}');
                  },
            icon: Icon(
              pinned ? Ic.arrow_circle_down_rounded : Ic.arrow_circle_down_outlined,
              color: pinned ? Theme.of(context).colorScheme.primary : Colors.white70,
            ),
          );
        }),
        IconButton(
          tooltip: !player.shuffle
              ? 'Перемешивание выключено'
              : (player.smartShuffle ? 'Перемешивание с рекомендациями' : 'Перемешивание включено'),
          onPressed: () => player.shuffleList(tracks),
          icon: ShuffleIcon(on: player.shuffle, smart: player.smartShuffle, size: 24),
        ),
        const SizedBox(width: 6),
        _PlayButton(
          playing: player.playing && player.isFrom(tracks),
          onPressed: tracks.isEmpty ? null : () => player.playOrToggle(tracks, all: true),
        ),
      ]),
    );

    Widget gridOf(List<Widget> items, double maxW) => Padding(
          padding: EdgeInsets.fromLTRB(pad.left, 0, pad.right, 120),
          child: LayoutBuilder(builder: (context, box) {
            const gap = 18.0;
            final cols = max(2, ((box.maxWidth + gap) / (maxW + gap)).floor());
            final w = (box.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(spacing: gap, runSpacing: 22, children: [
              for (final it in items) SizedBox(width: w, child: it),
            ]);
          }),
        );

    final List<Widget> slivers;
    if (!wide && _sel == null && !(favs.isEmpty && store.playlists.isEmpty)) {
      slivers = _phoneSlivers(context,
          store: store,
          player: player,
          offline: offline,
          favs: favs,
          tracks: tracks,
          artists: artists,
          albums: albums,
          sources: sources,
          gridOf: gridOf);
    } else if (favs.isEmpty && store.playlists.isEmpty) {
      slivers = [
        SliverToBoxAdapter(child: header),
        const SliverFillRemaining(hasScrollBody: false, child: _EmptyLibrary()),
      ];
    } else if (listTab) {
      slivers = [
        if (_sel == null) SliverToBoxAdapter(child: header),
        if (_sel == null) SliverToBoxAdapter(child: tabs),
        if (hero != null) SliverToBoxAdapter(child: hero),
        if (_tab == _Tab.downloaded) SliverToBoxAdapter(child: _dlSwitch(pad)),
        if (_tab == _Tab.downloaded && _dl == _Dl.playlists)
          ..._dlPlaylists(context, store, offline)
        else ...[
        SliverToBoxAdapter(child: listHead),
        SliverToBoxAdapter(child: listActions),
        if (tracks.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(_tab == _Tab.downloaded ? 'Скачанных треков пока нет' : 'Ничего не нашлось',
                  style: const TextStyle(color: HutredTheme.muted)),
            ),
          )
        else
          SliverList.builder(
            itemCount: tracks.length,
            itemBuilder: (context, i) => _sel == null
                ? TrackTile(
                    key: ValueKey(tracks[i].id),
                    track: tracks[i],
                    number: i + 1,
                    onTap: () => player.playTracks(tracks, start: i),
                    onSwipeRemove: _swipeRemove(tracks[i]),
                  )
                : Row(
                    key: ValueKey('sel${tracks[i].id}'),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Checkbox(
                          value: _sel!.contains(tracks[i].id),
                          onChanged: (_) => _toggle(tracks[i].id),
                        ),
                      ),
                      Expanded(
                        child: TrackTile(track: tracks[i], onTap: () => _toggle(tracks[i].id)),
                      ),
                    ],
                  ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ],
      ];
    } else if (_tab == _Tab.playlists) {
      slivers = [
        SliverToBoxAdapter(child: header),
        SliverToBoxAdapter(child: tabs),
        SliverToBoxAdapter(
          child: gridOf([
            _NewPlaylistTile(onTap: () => _newPlaylist(context, store)),
            _DownloadedTile(tracks: store.tracks.where(offline.isDownloaded).toList()),
            for (final p in store.playlists) _PlaylistTile(playlist: p),
          ], 220),
        ),
      ];
    } else if (_tab == _Tab.artists) {
      slivers = [
        SliverToBoxAdapter(child: header),
        SliverToBoxAdapter(child: tabs),
        SliverToBoxAdapter(
          child: gridOf([
            for (final a in artists)
              _CircleTile(
                track: a.cover,
                title: a.name,
                subtitle: tracksWord(a.count),
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => ArtistScreen(name: a.name))),
              ),
          ], 170),
        ),
      ];
    } else {
      slivers = [
        SliverToBoxAdapter(child: header),
        SliverToBoxAdapter(child: tabs),
        SliverToBoxAdapter(
          child: gridOf([
            for (final al in albums)
              _AlbumTile(
                title: al.title,
                artist: al.artist,
                tracks: al.tracks,
              ),
          ], 200),
        ),
      ];
    }

    return Scaffold(
      backgroundColor: HutredTheme.desktop ? null : Theme.of(context).canvasColor,
      appBar: _sel != null ? _selectionBar(tracks, store, offline) : null,
      // Потянуть вниз в самом верху — забрать изменения с других устройств.
      body: RefreshIndicator(
        onRefresh: () async {
          final acc = context.read<AccountService>();
          if (!acc.signedIn) return;
          await acc.syncNow();
          if (context.mounted && acc.syncError != null) AppActions.toast(context, acc.syncError!);
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: slivers,
        ),
      ),
    );
  }

  /// Медиатека на телефоне: одна строка шапки, чипы-фильтры, тонкая строка
  /// сортировки и сразу список. «Любимые» и «Скачанные» — плейлистами.
  List<Widget> _phoneSlivers(
    BuildContext context, {
    required LibraryStore store,
    required PlayerService player,
    required OfflineService offline,
    required List<Track> favs,
    required List<Track> tracks,
    required List<({String name, int count, Track cover})> artists,
    required List<({String title, String artist, List<Track> tracks})> albums,
    required List<TrackSource> sources,
    required Widget Function(List<Widget>, double) gridOf,
  }) {
    final st = HutredStyle.of(context);
    final k = Sk.of(context);
    final compactOnScroll = !HutredTheme.desktop;
    final topInset = MediaQuery.paddingOf(context).top;
    final downloadedTracks = store.tracks.where(offline.isDownloaded).toList();

    Widget header({required bool compact, required bool inset, bool showTitle = true}) => Padding(
      padding: EdgeInsets.fromLTRB(12, inset ? topInset + 8 : 0, 4, 0),
      child: Row(children: [
        const AccountButton(),
        const SizedBox(width: 6),
        if (showTitle)
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                st.sharp ? 'МЕДИАТЕКА' : 'Медиатека',
                maxLines: 1,
                style: st.display(compact ? 18 : (st.glass ? 24 : 30)),
              ),
            ),
          ),
        if (!showTitle) const Spacer(),
        const ReleasesBell(),
        IconButton(
          tooltip: _searchOpen ? 'Закрыть поиск' : 'Найти в медиатеке',
          onPressed: () => setState(() {
            _searchOpen = !_searchOpen;
            if (!_searchOpen) _q = '';
          }),
          icon: Icon(_searchOpen ? Ic.close : Ic.search),
        ),
        IconButton(
          tooltip: _tab == _Tab.playlists ? 'Новый плейлист' : 'Добавить',
          onPressed: () => _tab == _Tab.playlists
              ? _newPlaylist(context, store)
              : AppActions.showAddSheet(context),
          icon: Icon(Ic.add, size: 26),
        ),
      ]),
    );

    final search = !_searchOpen
        ? null
        : Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: FilterField(
                hint: 'Найти в медиатеке', onChanged: (v) => setState(() => _q = v.trim())),
          );

    const chipTabs = [_Tab.tracks, _Tab.playlists, _Tab.artists, _Tab.albums, _Tab.downloaded];
    final counts = {
      _Tab.tracks: store.tracks.length,
      _Tab.playlists: store.playlists.length + 2,
      _Tab.artists: artists.length,
      _Tab.albums: albums.length,
      _Tab.downloaded: downloadedTracks.length,
    };
    final chips = SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: chipTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final t = chipTabs[i];
          final on = t == _Tab.tracks ? (_tab == _Tab.tracks && !_phoneAll) : _tab == t;
          final label = _LibTabs._labels[t]!;
          return Material(
            color: on ? k.btn : k.chip,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(k.sharp ? 0 : 17),
              side: k.sharp && !on ? BorderSide(color: k.ghost) : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => setState(() {
                if (on) {
                  _tab = _Tab.tracks;
                  _phoneAll = true;
                } else {
                  _tab = t;
                  _phoneAll = false;
                }
                _sel = null;
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (on) ...[
                    Icon(Ic.close, size: 14, color: k.btnFg),
                    const SizedBox(width: 6),
                  ],
                  Text(k.sharp ? label.toUpperCase() : label,
                      style: (k.sharp ? st.caption(size: 12) : const TextStyle(fontSize: 13))
                          .copyWith(
                              fontWeight: FontWeight.w600, color: on ? k.btnFg : k.text)),
                  const SizedBox(width: 6),
                  Text('${counts[t]}',
                      style: TextStyle(
                          fontSize: 12,
                          color: (on ? k.btnFg : k.text).withValues(alpha: 0.6))),
                ]),
              ),
            ),
          );
        },
      ),
    );

    List<Widget> top([Widget? extra]) {
      // В «Скачанных» над сортировкой ещё переключатель видов.
      final extraHeight = _tab == _Tab.downloaded ? 100.0 : 50.0;
      if (compactOnScroll) {
        final background = Theme.of(context).canvasColor;
        final wallpaper = context.watch<SettingsStore>().waveBackground;
        return [
          SliverPersistentHeader(
            pinned: true,
            delegate: _PhoneLibraryHeader(
              topInset: topInset,
              background: background,
              glass: st.glass,
              wallpaper: _searchOpen ? null : wallpaper,
              searchOpen: _searchOpen,
              controlsHeight: (search == null ? 0.0 : 50.0) +
                  (extra == null ? 0.0 : extraHeight),
              controls: Column(
                children: [
                  if (search != null) search,
                  if (extra != null) SizedBox(height: extraHeight, child: extra),
                ],
              ),
              compact: header(compact: true, inset: false),
              expanded: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header(compact: false, inset: false, showTitle: false),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SizedBox(
                      height: 44,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(st.sharp ? 'МЕДИАТЕКА' : 'Медиатека',
                            style: st.display(33)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  chips,
                ],
              ),
            ),
          ),
        ];
      }
      final bar = Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: header(compact: false, inset: true),
        ),
        if (search != null) search,
        chips,
        const SizedBox(height: 12),
        if (extra != null) extra,
      ]);
      // Со своей картинкой фона страница прозрачная — тогда шапку не
      // заливаем цветом страницы (иначе сквозь неё видно треки), а
      // размываем, как в стеклянном стиле.
      final pageBg = Theme.of(context).scaffoldBackgroundColor;
      // Размытие под шапкой — только у «Стекла»: в «Моно» оно размывало
      // живой фон и на части устройств рисовалось летающими квадратами.
      final blurred = k.glass;
      final solid = pageBg.a < 0.9 ? const Color(0xF2000000) : pageBg;
      return [
        PinnedHeaderSliver(
          child: blurred
              ? ClipRect(
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                    child: ColoredBox(
                        color: k.glass ? const Color(0x8C071C22) : const Color(0xB3000000),
                        child: bar),
                  ),
                )
              : ColoredBox(color: solid, child: bar),
        ),
      ];
    }

    // ---------- Подборки, как в Spotify ----------
    if (_tab == _Tab.tracks && _phoneAll) {
      final q = _q.toLowerCase();
      bool hit(String s) => q.isEmpty || s.toLowerCase().contains(q);
      final items = <_LibItem>[
        if (hit('Любимые треки'))
          _LibItem(
            art: (_) => _SquareIcon(icon: Ic.favorite, filled: true),
            title: 'Любимые треки',
            subtitle: 'Плейлист · ${tracksWord(favs.length)}',
            pinned: true,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const PlaylistDetailScreen(playlistId: null))),
          ),
        if (hit('Все треки'))
          _LibItem(
            art: (_) => _SquareIcon(icon: Ic.library_music_outlined),
            title: 'Все треки',
            subtitle: 'Медиатека · ${tracksWord(store.tracks.length)}',
            onTap: () => setState(() => _phoneAll = false),
          ),
        if (downloadedTracks.isNotEmpty && hit('Скачанные'))
          _LibItem(
            art: (_) => _SquareIcon(icon: Ic.download_outlined),
            title: 'Скачанные',
            subtitle: 'Без интернета · ${tracksWord(downloadedTracks.length)}',
            onTap: () => setState(() {
              _tab = _Tab.downloaded;
              _phoneAll = false;
            }),
          ),
        for (final p in store.playlists)
          if (hit(p.name))
            _LibItem(
              art: (size) => PlaylistCollage(tracks: store.tracksOf(p), cover: p.cover, size: size),
              title: p.name,
              subtitle: 'Плейлист · ${tracksWord(p.trackIds.length)}',
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => PlaylistDetailScreen(playlistId: p.id))),
            ),
        // Исполнители и альбомы, которых у тебя много, — как подписки в Spotify.
        for (final a in artists.where((a) => a.count >= 5))
          if (hit(a.name))
            _LibItem(
              art: (size) => Artwork(track: a.cover, size: size, radius: st.sharp ? 0 : size / 2),
              title: a.name,
              subtitle: 'Исполнитель',
              round: true,
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => ArtistScreen(name: a.name))),
            ),
        for (final al in albums.where((al) => al.tracks.length >= 3))
          if (hit(al.title) || hit(al.artist))
            _LibItem(
              art: (size) => Artwork(track: al.tracks.first, size: size, radius: 4),
              title: al.title,
              subtitle: 'Альбом · ${al.artist}',
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => _TrackListScreen(
                      title: al.title, subtitle: al.artist, tracks: al.tracks))),
            ),
      ];
      final viewRow = Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 6, 0),
        child: Row(children: [
          Icon(Ic.history, size: 16, color: k.text),
          const SizedBox(width: 8),
          Text('Недавние', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: k.text)),
          const Spacer(),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: _phoneGrid ? 'Списком' : 'Плиткой',
            onPressed: () => setState(() => _phoneGrid = !_phoneGrid),
            icon: Icon(_phoneGrid ? Ic.view_list_rounded : Ic.grid_view_rounded, size: 20, color: k.text),
          ),
        ]),
      );
      return [
        ...top(viewRow),
        if (items.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: Text('Ничего не нашлось', style: TextStyle(color: HutredTheme.muted))),
          )
        else if (_phoneGrid)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 16,
                crossAxisSpacing: 12,
                childAspectRatio: 0.72,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, i) => _LibGridTile(item: items[i]),
                childCount: items.length,
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, i) {
              final it = items[i];
              return _PhoneListRow(
                leading: it.art(64),
                title: it.title,
                subtitle: it.subtitle,
                pinned: it.pinned,
                onTap: it.onTap,
              );
            },
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 120)),
      ];
    }

    // ---------- Плейлисты: любимые и скачанные первыми ----------
    if (_tab == _Tab.playlists) {
      final q = _q.toLowerCase();
      final lists = store.playlists.where((p) => q.isEmpty || p.name.toLowerCase().contains(q));
      return [
        ...top(),
        SliverToBoxAdapter(
          child: Column(children: [
            _PhoneListRow(
              leading: _SquareIcon(icon: Ic.favorite, filled: true),
              title: 'Любимые треки',
              subtitle: 'Плейлист · ${tracksWord(favs.length)}',
              pinned: true,
              trailing: _PlayButton(
                playing: player.playing && player.isFrom(favs),
                onPressed: favs.isEmpty ? null : () => player.playOrToggle(favs, all: true),
              ),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const PlaylistDetailScreen(playlistId: null))),
            ),
            _PhoneListRow(
              leading: _SquareIcon(icon: Ic.download_outlined),
              title: 'Скачанные',
              subtitle: 'Плейлист · ${tracksWord(downloadedTracks.length)} · без интернета',
              onTap: () => _openDownloaded(context, downloadedTracks),
            ),
            _PhoneListRow(
              leading: _SquareIcon(icon: Ic.add, dashed: true),
              title: 'Новый плейлист',
              subtitle: 'или перенести из Spotify',
              onTap: () => _newPlaylist(context, store),
            ),
            for (final p in lists)
              _PhoneListRow(
                leading: PlaylistCollage(tracks: store.tracksOf(p), cover: p.cover, size: 56),
                title: p.name,
                subtitle: 'Плейлист · ${tracksWord(p.trackIds.length)}',
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => PlaylistDetailScreen(playlistId: p.id))),
              ),
            const SizedBox(height: 120),
          ]),
        ),
      ];
    }

    if (_tab == _Tab.artists || _tab == _Tab.albums) {
      final q = _q.toLowerCase();
      return [
        ...top(),
        SliverToBoxAdapter(
          child: _tab == _Tab.artists
              ? gridOf([
                  for (final a in artists)
                    if (q.isEmpty || a.name.toLowerCase().contains(q))
                      _CircleTile(
                        track: a.cover,
                        title: a.name,
                        subtitle: tracksWord(a.count),
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => ArtistScreen(name: a.name))),
                      ),
                ], 150)
              : gridOf([
                  for (final al in albums)
                    if (q.isEmpty || al.title.toLowerCase().contains(q))
                      _AlbumTile(title: al.title, artist: al.artist, tracks: al.tracks),
                ], 170),
        ),
      ];
    }

    // ---------- Треки (все или скачанные) ----------
    final muted = k.muted;
    final sortRow = Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 4, 2),
      child: Row(children: [
        Expanded(
          flex: 3,
          child: PopupMenuButton<_Sort>(
            tooltip: 'Сортировка',
            position: PopupMenuPosition.under,
            onSelected: (v) => setState(() => _sort = v),
            itemBuilder: (_) => [
              for (final e in _sortLabels.entries) _item(e.key, e.value.$2, e.value.$1, _sort == e.key),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(_sortLabels[_sort]!.$2, size: 16),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(k.sharp ? _sortLabels[_sort]!.$1.toUpperCase() : _sortLabels[_sort]!.$1,
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: (k.sharp ? st.caption(size: 12) : const TextStyle(fontSize: 13))
                          .copyWith(fontWeight: FontWeight.w600, color: k.text)),
                ),
              ]),
            ),
          ),
        ),
        if (sources.length > 1)
          Expanded(
            flex: 2,
            child: PopupMenuButton<int>(
              tooltip: 'Откуда трек',
              position: PopupMenuPosition.under,
              onSelected: (v) => setState(() => _source = v < 0 ? null : TrackSource.values[v]),
              itemBuilder: (_) => [
                _item(-1, Ic.library_music_outlined, 'Все источники', _source == null),
                for (final src in sources)
                  _item(src.index, Ic.library_music_outlined, sourceLabel(src), _source == src),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Text(_source == null ? 'Все источники' : sourceLabel(_source!),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: muted)),
              ),
            ),
          ),
        IconButton(
          tooltip: 'Выбрать несколько',
          onPressed: favs.isEmpty ? null : () => setState(() => _sel = {}),
          icon: Icon(Ic.checklist_rtl, size: 20, color: muted),
        ),
      ]),
    );
    if (_tab == _Tab.downloaded && _dl == _Dl.playlists) {
      return [
        ...top(_dlSwitch(const EdgeInsets.symmetric(horizontal: 16))),
        ..._dlPlaylists(context, store, offline),
      ];
    }
    return [
      ...top(_tab == _Tab.downloaded
          ? Column(mainAxisSize: MainAxisSize.min, children: [
              _dlSwitch(const EdgeInsets.symmetric(horizontal: 16)),
              sortRow,
            ])
          : sortRow),
      if (tracks.isEmpty)
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Text(_tab == _Tab.downloaded ? 'Скачанных треков пока нет' : 'Ничего не нашлось',
                style: const TextStyle(color: HutredTheme.muted)),
          ),
        )
      else
        SliverList.builder(
          itemCount: tracks.length,
          itemBuilder: (context, i) => TrackTile(
            key: ValueKey(tracks[i].id),
            track: tracks[i],
            onTap: () => player.playTracks(tracks, start: i),
            onSwipeRemove: _swipeRemove(tracks[i]),
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 120)),
    ];
  }

  /// Переключатель «Все скачанные / Треки / Плейлисты» во вкладке «Скачанные».
  Widget _dlSwitch(EdgeInsets pad) {
    // Переключатель по ширине подписей, а не на всю строку.
    return Padding(
      padding: EdgeInsets.fromLTRB(pad.left, 0, pad.right, 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: HSegmented<_Dl>(
          expand: false,
          options: const [(_Dl.all, 'Все'), (_Dl.tracks, 'Треки'), (_Dl.playlists, 'Плейлисты')],
          value: _dl,
          onChanged: (v) => setState(() => _dl = v),
        ),
      ),
    );
  }

  /// Скачанные плейлисты: «Любимые треки» и каждый плейлист отдельно.
  List<Widget> _dlPlaylists(BuildContext context, LibraryStore store, OfflineService offline) {
    final rows = <Widget>[];
    if (offline.isPlaylistDownloaded(null)) {
      final favs = store.favorites;
      rows.add(_PhoneListRow(
        leading: _SquareIcon(icon: Ic.favorite, filled: true),
        title: 'Любимые треки',
        subtitle: 'Скачано ${favs.where(offline.isDownloaded).length} из ${tracksWord(favs.length)}',
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const PlaylistDetailScreen(playlistId: null))),
      ));
    }
    for (final p in store.playlists) {
      if (!offline.isPlaylistDownloaded(p.id)) continue;
      final list = store.tracksOf(p);
      rows.add(_PhoneListRow(
        leading: PlaylistCollage(tracks: list, cover: p.cover, size: 56),
        title: p.name,
        subtitle: 'Скачано ${list.where(offline.isDownloaded).length} из ${tracksWord(list.length)}',
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => PlaylistDetailScreen(playlistId: p.id))),
      ));
    }
    if (rows.isEmpty) {
      return [
        const SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Скачанных плейлистов пока нет. Скачать — кнопка «Скачать» на странице плейлиста',
                  textAlign: TextAlign.center, style: TextStyle(color: HutredTheme.muted)),
            ),
          ),
        ),
      ];
    }
    return [
      SliverList.list(children: rows),
      const SliverToBoxAdapter(child: SizedBox(height: 120)),
    ];
  }

  void _openDownloaded(BuildContext context, List<Track> tracks) {
    if (tracks.isEmpty) {
      AppActions.toast(context, 'Скачанных треков пока нет. Скачать — в меню трека или кнопкой «Скачать» у плейлиста');
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => _TrackListScreen(
            title: 'Скачанные', subtitle: 'Играют без интернета', tracks: tracks)));
  }

  Future<void> _newPlaylist(BuildContext context, LibraryStore store) async {
    final name = await AppActions.askText(context,
        title: 'Новый плейлист', hint: 'Название', action: 'Создать');
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    final p = store.createPlaylist(name.trim());
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => PlaylistDetailScreen(playlistId: p.id)));
  }

  static List<({String name, int count, Track cover})> _groupArtists(List<Track> list) {
    // «Вышел покурить» и «вышел покурить» — один исполнитель: склеиваем без
    // учёта регистра, а показываем то написание, что встречается чаще.
    final by = <String, List<Track>>{};
    final spell = <String, Map<String, int>>{};
    for (final t in list) {
      final a = t.artist.split(RegExp(r'\s*(?:,|&|\bfeat\.?|\bft\.?)\s*')).first.trim();
      if (a.isEmpty || a == Track.unknownArtist) continue;
      final key = a.toLowerCase();
      by.putIfAbsent(key, () => []).add(t);
      final m = spell.putIfAbsent(key, () => {});
      m[a] = (m[a] ?? 0) + 1;
    }
    String nameOf(String key) =>
        (spell[key]!.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    final out = [
      for (final e in by.entries)
        (name: nameOf(e.key), count: e.value.length, cover: e.value.firstWhere((t) => t.artworkUrl != null, orElse: () => e.value.first)),
    ]..sort((a, b) => b.count.compareTo(a.count));
    return out;
  }

  static List<({String title, String artist, List<Track> tracks})> _groupAlbums(List<Track> list) {
    final by = <String, List<Track>>{};
    for (final t in list) {
      final al = t.shownAlbum;
      if (al.isEmpty) continue;
      by.putIfAbsent('${al.toLowerCase()}|${t.artist.toLowerCase()}', () => []).add(t);
    }
    final out = [
      for (final e in by.values) (title: e.first.shownAlbum, artist: e.first.artist, tracks: e),
    ]..sort((a, b) => b.tracks.length.compareTo(a.tracks.length));
    return out;
  }
}

class _PhoneLibraryHeader extends SliverPersistentHeaderDelegate {
  const _PhoneLibraryHeader({
    required this.topInset,
    required this.background,
    required this.glass,
    required this.wallpaper,
    required this.searchOpen,
    required this.controlsHeight,
    required this.controls,
    required this.expanded,
    required this.compact,
  });

  final double topInset;
  final Color background;
  final bool glass;
  final String? wallpaper;
  final bool searchOpen;
  final double controlsHeight;
  final Widget controls;
  final Widget expanded;
  final Widget compact;

  @override
  double get minExtent => topInset + 52 + controlsHeight;

  @override
  double get maxExtent => minExtent + (searchOpen ? 0 : 88);

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final collapsed = searchOpen || shrinkOffset >= 44;
    final image = wallpaper;
    final surface = glass
        ? Color.alphaBlend(const Color(0x9B12363D), background)
        : background;
    return Material(
      color: surface,
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (image != null && (!collapsed || glass)) ...[
              ImageFiltered(
                enabled: glass && collapsed,
                imageFilter: ui.ImageFilter.blur(sigmaX: 15, sigmaY: 15),
                child: Image.file(
                  File(image),
                  fit: BoxFit.cover,
                  alignment: const Alignment(0, -0.55),
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [glass ? const Color(0xB3123038) : const Color(0xB8000000), surface],
                  ),
                ),
              ),
            ],
            Positioned(
              top: topInset,
              left: 0,
              right: 0,
              bottom: controlsHeight,
              child: ClipRect(
                child: collapsed
                    ? Align(alignment: Alignment.topCenter,
                        child: SizedBox(height: 52, child: compact))
                    : OverflowBox(
                        alignment: Alignment.topCenter,
                        minHeight: 140,
                        maxHeight: 140,
                        child: expanded,
                      ),
              ),
            ),
            if (controlsHeight > 0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: controlsHeight,
                child: ColoredBox(color: surface, child: controls),
              ),
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _PhoneLibraryHeader oldDelegate) =>
      oldDelegate.topInset != topInset ||
      oldDelegate.background != background ||
      oldDelegate.glass != glass ||
      oldDelegate.wallpaper != wallpaper ||
      oldDelegate.searchOpen != searchOpen ||
      oldDelegate.controlsHeight != controlsHeight ||
      oldDelegate.controls != controls ||
      oldDelegate.expanded != expanded ||
      oldDelegate.compact != compact;
}

/// Вкладки медиатеки: подчёркивание (Моно), «таблетка» (Стекло), ячейка акцента (Резкий).
class _LibTabs extends StatelessWidget {
  const _LibTabs({required this.selected, required this.onSelect, required this.counts});
  final _Tab selected;
  final ValueChanged<_Tab> onSelect;
  final Map<_Tab, int> counts;

  static const _labels = {
    _Tab.tracks: 'Треки',
    _Tab.playlists: 'Плейлисты',
    _Tab.artists: 'Исполнители',
    _Tab.albums: 'Альбомы',
    _Tab.downloaded: 'Скачанные',
  };

  @override
  Widget build(BuildContext context) {
    final st = HutredStyle.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final line = st.glass ? Colors.white.withValues(alpha: 0.08) : const Color(0xFF1F1F1F);
    return Container(
      decoration: st.glass ? null : BoxDecoration(border: Border(bottom: BorderSide(color: line))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final t in _Tab.values)
            Builder(builder: (context) {
              final on = t == selected;
              final fg = on
                  ? (st.sharp ? HutredTheme.onAccent(accent) : HutredTheme.text)
                  : HutredTheme.muted;
              final label = st.sharp ? _labels[t]!.toUpperCase() : _labels[t]!;
              return Padding(
                padding: EdgeInsets.only(right: st.sharp ? 0 : 4),
                child: Material(
                  color: on
                      ? (st.sharp
                          ? accent
                          : st.glass
                              ? accent.withValues(alpha: 0.22)
                              : Colors.transparent)
                      : Colors.transparent,
                  shape: st.glass ? const StadiumBorder() : const RoundedRectangleBorder(),
                  child: InkWell(
                    customBorder: st.glass ? const StadiumBorder() : const RoundedRectangleBorder(),
                    onTap: () => onSelect(t),
                    child: Container(
                      padding: EdgeInsets.symmetric(horizontal: st.sharp ? 18 : 14, vertical: 10),
                      decoration: st.mono
                          ? BoxDecoration(
                              border: Border(
                                  bottom: BorderSide(
                                      color: on ? HutredTheme.text : Colors.transparent, width: 2)))
                          : null,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(label,
                            style: st.sharp
                                ? st.caption(size: 13, color: fg)
                                : TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: fg)),
                        const SizedBox(width: 6),
                        Text('${counts[t] ?? 0}',
                            style: TextStyle(
                                fontSize: 12,
                                color: on && st.sharp ? fg : HutredTheme.muted)),
                      ]),
                    ),
                  ),
                ),
              );
            }),
        ]),
      ),
    );
  }
}

/// «Часто слушаешь»: плитки (на компьютере — сетка 2×3, на телефоне — лента).
class _Often extends StatelessWidget {
  const _Often({required this.title, required this.tracks, required this.all, this.strip = false});
  final String title;
  final List<Track> tracks;
  final List<Track> all;
  final bool strip;

  @override
  Widget build(BuildContext context) {
    final st = HutredStyle.of(context);
    final player = context.read<PlayerService>();
    final caption = Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: StyleCaption(title),
    );
    if (strip) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        caption,
        SizedBox(
          height: 140,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: tracks.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, i) => InkWell(
              onTap: () => player.playTracks(tracks, start: i),
              child: SizedBox(
                width: 104,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Artwork(track: tracks[i], size: 104, radius: st.sharp ? 0 : st.glass ? 14 : 8),
                  const SizedBox(height: 6),
                  Text(tracks[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          ),
        ),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      caption,
      LayoutBuilder(builder: (context, box) {
        const gap = 8.0;
        final w = (box.maxWidth - gap) / 2;
        return Wrap(spacing: gap, runSpacing: gap, children: [
          for (final (i, t) in tracks.indexed)
            SizedBox(
              width: w,
              child: Material(
                color: st.sharp
                    ? Colors.transparent
                    : st.glass
                        ? Colors.white.withValues(alpha: 0.06)
                        : const Color(0xFF161616),
                shape: st.sharp
                    ? const RoundedRectangleBorder(side: BorderSide(color: Color(0xFF2A2A2A)))
                    : RoundedRectangleBorder(borderRadius: BorderRadius.circular(st.glass ? 14 : 8)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => player.playTracks(tracks, start: i),
                  child: Row(children: [
                    Artwork(track: t, size: 56, radius: 0),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                        Text(t.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, color: HutredTheme.muted)),
                      ]),
                    ),
                    const SizedBox(width: 8),
                  ]),
                ),
              ),
            ),
        ]);
      }),
    ]);
  }
}

class _NewPlaylistTile extends StatelessWidget {
  const _NewPlaylistTile({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final st = HutredStyle.of(context);
    final r = BorderRadius.circular(st.sharp ? 0 : st.glass ? 18 : 10);
    return InkWell(
      onTap: onTap,
      borderRadius: r,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 1,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: r,
              border: Border.all(color: const Color(0xFF3A3A3A), width: 1.5),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Ic.add, size: 30, color: HutredTheme.muted),
              const SizedBox(height: 8),
              const Text('Новый плейлист',
                  style: TextStyle(color: HutredTheme.muted, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
        const SizedBox(height: 8),
        const Text('Создать', style: TextStyle(fontWeight: FontWeight.w700)),
        const Text('или перенести из Spotify',
            style: TextStyle(fontSize: 12, color: HutredTheme.muted)),
      ]),
    );
  }
}

class _PlaylistTile extends StatelessWidget {
  const _PlaylistTile({required this.playlist});
  final Playlist playlist;

  @override
  Widget build(BuildContext context) {
    final store = context.read<LibraryStore>();
    final tracks = store.tracksOf(playlist);
    return InkWell(
      onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => PlaylistDetailScreen(playlistId: playlist.id))),
      child: LayoutBuilder(builder: (context, box) {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          PlaylistCollage(tracks: tracks, cover: playlist.cover, size: box.maxWidth),
          const SizedBox(height: 8),
          Text(playlist.name,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(tracksWord(tracks.length), style: const TextStyle(fontSize: 12, color: HutredTheme.muted)),
        ]);
      }),
    );
  }
}

class _CircleTile extends StatelessWidget {
  const _CircleTile({required this.track, required this.title, required this.subtitle, required this.onTap});
  final Track track;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final st = HutredStyle.of(context);
    return InkWell(
      onTap: onTap,
      child: LayoutBuilder(builder: (context, box) {
        return Column(children: [
          Artwork(track: track, size: box.maxWidth, radius: st.sharp ? 0 : box.maxWidth / 2),
          const SizedBox(height: 8),
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(subtitle, style: const TextStyle(fontSize: 12, color: HutredTheme.muted)),
        ]);
      }),
    );
  }
}

class _AlbumTile extends StatelessWidget {
  const _AlbumTile({required this.title, required this.artist, required this.tracks});
  final String title;
  final String artist;
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    final st = HutredStyle.of(context);
    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => _TrackListScreen(title: title, subtitle: artist, tracks: tracks))),
      child: LayoutBuilder(builder: (context, box) {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Artwork(track: tracks.first, size: box.maxWidth, radius: st.sharp ? 0 : st.glass ? 18 : 8),
          const SizedBox(height: 8),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('$artist · ${tracksWord(tracks.length)}',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: HutredTheme.muted)),
        ]);
      }),
    );
  }
}

/// Простой список треков (альбом из медиатеки).
class _TrackListScreen extends StatelessWidget {
  const _TrackListScreen({required this.title, required this.subtitle, required this.tracks});
  final String title;
  final String subtitle;
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerService>();
    final st = HutredStyle.of(context);
    return Scaffold(
      appBar: AppBar(),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
        children: [
          Row(children: [
            Artwork(track: tracks.first, size: 140, radius: st.sharp ? 0 : 10),
            const SizedBox(width: 18),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: st.display(28)),
                const SizedBox(height: 4),
                Text('$subtitle · ${tracksWord(tracks.length)}',
                    style: const TextStyle(color: HutredTheme.muted)),
                const SizedBox(height: 12),
                _PlayButton(
                  playing: player.playing && player.isFrom(tracks),
                  onPressed: () => player.playOrToggle(tracks),
                ),
              ]),
            ),
          ]),
          const SizedBox(height: 16),
          for (final (i, t) in tracks.indexed)
            TrackTile(track: t, number: i + 1, onTap: () => player.playTracks(tracks, start: i)),
        ],
      ),
    );
  }
}

/// Кнопка «Слушать всё» в стиле: белый круг / круг акцента / салатовый прямоугольник.
class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.onPressed, this.playing = false});
  final VoidCallback? onPressed;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final st = HutredStyle.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final bg = st.mono ? Colors.white : accent;
    return SizedBox(
      width: st.sharp ? 64 : 48,
      height: 48,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          padding: EdgeInsets.zero,
          shape: st.sharp ? const RoundedRectangleBorder() : const CircleBorder(),
          backgroundColor: bg,
          foregroundColor: st.mono ? Colors.black : HutredTheme.onAccent(accent),
        ),
        child: Icon(playing ? Ic.pause_rounded : Ic.play_arrow_rounded, size: 28),
      ),
    );
  }
}

/// «Любимые треки» крупной карточкой и плитки плейлистов рядом.
class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Ic.library_music_outlined,
                  size: 64, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 16),
              const Text('Медиатека пока пустая',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              const Text(
                'Добавь треки с компьютера или телефона, вставь ссылку '
                '(Spotify, SoundCloud, YouTube, mp3, радио) или найди трек во вкладке «Поиск».',
                textAlign: TextAlign.center,
                style: TextStyle(color: HutredTheme.muted, height: 1.4),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  // Обе кнопки в одном стиле: «с устройства» и «по ссылке».
                  FilledButton.tonalIcon(
                    onPressed: () => AppActions.addFromDevice(context),
                    icon: Icon(Ic.audio_file_outlined),
                    label: Text(ImportService.isDesktop ? 'Файлы или папка' : 'Файлы'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => AppActions.addUrlDialog(context),
                    icon: Icon(Ic.link),
                    label: const Text('Ссылка'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}


/// Строка плейлиста на телефоне: обложка 56, название, подпись.
class _PhoneListRow extends StatelessWidget {
  const _PhoneListRow({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailing,
    this.pinned = false,
  });
  final Widget leading;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final k = Sk.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(children: [
          SizedBox.square(dimension: 64, child: leading),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 3),
              Row(children: [
                if (pinned) ...[
                  Icon(Ic.push_pin, size: 12, color: k.mono ? k.text : k.accent),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: k.muted)),
                ),
              ]),
            ]),
          ),
          if (trailing != null) trailing!,
        ]),
      ),
    );
  }
}

/// Квадратная «обложка»-значок: сердце любимых, загрузки, плюс.
class _SquareIcon extends StatelessWidget {
  const _SquareIcon({required this.icon, this.filled = false, this.dashed = false});
  final IconData icon;
  final bool filled;
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    final k = Sk.of(context);
    final r = BorderRadius.circular(k.sharp ? 0 : k.glass ? 14 : 8);
    return Container(
      decoration: BoxDecoration(
        borderRadius: r,
        color: filled ? k.btn : dashed ? Colors.transparent : k.inner,
        border: dashed ? Border.all(color: k.ghost, width: 1.5) : null,
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: 24, color: filled ? k.btnFg : (dashed ? k.muted : k.text)),
    );
  }
}

/// «Скачанные» плиткой в сетке плейлистов (компьютер).
class _DownloadedTile extends StatelessWidget {
  const _DownloadedTile({required this.tracks});
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    final k = Sk.of(context);
    final r = BorderRadius.circular(k.sharp ? 0 : k.glass ? 18 : 10);
    return InkWell(
      borderRadius: r,
      onTap: () {
        if (tracks.isEmpty) {
          AppActions.toast(context, 'Скачанных треков пока нет');
          return;
        }
        Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => _TrackListScreen(
                title: 'Скачанные', subtitle: 'Играют без интернета', tracks: tracks)));
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 1,
          child: Container(
            decoration: BoxDecoration(borderRadius: r, color: k.inner),
            alignment: Alignment.center,
            child: Icon(Ic.download_outlined, size: 48, color: k.mono ? k.text : k.accent),
          ),
        ),
        const SizedBox(height: 8),
        const Text('Скачанные', style: TextStyle(fontWeight: FontWeight.w700)),
        Text('${tracksWord(tracks.length)} · без интернета',
            style: const TextStyle(fontSize: 12, color: HutredTheme.muted)),
      ]),
    );
  }
}


/// Строка «подборки» в медиатеке на телефоне (плейлист, исполнитель, альбом).
class _LibItem {
  const _LibItem({
    required this.art,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.round = false,
    this.pinned = false,
  });
  final Widget Function(double size) art;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool round;
  final bool pinned;
}

/// Подборка плиткой (режим «Плиткой»).
class _LibGridTile extends StatelessWidget {
  const _LibGridTile({required this.item});
  final _LibItem item;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: item.onTap,
        child: LayoutBuilder(
          builder: (context, box) => Column(
            crossAxisAlignment: item.round ? CrossAxisAlignment.center : CrossAxisAlignment.start,
            children: [
              SizedBox.square(dimension: box.maxWidth, child: item.art(box.maxWidth)),
              const SizedBox(height: 6),
              Text(item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: item.round ? TextAlign.center : TextAlign.start,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              Text(item.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: item.round ? TextAlign.center : TextAlign.start,
                  style: const TextStyle(fontSize: 12, color: HutredTheme.muted)),
            ],
          ),
        ),
      );
}
