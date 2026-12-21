import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/playlist.dart';
import '../models/track.dart';
import '../services/account_service.dart';
import '../services/import_service.dart';
import '../services/library_store.dart';
import '../services/offline_service.dart';
import '../services/player_service.dart';
import '../services/soundcloud_source.dart';
import '../services/transfer_service.dart';
import '../services/youtube_source.dart';
import 'theme.dart';
import 'widgets/artwork.dart';
import 'icons.dart';

/// Общие действия: добавление источников, плейлисты, правка треков.
class AppActions {
  static final _importer = ImportService();

  static void toast(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        duration: hutredToastDuration,
        persist: false,
      ));
  }

  /// Нижняя панель «Добавить музыку».
  static Future<void> showAddSheet(BuildContext context) {
    // На компьютере — аккуратное окошко посередине, а не шторка снизу.
    if (MediaQuery.sizeOf(context).width >= 700) return _showAddDialog(context);
    return showModalBottomSheet(
      context: context,
      // Поверх мини-плеера и нижнего меню, а не под ними.
      useRootNavigator: true,
      showDragHandle: true,
      // На низком окне меню прокручивается, а не обрезается.
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Добавить музыку',
                    style:
                        TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(children: [
                _AddOption(
                  icon: Ic.smart_display_outlined,
                  title: 'С YouTube',
                  subtitle: 'Видео или плейлист по ссылке · доступно офлайн',
                  onTap: () {
                    Navigator.pop(sheet);
                    addUrlDialog(context, youtube: true);
                  },
                ),
                _AddOption(
                  icon: Ic.audio_file_outlined,
                  title: ImportService.isDesktop ? 'Файлы или папка' : 'Аудиофайлы',
                  subtitle: ImportService.isDesktop
                      ? 'Отдельные треки или целая папка с подпапками'
                      : 'mp3, flac, m4a, ogg, wav и другие',
                  onTap: () {
                    Navigator.pop(sheet);
                    addFromDevice(context);
                  },
                ),
                _AddOption(
                  icon: Ic.link,
                  title: 'По ссылке',
                  subtitle: 'SoundCloud, Spotify, mp3, интернет-радио',
                  onTap: () {
                    Navigator.pop(sheet);
                    addUrlDialog(context);
                  },
                ),
              ]),
            ),
            const SizedBox(height: 8),
          ],
        )),
      ),
    );
  }

  static Future<void> _showAddDialog(BuildContext context) {
    Widget option(BuildContext d, IconData icon, String title, String sub, VoidCallback go) =>
        _AddOption(icon: icon, title: title, subtitle: sub, onTap: () {
          Navigator.pop(d);
          go();
        });
    return showDialog(
      context: context,
      barrierColor: Colors.black54,
      builder: (d) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('Добавить музыку', style: HutredStyle.of(d).display(22)),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    iconSize: 20,
                    onPressed: () => Navigator.pop(d),
                    icon: Icon(Ic.close_rounded),
                  ),
                ]),
                const SizedBox(height: 4),
                option(d, Ic.smart_display_outlined, 'С YouTube',
                    'Видео или плейлист по ссылке · доступно офлайн',
                    () => addUrlDialog(context, youtube: true)),
                option(d, Ic.folder_open_rounded, 'Файлы или папка',
                    'Отдельные треки или целая папка с подпапками',
                    () => addFromDevice(context)),
                option(d, Ic.link_rounded, 'По ссылке',
                    'SoundCloud, Spotify, mp3, интернет-радио',
                    () => addUrlDialog(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Подписка на плейлист по ссылке hutred://playlist/… — он появится
  /// в плейлистах и будет обновляться, когда автор его меняет.
  static Future<void> importSharedPlaylist(BuildContext context, String link) async {
    final store = context.read<LibraryStore>();
    final acc = context.read<AccountService>();
    toast(context, 'Загружаю плейлист…');
    try {
      final sp = await acc.fetchSharedPlaylist(link);
      if (!context.mounted) return;
      if (sp.id.isNotEmpty && store.playlistById(sp.id) != null) {
        toast(context, 'Это твой плейлист');
        return;
      }
      store.followPlaylist(
        followId: sp.id,
        name: sp.name,
        description: sp.description,
        cover: sp.cover,
        owner: sp.owner.isEmpty ? null : sp.owner,
        tracks: sp.tracks,
      );
      toast(context, '«${sp.name}» теперь в твоих плейлистах');
    } catch (e) {
      if (context.mounted) toast(context, '$e'.replaceFirst('Exception: ', ''));
    }
  }

  static Future<void> addFiles(BuildContext context) async {
    final store = context.read<LibraryStore>();
    try {
      final tracks = await _importer.pickFiles();
      if (tracks.isEmpty || !context.mounted) return;
      final n = store.addTracks(tracks);
      toast(context, n == 0 ? 'Эти треки уже в медиатеке' : 'Добавлено: ${tracksWord(n)}');
    } catch (e) {
      if (context.mounted) toast(context, 'Не удалось открыть файлы: $e');
    }
  }

  static Future<void> addFolder(BuildContext context) async {
    final store = context.read<LibraryStore>();
    try {
      final tracks = await _importer.pickFolder();
      if (!context.mounted) return;
      if (tracks.isEmpty) {
        toast(context, 'В папке не нашлось аудиофайлов');
        return;
      }
      final n = store.addTracks(tracks);
      toast(context, 'Добавлено: ${tracksWord(n)}');
    } catch (e) {
      if (context.mounted) toast(context, 'Не удалось прочитать папку: $e');
    }
  }

  /// Одна кнопка для файлов и папок: на компьютере спрашиваем, что именно.
  static Future<void> addFromDevice(BuildContext context) async {
    if (!ImportService.isDesktop) return addFiles(context);
    final choice = await showDialog<String>(
      context: context,
      builder: (d) => SimpleDialog(
        title: const Text('Добавить с компьютера'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(d, 'files'),
            child: ListTile(
              leading: Icon(Ic.audio_file_outlined),
              title: Text('Файлы'),
              subtitle: Text('Выбрать один или несколько треков'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(d, 'folder'),
            child: ListTile(
              leading: Icon(Ic.folder_open_outlined),
              title: Text('Папку'),
              subtitle: Text('Все треки из неё и подпапок'),
            ),
          ),
        ],
      ),
    );
    if (!context.mounted) return;
    if (choice == 'files') await addFiles(context);
    if (choice == 'folder') await addFolder(context);
  }

  static Future<void> addUrlDialog(BuildContext context,
      {String initial = '', bool youtube = false}) async {
    final ctrl = TextEditingController(text: initial);
    final url = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(youtube ? 'Добавить с YouTube' : 'Добавить по ссылке'),
        content: SizedBox(
          width: 460,
          child: TextField(
            // Ровная строка: буквы не прыгают при наборе.
            strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
            controller: ctrl,
            autofocus: true,
            decoration: InputDecoration(
              hintText: youtube
                  ? 'https://youtube.com/watch?v=…'
                  : 'https://…',
              helperText: youtube
                  ? 'Видео, плейлист или трек с music.youtube.com. '
                      'Треки скачаются для офлайн-прослушивания.'
                  : 'YouTube, прямая ссылка на аудио или поток радио',
              helperMaxLines: 2,
            ),
            onSubmitted: (v) => Navigator.pop(d, v.trim()),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(d, ctrl.text.trim()),
              child: const Text('Добавить')),
        ],
      ),
    );
    if (url == null || url.isEmpty || !context.mounted) return;
    if (youtube && !YoutubeSource.isYoutubeUrl(url)) {
      toast(context, 'Это не ссылка на YouTube');
      return;
    }
    await addUrl(context, url);
  }

  /// Ссылка Spotify: читаем список треков и ищем каждый на SoundCloud/YouTube.
  static Future<void> _addFromSpotify(BuildContext context, String url) async {
    final transfer = context.read<TransferService>();
    toast(context, 'Ищу треки из Spotify на SoundCloud и YouTube…');
    await transfer.start(url);
    if (!context.mounted) return;
    if (transfer.error != null && transfer.foundCount == 0) {
      toast(context, transfer.error!);
      transfer.reset();
      return;
    }
    final single = transfer.items.length == 1;
    // Плейлист по ссылке сразу привязываем к оригиналу: обновится вместе с ним.
    final r = transfer.save(
        playlistName: single ? null : transfer.suggestedName, keepSynced: !single);
    final missed = transfer.items.length - transfer.foundCount;
    final notice = transfer.notice;
    transfer.reset();
    final msg = r.added == 0 && missed == 0
        ? 'Уже в медиатеке'
        : [
            if (r.playlist != null) 'Плейлист «${r.playlist}»',
            'добавлено: ${tracksWord(r.added)}',
            if (missed > 0) 'не нашлось: $missed',
          ].join(', ');
    toast(context, notice == null ? msg : '$msg. $notice');
  }

  static Future<void> addUrl(BuildContext context, String url) async {
    final store = context.read<LibraryStore>();
    // Плейлист, которым поделился друг.
    if (url.trim().startsWith(AccountService.playlistLinkPrefix)) {
      await importSharedPlaylist(context, url);
      return;
    }
    final yt = context.read<YoutubeSource>();
    final offline = context.read<OfflineService>();
    final fromYoutube = YoutubeSource.isYoutubeUrl(url);
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      toast(context, 'Это не похоже на ссылку');
      return;
    }
    // Spotify сам звук не отдаёт: находим эти треки на SoundCloud/YouTube.
    if (uri.host.contains('spotify.com') || url.startsWith('spotify:')) {
      await _addFromSpotify(context, url);
      return;
    }
    toast(context, 'Загружаю…');
    try {
      List<Track> tracks;
      if (SoundcloudSource.isSoundcloudUrl(url)) {
        tracks = await context.read<SoundcloudSource>().fromUrl(url);
      } else if (fromYoutube) {
        tracks = YoutubeSource.isPlaylistUrl(url)
            ? await yt.fromPlaylistUrl(url)
            : [await yt.fromVideoUrl(url)];
      } else {
        tracks = [_importer.trackFromUrl(url)];
      }
      if (!context.mounted) return;
      final n = store.addTracks(tracks);
      if (fromYoutube && tracks.isNotEmpty) {
        await offline.keepYoutubeImports(tracks);
        if (!context.mounted) return;
        toast(context, tracks.every(offline.isDownloaded)
            ? 'Треки доступны офлайн'
            : 'Треки в медиатеке. Скачиваю для офлайна…');
        return;
      }
      toast(
          context,
          n == 0
              ? 'Уже в медиатеке'
              : n == 1
                  ? 'Добавлено: «${tracks.first.title}»'
                  : 'Добавлено: ${tracksWord(n)}');
    } catch (e) {
      if (!context.mounted) return;
      final msg = e.toString();
      if (msg.contains('VideoUnavailable') || msg.contains('unavailable')) {
        toast(
            context,
            'YouTube не отдал это видео — оно может быть приватным, 18+ '
            'или удалённым. Если в браузере открывается, попробуй ещё раз '
            'через минуту');
      } else {
        toast(context, 'Не удалось добавить: $msg');
      }
    }
  }

  /// Добавить трек в медиатеку, если его там ещё нет. Возвращает трек из медиатеки.
  /// like: false — без ♥ (например, когда трек кладут в плейлист).
  static Track ensureInLibrary(BuildContext context, Track t, {bool? like}) {
    final store = context.read<LibraryStore>();
    final existing = store.findBySource(t.source, t.uri);
    if (existing != null) return existing;
    store.addTracks([t], like: like);
    return t;
  }

  /// Выбор плейлиста: поиск, обложки, кружок-галочка у тех, где трек уже есть.
  /// На телефоне — шторка, на компьютере — окно. Возвращает id или '__new__'.
  static Future<String?> _pickPlaylist(BuildContext context,
      {required String title, Track? track}) {
    final picker = _PlaylistPicker(title: title, track: track);
    if (!HutredTheme.desktop) {
      return showModalBottomSheet<String>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
            child: picker),
      );
    }
    return showDialog<String>(
      context: context,
      builder: (_) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440, maxHeight: 560),
          child: Padding(padding: const EdgeInsets.only(top: 18), child: picker),
        ),
      ),
    );
  }

  static Future<void> addToPlaylistDialog(
      BuildContext context, Track track) async {
    final store = context.read<LibraryStore>();
    final choice = await _pickPlaylist(context, title: 'Добавить в плейлист', track: track);
    if (choice == null || !context.mounted) return;
    var pid = choice;
    if (choice == '__new__') {
      final name = await askText(context,
          title: 'Новый плейлист', hint: 'Название', action: 'Создать');
      if (name == null || !context.mounted) return;
      pid = store.createPlaylist(name).id;
    }
    // В медиатеку — только теперь (отменили — ничего не добавляем) и без лайка.
    final t = ensureInLibrary(context, track, like: false);
    final n = store.addToPlaylist(pid, [t.id]);
    final p = store.playlistById(pid);
    toast(context,
        n == 0 ? 'Уже есть в «${p?.name}»' : 'Добавлено в «${p?.name}»');
  }

  /// Добавить сразу много треков в плейлист (выбор в медиатеке).
  static Future<void> addManyToPlaylistDialog(
      BuildContext context, List<Track> tracks) async {
    final store = context.read<LibraryStore>();
    final choice =
        await _pickPlaylist(context, title: 'Добавить ${tracksWord(tracks.length)} в плейлист');
    if (choice == null || !context.mounted) return;
    var pid = choice;
    if (choice == '__new__') {
      final name = await askText(context,
          title: 'Новый плейлист', hint: 'Название', action: 'Создать');
      if (name == null || !context.mounted) return;
      pid = store.createPlaylist(name).id;
    }
    final n = store.addToPlaylist(pid, tracks.map((t) => t.id));
    final p = store.playlistById(pid);
    toast(context, 'В «${p?.name}» добавлено: ${tracksWord(n)}');
  }

  static Future<String?> askText(
    BuildContext context, {
    required String title,
    String hint = '',
    String initial = '',
    String action = 'Сохранить',
  }) {
    final ctrl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: TextField(
          // Ровная строка: буквы не прыгают при наборе.
          strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (v) => Navigator.pop(d, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(d, ctrl.text),
              child: Text(action)),
        ],
      ),
    );
  }

  static Future<void> editTrackDialog(BuildContext context, Track t) async {
    final store = context.read<LibraryStore>();
    final player = context.read<PlayerService>();
    final account = context.read<AccountService>();
    final title = TextEditingController(text: t.title);
    final artist = TextEditingController(text: t.artist);
    final album = TextEditingController(text: t.shownAlbum);
    // Обложка: новая картинка с диска (путь) или null — убрать.
    String? pickedCover;
    var removeCover = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(builder: (d, setState) => AlertDialog(
        title: const Text('Сведения о треке'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Artwork(
                    track: t.copyWith(
                        artworkUrl: removeCover ? null : (pickedCover ?? t.artworkUrl)),
                    size: 96,
                    radius: 8,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: () async {
                            final res =
                                await FilePicker.platform.pickFiles(type: FileType.image);
                            final path = res?.files.single.path;
                            if (path != null) {
                              setState(() {
                                pickedCover = path;
                                removeCover = false;
                              });
                            }
                          },
                          icon: Icon(Ic.image_outlined),
                          label: const Text('Выбрать обложку'),
                        ),
                        if (!removeCover && (pickedCover ?? t.artworkUrl) != null)
                          TextButton(
                            onPressed: () => setState(() {
                              pickedCover = null;
                              removeCover = true;
                            }),
                            child: const Text('Убрать обложку'),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                  // Ровная строка: буквы не прыгают при наборе.
                  strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
                  controller: title,
                  decoration: const InputDecoration(labelText: 'Название')),
              const SizedBox(height: 10),
              TextField(
                  // Ровная строка: буквы не прыгают при наборе.
                  strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
                  controller: artist,
                  decoration: const InputDecoration(labelText: 'Исполнитель')),
              const SizedBox(height: 10),
              TextField(
                  // Ровная строка: буквы не прыгают при наборе.
                  strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
                  controller: album,
                  decoration: const InputDecoration(labelText: 'Альбом')),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Сохранить')),
        ],
      )),
    );
    if (ok != true) return;
    String? cover = t.artworkUrl;
    if (removeCover) cover = null;
    if (pickedCover != null) {
      try {
        cover = await account.saveCover(pickedCover!, t.id);
      } catch (_) {
        cover = pickedCover;
      }
    }
    final coverChanged = cover != t.artworkUrl;
    final updated = t.copyWith(
      artworkUrl: cover,
      title: title.text.trim().isEmpty ? t.title : title.text.trim(),
      artist: artist.text.trim().isEmpty ? t.artist : artist.text.trim(),
      album: album.text.trim(),
      // Метаданные поменялись — текст ищем заново.
      lyrics: (title.text.trim() != t.title || artist.text.trim() != t.artist)
          ? null
          : t.lyrics,
      lyricsSource:
          (title.text.trim() != t.title || artist.text.trim() != t.artist)
              ? null
              : t.lyricsSource,
      // Свою обложку автоматический поиск больше не заменит.
      coverChecked: coverChanged
          ? true
          : ((title.text.trim() != t.title || artist.text.trim() != t.artist)
              ? false
              : t.coverChecked),
    );
    store.updateTrack(updated, manual: true);
    player.refreshTrack(updated);
  }

  static Future<bool> confirm(BuildContext context,
      {required String title, required String body, String action = 'Удалить'}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: Text(action)),
        ],
      ),
    );
    return ok == true;
  }
}


/// Строчка в окошке «Добавить музыку» на компьютере.
class _AddOption extends StatefulWidget {
  const _AddOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  State<_AddOption> createState() => _AddOptionState();
}

/// Пункт «Добавить музыку» в духе Spotify: значок без подложки,
/// крупное название, подпись и стрелка; подсветка при наведении и нажатии.
class _AddOptionState extends State<_AddOption> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final st = HutredStyle.of(context);
    final bg = Colors.white.withValues(alpha: _down ? 0.10 : _hover ? 0.06 : 0);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = _down = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTap: () {
          setState(() => _down = false);
          widget.onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(st.sharp ? 0 : 14),
          ),
          child: Row(children: [
            // Просто значок, без круглой плашки.
            SizedBox(
              width: 30,
              child: Icon(widget.icon, size: 24, color: const Color(0xFFE0E0E0)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.title,
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(widget.subtitle,
                      style: const TextStyle(fontSize: 13, color: HutredTheme.muted, height: 1.3)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Ic.chevron_right, size: 20, color: HutredTheme.muted),
          ]),
        ),
      ),
    );
  }
}


/// Список плейлистов для «Добавить в плейлист».
class _PlaylistPicker extends StatefulWidget {
  const _PlaylistPicker({required this.title, this.track});
  final String title;
  final Track? track;

  @override
  State<_PlaylistPicker> createState() => _PlaylistPickerState();
}

class _PlaylistPickerState extends State<_PlaylistPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final t = widget.track;
    final saved = t == null ? null : store.byId(t.id) ?? store.findBySource(t.source, t.uri);
    final lists = [
      for (final p in store.playlists)
        if (!p.isFollowed && (_q.isEmpty || p.name.toLowerCase().contains(_q.toLowerCase()))) p,
    ];
    final st = HutredStyle.of(context);
    Widget row({required Widget leading, required String title, String? sub, bool has = false, bool check = true, required VoidCallback onTap}) =>
        _PickRow(
          onTap: onTap,
          child: Row(children: [
            SizedBox.square(dimension: 44, child: leading),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                if (sub != null)
                  Text(sub, style: const TextStyle(fontSize: 13, color: HutredTheme.muted)),
              ]),
            ),
            if (t != null && check)
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: st.sharp ? BoxShape.rectangle : BoxShape.circle,
                  color: has ? HutredTheme.text : Colors.transparent,
                  border: has ? null : Border.all(color: const Color(0xFF6A6A6A), width: 1.5),
                ),
                child: has ? const Icon(Icons.check_rounded, size: 15, color: Colors.black) : null,
              ),
          ]),
        );
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 12, 10),
        child: Row(children: [
          Expanded(child: Text(widget.title, style: st.display(20))),
          if (HutredTheme.desktop)
            IconButton(
              tooltip: 'Закрыть',
              iconSize: 20,
              onPressed: () => Navigator.pop(context),
              icon: Icon(Ic.close_rounded),
            ),
        ]),
      ),
      if (store.playlists.length > 6)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            // Ровная строка: буквы не прыгают при наборе.
            strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
            onChanged: (v) => setState(() => _q = v.trim()),
            decoration: InputDecoration(
              hintText: 'Найти плейлист',
              prefixIcon: Icon(Ic.search, size: 20),
              isDense: true,
            ),
          ),
        ),
      Flexible(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          children: [
            row(
              leading: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF2A2A2A),
                  borderRadius: BorderRadius.circular(st.sharp ? 0 : 6),
                ),
                child: Icon(Ic.add, color: HutredTheme.text),
              ),
              title: 'Новый плейлист',
              check: false,
              onTap: () => Navigator.pop(context, '__new__'),
            ),
            for (final p in lists)
              row(
                leading: _Cover(playlist: p),
                title: p.name,
                sub: tracksWord(p.trackIds.length),
                has: saved != null && p.trackIds.contains(saved.id),
                onTap: () => Navigator.pop(context, p.id),
              ),
          ],
        ),
      ),
    ]);
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.playlist});
  final Playlist playlist;

  @override
  Widget build(BuildContext context) {
    final store = context.read<LibraryStore>();
    final tracks = store.tracksOf(playlist);
    final cover = playlist.cover;
    final r = BorderRadius.circular(HutredStyle.of(context).sharp ? 0 : 6);
    if (cover != null && cover.isNotEmpty) {
      return ClipRRect(
        borderRadius: r,
        child: Image(image: artworkProvider(cover), fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Artwork(track: tracks.isEmpty ? null : tracks.first)),
      );
    }
    final withArt = tracks.where((t) => t.artworkUrl != null).take(4).toList();
    if (withArt.length < 4) {
      return Artwork(track: withArt.isNotEmpty ? withArt.first : (tracks.isEmpty ? null : tracks.first));
    }
    return ClipRRect(
      borderRadius: r,
      child: GridView.count(
        crossAxisCount: 2,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [for (final t in withArt) Artwork(track: t, radius: 0)],
      ),
    );
  }
}

class _PickRow extends StatefulWidget {
  const _PickRow({required this.child, required this.onTap});
  final Widget child;
  final VoidCallback onTap;

  @override
  State<_PickRow> createState() => _PickRowState();
}

class _PickRowState extends State<_PickRow> {
  bool _hover = false, _down = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = _down = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: (_) => setState(() => _down = true),
          onTapUp: (_) => setState(() => _down = false),
          onTapCancel: () => setState(() => _down = false),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: _down ? 0.08 : _hover ? 0.05 : 0),
              borderRadius: BorderRadius.circular(10),
            ),
            child: widget.child,
          ),
        ),
      );
}
