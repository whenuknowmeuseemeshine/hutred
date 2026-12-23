
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../other_version.dart';
import 'smooth_menu.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../services/account_service.dart';
import '../../services/cover_service.dart';
import '../../services/offline_service.dart';
import '../../services/jam_service.dart';
import '../../services/library_store.dart';
import '../../services/player_service.dart';
import '../../services/track_fixes.dart';
import '../../services/wave_service.dart';
import '../../services/settings_store.dart';
import '../actions.dart';
import '../spotify_check.dart';
import '../screens/artist_screen.dart';
import '../theme.dart';
import 'artwork.dart';
import '../icons.dart';

IconData sourceIcon(TrackSource s) => switch (s) {
      TrackSource.local => Ic.insert_drive_file_outlined,
      TrackSource.url => Ic.public,
      TrackSource.youtube => Ic.smart_display_outlined,
      TrackSource.soundcloud => Ic.cloud_outlined,
      TrackSource.spotify => Ic.graphic_eq,
    };

String sourceLabel(TrackSource s) => switch (s) {
      TrackSource.local => 'Файл',
      TrackSource.url => 'Ссылка',
      TrackSource.youtube => 'YouTube',
      TrackSource.soundcloud => 'SoundCloud',
      TrackSource.spotify => 'Spotify',
    };

/// Строка трека с обложкой, источником и меню действий.
class TrackTile extends StatelessWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.onRemoveFromPlaylist,
    this.trailingAction,
    this.inFavorites = false,
    this.number,
    this.onSwipeRemove,
  });

  /// На телефоне: смахнул влево — трек уходит из любимых
  /// (медиатека и «Любимые треки»). Вправо — всегда «Играть следующим».
  final VoidCallback? onSwipeRemove;

  /// Номер в списке: на компьютере в стиле «Моно»/«Резкий» строка
  /// становится строкой таблицы (# · название · альбом · время).
  final int? number;

  final Track track;
  final VoidCallback onTap;

  /// Строка в «Любимых треках»: «убрать» снимает ♥, а не удаляет трек.
  final bool inFavorites;

  /// Если задано — в меню появится «Убрать из плейлиста».
  final VoidCallback? onRemoveFromPlaylist;

  /// Дополнительная кнопка справа (например, «добавить» в поиске).
  final Widget? trailingAction;

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerService>();
    final isCurrent = player.current?.id == track.id ||
        (player.current != null &&
            player.current!.source == track.source &&
            player.current!.uri == track.uri);
    final scheme = Theme.of(context).colorScheme;

    // Скрытые треки и чёрный список — полупрозрачные (играть не будут).
    final hidden = context.watch<WaveService>().isBlocked(track);
    // На компьютере «в любимые» — кнопкой в строке (видна при наведении),
    // поэтому из меню её убираем.
    final desktop = HutredTheme.desktop;
    final store = context.read<LibraryStore>();
    final saved = store.byId(track.id) ?? store.findBySource(track.source, track.uri);
    final style = HutredStyle.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 800;
    final menu = TrackMenuButton(
        track: track,
        compact: desktop,
        inFavorites: inFavorites,
        onRemoveFromPlaylist: onRemoveFromPlaylist);
    final time = Text(
      track.duration == null ? '' : formatDuration(track.duration),
      textAlign: TextAlign.right,
      style: const TextStyle(
        color: HutredTheme.muted,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
    Widget? heart(bool hovered) => desktop && saved != null
        ? _RowAction(
            visible: hovered || saved.favorite,
            tooltip: saved.favorite ? 'Убрать из любимых' : 'В любимые',
            icon: saved.favorite ? Ic.favorite_rounded : Ic.favorite_border_rounded,
            color: saved.favorite ? scheme.primary : null,
            onTap: () => store.toggleFavorite(saved.id),
          )
        : null;
    final titleText = Text(
      track.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontWeight: style.glass ? FontWeight.w700 : FontWeight.w600,
        color: isCurrent ? scheme.primary : null,
      ),
    );
    final artistText = Text(track.artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13, color: HutredTheme.muted));

    // Строка по макетам: «Стекло» — скруглённая карточка, играющая подсвечена;
    // «Моно»/«Резкий» на компьютере со номером — строка таблицы.
    Widget? custom(bool hovered) {
      if (style.glass) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Material(
          color: isCurrent
              ? scheme.primary.withValues(alpha: 0.14)
              : hovered
                  ? Colors.white.withValues(alpha: 0.07)
                  : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: isCurrent ? player.playCurrent : onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                Artwork(track: track, size: 44, radius: 6),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [titleText, artistText]),
                ),
                if (isCurrent)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: EqualizerBars(
                        playing: player.playing && !player.loading, color: scheme.primary),
                  ),
                if (heart(hovered) != null) heart(hovered)!,
                const SizedBox(width: 8),
                time,
                if (trailingAction != null) trailingAction!,
                menu,
              ]),
            ),
          ),
        ),
        );
      }
      if (number == null || !wide) return null;
      final n = isCurrent
          ? EqualizerBars(playing: player.playing && !player.loading, color: scheme.primary)
          : Text('$number',
              style: const TextStyle(
                  color: Color(0xFF737373), fontFeatures: [FontFeature.tabularFigures()]));
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Material(
        color: hovered ? Colors.white.withValues(alpha: 0.06) : Colors.transparent,
        borderRadius: BorderRadius.circular(style.radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(style.radius),
          onTap: isCurrent ? player.playCurrent : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(children: [
              SizedBox(width: 40, child: Align(alignment: Alignment.centerLeft, child: n)),
              Expanded(
                flex: 10,
                child: Row(children: [
                  Artwork(track: track, size: 40, radius: 4),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [titleText, artistText]),
                  ),
                ]),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 8,
                child: Text(track.shownAlbum,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: HutredTheme.muted)),
              ),
              if (heart(hovered) != null) heart(hovered)!,
              SizedBox(width: 56, child: time),
              if (trailingAction != null) trailingAction!,
              menu,
            ]),
          ),
        ),
      ),
      );
    }

    final tile = TrackContextMenu(
      track: track,
      compact: desktop,
      inFavorites: inFavorites,
      onRemoveFromPlaylist: onRemoveFromPlaylist,
      child: _Hover(builder: (hovered) => Opacity(
        opacity: hidden ? 0.4 : 1,
        child: custom(hovered) ?? ListTile(
      onTap: isCurrent ? player.playCurrent : onTap,
      // Телефон, как в Spotify: крупная обложка, без длительности.
      minVerticalPadding: desktop ? null : 6,
      leading: Stack(
        children: [
          Artwork(track: track, size: desktop ? 48 : 56, radius: 4),
          if (isCurrent)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Center(
                  child: EqualizerBars(
                    playing: player.playing && !player.loading,
                    color: scheme.primary,
                  ),
                ),
              ),
            ),
        ],
      ),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: desktop ? null : 16,
          color: isCurrent ? scheme.primary : null,
        ),
      ),
      subtitle: Row(
        children: [
          if (track.favorite && !desktop && !inFavorites) ...[
            Icon(Ic.favorite, size: 13, color: scheme.primary),
            const SizedBox(width: 4),
          ],
          _DownloadMark(track: track),
          if (desktop) ...[
            Icon(sourceIcon(track.source), size: 13, color: HutredTheme.muted),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Text(
              track.shownAlbum.isEmpty || !desktop
                  ? track.artist
                  : '${track.artist} · ${track.shownAlbum}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (desktop) ...[
            if (saved != null)
              _RowAction(
                visible: hovered || saved.favorite,
                tooltip: saved.favorite ? 'Убрать из любимых' : 'В любимые',
                icon: saved.favorite ? Ic.favorite_rounded : Ic.favorite_border_rounded,
                color: saved.favorite ? scheme.primary : null,
                onTap: () => store.toggleFavorite(saved.id),
              ),
            const SizedBox(width: 8),
          ],
          if (track.duration != null && desktop)
            Text(
              formatDuration(track.duration),
              style: const TextStyle(
                color: HutredTheme.muted,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          if (trailingAction != null) trailingAction!,
          TrackMenuButton(
              track: track,
              compact: desktop,
              inFavorites: inFavorites,
              onRemoveFromPlaylist: onRemoveFromPlaylist),
        ],
      ),
    ),
      )),
    );
    // На телефоне: смахни трек вправо — он заиграет следующим (как в Spotify).
    // Влево — убрать из любимых (там, где это любимые треки).
    return desktop
        ? tile
        : SwipeToPlayNext(track: track, onRemove: onSwipeRemove, child: tile);
  }
}

/// Пункты меню трека — одинаковые для «⋮» и для правого клика.
/// Редкое («Скрыть от друзей», правки для всех) — в подменю «Ещё».
List<HMenuItem<String>> trackMenuItems(BuildContext context, Track track,
    {bool canRemoveFromPlaylist = false, bool compact = false, bool inFavorites = false}) {
  final store = context.read<LibraryStore>();
  final saved = store.byId(track.id) ?? store.findBySource(track.source, track.uri);
  final inLibrary = saved != null;
  final acc = context.read<AccountService>();
  final hasArtist = splitArtists(track.artist).isNotEmpty;
  final t = saved ?? track;
  HMenuItem<String> item(String value, IconData icon, String text, {bool danger = false}) =>
      HMenuItem(value, icon, text, danger: danger);
  return [
    item('playlist', Ic.add_circle_outline, 'Добавить в плейлист'),
    if (!inLibrary) item('library', Ic.library_add_outlined, 'Добавить в медиатеку'),
    if (inLibrary && !compact && !inFavorites)
      item('fav', saved.favorite ? Ic.favorite : Ic.favorite_border,
          saved.favorite ? 'Убрать из любимых' : 'В любимые'),
    item('next', Ic.playlist_play, 'Играть следующим'),
    item('queue', Ic.queue_music, 'Добавить в очередь'),
    if (context.read<JamService>().active) item('jamAdd', Ic.group_add_outlined, 'Добавить в джем'),
    const HMenuItem.divider(),
    item('radio', Ic.graphic_eq_rounded, 'Джем по треку'),
    if (hasArtist) item('artist', Ic.person_outline, 'К исполнителю'),
    if (context.read<OfflineService>().isDownloaded(track))
      item('undownload', Ic.download_done, 'Удалить загрузку')
    else
      item('download', Ic.download_outlined, 'Скачать'),
    const HMenuItem.divider(),
    if (context.read<WaveService>().isDisliked(track))
      item('undislike', Ic.thumb_down, 'Вернуть трек')
    else
      item('dislike', Ic.thumb_down_outlined, 'Не нравится'),
    if (hasArtist) item('block', Ic.block, 'Не показывать исполнителя'),
    if (inLibrary) ...[
      item('edit', Ic.edit_outlined, 'Изменить сведения'),
      item('refresh', Ic.refresh_rounded, 'Обновить трек'),
    ],
    if (const {TrackSource.soundcloud, TrackSource.youtube, TrackSource.spotify}
        .contains(track.source))
      item('version', Ic.swap_horiz_rounded, 'Другая версия'),
    if (inLibrary && acc.signedIn)
      HMenuItem.sub(Ic.more_horiz, 'Ещё', [
        HMenuItem('hide', t.hiddenFromFriends ? Ic.visibility : Ic.visibility_off_outlined,
            t.hiddenFromFriends ? 'Показать друзьям' : 'Скрыть от друзей'),
        if (acc.isAdmin) HMenuItem('fix', Ic.public, 'Применить правки для всех'),
      ]),
    if (canRemoveFromPlaylist || (inLibrary && !inFavorites)) const HMenuItem.divider(),
    if (canRemoveFromPlaylist)
      inFavorites
          ? item('unlist', Ic.heart_broken_outlined, 'Убрать из любимых')
          : item('unlist', Ic.playlist_remove, 'Убрать из плейлиста'),
    if (inLibrary && !inFavorites) item('delete', Ic.delete_outline, 'Удалить из медиатеки', danger: true),
  ];
}

/// Меню трека: на телефоне — шторка снизу с обложкой, на компьютере — у [at]
/// (координаты оверлея) или у виджета [anchor].
Future<void> openTrackMenu(BuildContext context, Track track,
    {Offset? at,
    BuildContext? anchor,
    VoidCallback? onRemoveFromPlaylist,
    bool compact = false,
    bool inFavorites = false}) async {
  final items = trackMenuItems(context, track,
      canRemoveFromPlaylist: onRemoveFromPlaylist != null,
      compact: compact,
      inFavorites: inFavorites);
  final String? action;
  if (!HutredTheme.desktop) {
    action = await showHSheet<String>(context,
        header: HSheetHeader(
            art: Artwork(track: track, radius: 6), title: track.title, subtitle: track.artist),
        items: items);
  } else if (at != null) {
    action = await showHMenu<String>(context, at: at, items: items);
  } else {
    action = await showHMenuFor<String>(anchor ?? context, items: items);
  }
  if (action != null && context.mounted) {
    await runTrackAction(context, track, action, onRemoveFromPlaylist: onRemoveFromPlaylist);
  }
}

/// Выполняет выбранный пункт меню трека.
Future<void> runTrackAction(BuildContext context, Track track, String action,
    {VoidCallback? onRemoveFromPlaylist}) async {
  final store = context.read<LibraryStore>();
  final player = context.read<PlayerService>();
  final saved = store.byId(track.id) ?? store.findBySource(track.source, track.uri);
  final t = saved ?? track;
  switch (action) {
    case 'radio':
      final wave = context.read<WaveService>();
      AppActions.toast(context, 'Подбираю похожее на «${t.title}»…');
      await wave.startFromTrack(t);
      if (context.mounted) {
        AppActions.toast(context, wave.error ?? 'Играет джем по треку «${t.title}»');
      }
    case 'jamAdd':
      await context.read<JamService>().addTrack(t);
      if (context.mounted) AppActions.toast(context, 'Добавлено в джем');
    case 'next':
      await player.playNext(t);
      if (context.mounted) AppActions.toast(context, 'Сыграет следующим');
    case 'queue':
      await player.addToQueue(t);
      if (context.mounted) AppActions.toast(context, 'Добавлено в очередь');
    case 'library':
      AppActions.ensureInLibrary(context, t);
      AppActions.toast(context, 'Добавлено в медиатеку');
    case 'playlist':
      await AppActions.addToPlaylistDialog(context, t);
    case 'fav':
      store.toggleFavorite(t.id);
    case 'artist':
      await openArtist(context, t.artist);
    case 'dislike':
    case 'undislike':
      await context.read<WaveService>().toggleDislike(t);
      if (context.mounted) {
        AppActions.toast(context,
            action == 'dislike' ? 'Трек скрыт и больше не попадётся' : 'Трек снова будет играть');
      }
    case 'block':
      final names = WaveService.artistsOf(t);
      var name = names.isEmpty ? t.artist : names.first;
      if (names.length > 1) {
        final picked = await showDialog<String>(
          context: context,
          builder: (d) => SimpleDialog(
            title: const Text('Кого не показывать?'),
            children: [
              for (final n in names)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(d, n),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(n, style: const TextStyle(fontSize: 16)),
                  ),
                ),
            ],
          ),
        );
        if (picked == null) return;
        name = picked;
      }
      if (!context.mounted) return;
      await context.read<WaveService>().blockArtist(name);
      if (context.mounted) {
        AppActions.toast(context, '«$name» в чёрном списке — его треки больше не будут играть');
      }
    case 'spotifyMeta':
      AppActions.toast(context, 'Ищу в Spotify…');
      final n = await context.read<SpotifyCheck>().applyAll([t], (_, __) {});
      if (context.mounted) {
        AppActions.toast(context, n == 0 ? 'В Spotify не нашёлся' : 'Сведения обновлены из Spotify');
      }
    case 'download':
      context.read<OfflineService>().downloadTrack(t);
      AppActions.toast(context, 'Скачиваю «${t.title}»');
    case 'undownload':
      await context.read<OfflineService>().remove(t);
    case 'hide':
      store.updateTrack(t.copyWith(hiddenFromFriends: !t.hiddenFromFriends));
      AppActions.toast(context,
          t.hiddenFromFriends ? 'Друзья снова видят этот трек' : 'Трек скрыт от друзей');
    case 'fix':
      final err = await context.read<TrackFixes>().publish(t);
      if (context.mounted) {
        AppActions.toast(context, err ?? 'Правки трека применены у всех');
      }
    case 'edit':
      await AppActions.editTrackDialog(context, t);
    case 'refresh':
      // Сначала Spotify (точные название, альбом, обложка), если есть ключи;
      // не нашёлся — обычный поиск обложки и сведений.
      AppActions.toast(context, 'Обновляю «${t.title}»…');
      if (context.read<SettingsStore>().hasSpotifyKeys && t.source != TrackSource.spotify) {
        final n = await context.read<SpotifyCheck>().applyAll([t], (_, __) {});
        if (n > 0) {
          if (context.mounted) AppActions.toast(context, 'Сведения и обложка из Spotify');
          return;
        }
      }
      if (!context.mounted) return;
      final found = await context.read<CoverService>().fetchFor(t, manual: true);
      if (context.mounted) {
        AppActions.toast(
            context, found != null ? 'Обложка и сведения из $found' : 'Ничего нового не нашлось');
      }
    case 'version':
      await pickOtherVersion(context, t);
    case 'cover':
      AppActions.toast(context, 'Ищу обложку…');
      final from = await context.read<CoverService>().fetchFor(t, manual: true);
      if (context.mounted) {
        AppActions.toast(context, from != null ? 'Обложка и сведения из $from' : 'Ничего не нашлось');
      }
    case 'unlist':
      onRemoveFromPlaylist?.call();
    case 'delete':
      final ok = await AppActions.confirm(context,
          title: 'Удалить из медиатеки?',
          body: '«${t.title}» пропадёт из медиатеки и всех плейлистов. '
              'Сам файл на диске останется.');
      if (ok) store.removeTrack(t.id);
  }
}

/// Меню трека в точке клика (правая кнопка мыши или долгое нажатие).
Future<void> showTrackMenuAt(BuildContext context, Track track, Offset globalPosition,
    {VoidCallback? onRemoveFromPlaylist, bool compact = false, bool inFavorites = false}) async {
  final overlay =
      Navigator.of(context, rootNavigator: true).overlay!.context.findRenderObject() as RenderBox;
  final local = overlay.globalToLocal(globalPosition);
  await openTrackMenu(context, track,
      at: local,
      onRemoveFromPlaylist: onRemoveFromPlaylist,
      compact: compact,
      inFavorites: inFavorites);
}

/// Правый клик (и долгое нажатие на телефоне) по любому месту строки
/// открывает меню трека — как в Spotify.
class TrackContextMenu extends StatelessWidget {
  const TrackContextMenu({
    super.key,
    required this.track,
    required this.child,
    this.onRemoveFromPlaylist,
    this.compact = false,
    this.inFavorites = false,
    this.longPress = kLongPressTimeout,
  });

  final Track track;
  final Widget child;
  final VoidCallback? onRemoveFromPlaylist;
  final bool compact;
  final bool inFavorites;

  /// Сколько держать палец, чтобы открылось меню.
  final Duration longPress;

  @override
  Widget build(BuildContext context) {
    void show(Offset at) => showTrackMenuAt(context, track, at,
        onRemoveFromPlaylist: onRemoveFromPlaylist, compact: compact, inFavorites: inFavorites);
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(duration: longPress),
          (r) => r.onLongPressStart = (d) {
            HapticFeedback.mediumImpact();
            show(d.globalPosition);
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (d) => show(d.globalPosition),
        child: child,
      ),
    );
  }
}

class TrackMenuButton extends StatelessWidget {
  const TrackMenuButton(
      {super.key,
      required this.track,
      this.onRemoveFromPlaylist,
      this.compact = false,
      this.inFavorites = false});

  final Track track;
  final VoidCallback? onRemoveFromPlaylist;
  final bool compact;
  final bool inFavorites;

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (btn) => IconButton(
        tooltip: 'Действия',
        icon: Icon(HutredStyle.of(btn).mono ? Ic.more_horiz : Ic.more_vert),
        onPressed: () => openTrackMenu(btn, track,
            anchor: btn,
            onRemoveFromPlaylist: onRemoveFromPlaylist,
            compact: compact,
            inFavorites: inFavorites),
      ),
    );
  }
}


/// Отдаёт в [builder], наведена ли мышь на строку.
class _Hover extends StatefulWidget {
  const _Hover({required this.builder});
  final Widget Function(bool hovered) builder;

  @override
  State<_Hover> createState() => _HoverState();
}

class _HoverState extends State<_Hover> {
  bool _h = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _h = true),
        onExit: (_) => setState(() => _h = false),
        child: widget.builder(_h),
      );
}

/// Маленькая кнопка в строке трека; скрытая всё равно занимает место,
/// чтобы время не прыгало.
class _RowAction extends StatelessWidget {
  const _RowAction({
    required this.visible,
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.color,
  });

  final bool visible;
  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => Visibility(
        visible: visible,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: IconButton(
          tooltip: tooltip,
          iconSize: 20,
          visualDensity: VisualDensity.compact,
          onPressed: onTap,
          icon: Icon(icon, color: color ?? Colors.white70),
        ),
      );
}

/// Прыгающие полоски на обложке играющего трека (как в Spotify).
class EqualizerBars extends StatefulWidget {
  const EqualizerBars({super.key, required this.playing, required this.color, this.size = 20});
  final bool playing;
  final Color color;
  final double size;

  @override
  State<EqualizerBars> createState() => _EqualizerBarsState();
}

class _EqualizerBarsState extends State<EqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  // У каждой полоски свой ритм и сдвиг, чтобы не прыгали одинаково.
  static const _speeds = [2.0, 3.0, 4.0, 3.0];
  static const _phases = [0.0, 1.3, 2.6, 0.7];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(EqualizerBars old) {
    super.didUpdateWidget(old);
    _syncAnimation();
  }

  void _syncAnimation() {
    final animate = widget.playing && !MediaQuery.disableAnimationsOf(context);
    if (animate && !_c.isAnimating) _c.repeat();
    if (!animate && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final barW = s / 7;
    return SizedBox(
      width: s,
      height: s,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < 4; i++)
              Container(
                width: barW,
                height: widget.playing
                    ? s * (0.25 + 0.75 * (0.5 + 0.5 * math.sin(_c.value * math.pi * 2 * _speeds[i] + _phases[i])))
                    : s * 0.25,
                decoration: BoxDecoration(
                  color: widget.color,
                  borderRadius: BorderRadius.circular(barW / 2),
                ),
              ),
          ],
        ),
      ),
    );
  }
}


/// Зелёная стрелка у скачанного трека, крутилка — пока качается.
class _DownloadMark extends StatelessWidget {
  const _DownloadMark({required this.track});
  final Track track;

  @override
  Widget build(BuildContext context) {
    final off = context.watch<OfflineService>();
    final accent = Theme.of(context).colorScheme.primary;
    if (off.isDownloaded(track)) {
      return Padding(
        padding: const EdgeInsets.only(right: 4),
        child: Icon(Ic.arrow_circle_down, size: 14, color: accent),
      );
    }
    if (off.isDownloading(track)) {
      return Padding(
        padding: const EdgeInsets.only(right: 5),
        child: SizedBox.square(
          dimension: 11,
          child: CircularProgressIndicator(strokeWidth: 1.5, color: accent),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}


/// Смахивание строки трека вбок.
/// Вправо — «Играть следующим».
/// Влево — удалить, если задан [onRemove] (любимые треки).
class SwipeToPlayNext extends StatefulWidget {
  const SwipeToPlayNext({super.key, required this.track, required this.child, this.onRemove});
  final Track track;
  final Widget child;
  final VoidCallback? onRemove;

  @override
  State<SwipeToPlayNext> createState() => _SwipeToPlayNextState();
}

class _SwipeToPlayNextState extends State<SwipeToPlayNext> with SingleTickerProviderStateMixin {
  static const _trigger = 84.0;
  static const _max = 140.0;
  double _dx = 0;
  bool _armed = false;
  bool _removing = false;
  late final AnimationController _back = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..addListener(() => setState(() => _dx = _from + (_to - _from) * Curves.easeOut.transform(_back.value)));
  double _from = 0;
  double _to = 0;

  bool get _canRemove => widget.onRemove != null;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _update(DragUpdateDetails d) {
    if (_removing) return;
    _back.stop();
    final lo = _canRemove ? -_max : 0.0;
    setState(() => _dx = (_dx + d.delta.dx).clamp(lo, _max));
    final armed = _dx.abs() >= _trigger;
    if (armed != _armed) {
      _armed = armed;
      HapticFeedback.mediumImpact();
    }
  }

  TickerFuture _animate(double to) {
    _from = _dx;
    _to = to;
    return _back.forward(from: 0);
  }

  Future<void> _end(DragEndDetails _) async {
    if (_removing) return;
    final armed = _armed;
    final right = _dx > 0;
    _armed = false;
    if (armed && !right && _canRemove) {
      // Строка уезжает влево, потом трек удаляется (внизу — «Вернуть»).
      _removing = true;
      try {
        await _animate(-(context.size?.width ?? 400)).orCancel;
      } on TickerCanceled {
        return;
      }
      widget.onRemove!();
      return;
    }
    if (armed && right) {
      final player = context.read<PlayerService>();
      await player.playNext(widget.track);
      if (mounted) AppActions.toast(context, 'Заиграет следующим: ${widget.track.title}');
    }
    if (mounted) _animate(0);
  }

  @override
  void didUpdateWidget(SwipeToPlayNext old) {
    super.didUpdateWidget(old);
    // Удаление отменили («Вернуть») и строку переиспользовали — вернуть на место.
    if (old.track.id != widget.track.id && _removing) {
      _removing = false;
      _dx = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final toRemove = _dx < 0 && _canRemove;
    final color = toRemove
        ? const Color(0xFFB4232A).withValues(alpha: _armed || _removing ? 1 : 0.6)
        : (_armed ? scheme.primary : scheme.primary.withValues(alpha: 0.45));
    final fg = toRemove ? Colors.white : scheme.onPrimary;
    final label = toRemove ? 'Удалить' : 'Следующим';
    final icon = toRemove ? Ic.delete_outline : Ic.queue_play_next;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: _end,
      onHorizontalDragCancel: () => _end(DragEndDetails()),
      child: Stack(children: [
        if (_dx != 0)
          Positioned.fill(
            child: Container(
              color: color,
              alignment: _dx > 0 ? Alignment.centerLeft : Alignment.centerRight,
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Opacity(
                opacity: (_dx.abs() / _trigger).clamp(0.0, 1.0),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, color: fg),
                  if (_dx.abs() > 110) ...[
                    const SizedBox(width: 8),
                    Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
                  ],
                ]),
              ),
            ),
          ),
        Transform.translate(
          offset: Offset(_dx, 0),
          child: ColoredBox(
            color: _dx != 0 ? Theme.of(context).scaffoldBackgroundColor : Colors.transparent,
            child: widget.child,
          ),
        ),
      ]),
    );
  }
}
