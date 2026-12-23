import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../services/offline_service.dart';
import '../services/player_service.dart';
import '../services/soundcloud_source.dart';
import '../services/substitutes.dart';
import '../services/youtube_source.dart';
import 'actions.dart';
import 'theme.dart';
import 'widgets/track_tile.dart' show sourceLabel;

String _time(int? ms) {
  if (ms == null || ms <= 0) return '';
  final s = ms ~/ 1000;
  return ' · ${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// «Другая версия»: трек звучит плохо (перегружен, обрезан) — показываем
/// такие же треки из других мест. Выбранная сразу играет и запоминается
/// на этом устройстве; скачанный трек скачивается заново с неё.
Future<void> pickOtherVersion(BuildContext context, Track track) async {
  final player = context.read<PlayerService>();
  final offline = context.read<OfflineService>();
  final now = player.playbackSources?.pinnedFor(track) ?? track;
  final search = Substitutes(
    soundcloud: context.read<SoundcloudSource>(),
    youtube: context.read<YoutubeSource>(),
  );
  AppActions.toast(context, 'Ищу другие версии «${track.title}»…');
  // Ищем и на YouTube, даже если автоподбор оттуда выключен: выбор за человеком.
  final found = await search.find(track, youtubeAllowed: true, limit: 10, loose: true);
  if (!context.mounted) return;
  bool isNow(Track t) => t.source == now.source && t.uri == now.uri;
  final options = [
    // Уже выбирали другую — даём вернуть исходную.
    if (!isNow(track) && track.source != TrackSource.spotify) track,
    ...found.where((t) => !isNow(t)),
  ];
  if (options.isEmpty) {
    AppActions.toast(
        context,
        search.failed.isEmpty
            ? 'Других версий не нашлось'
            : '${search.failed.join(' и ')} не отвечает — попробуй ещё раз');
    return;
  }
  final choice = await showDialog<Track>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Другая версия'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Нажми — сразу заиграет. Не понравится, открой меню ещё раз и выбери другую.',
                  style: TextStyle(color: HutredTheme.muted)),
              const SizedBox(height: 8),
              for (final o in options)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(o.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                      identical(o, track)
                          ? 'Исходная · ${sourceLabel(o.source)}'
                          : '${Substitutes.isOfficial(track, o) ? 'От исполнителя' : o.artist}'
                              ' · ${sourceLabel(o.source)}${_time(o.durationMs)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  onTap: () => Navigator.of(c).pop(o),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(c).pop(), child: const Text('Отмена')),
      ],
    ),
  );
  if (choice == null) return;
  // Скачан старый звук — он играл бы вместо выбранного.
  final downloaded = offline.isDownloaded(track);
  if (downloaded) await offline.remove(track);
  await player.useSubstitute(track, choice);
  if (downloaded) offline.downloadTrack(track);
}
