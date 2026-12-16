import 'package:flutter/material.dart';

import '../models/track.dart';
import '../services/player_service.dart';
import 'widgets/track_tile.dart' show sourceLabel;

/// Трек не играет из своего источника, а Hutred нашёл его в другом месте:
/// спрашиваем, включить ли оттуда. Сами ничего не подменяем.
class SubstitutePrompt {
  SubstitutePrompt({required this.navigatorKey, required this.player});

  final GlobalKey<NavigatorState> navigatorKey;
  final PlayerService player;

  /// Одно окно за раз: если подряд не играют несколько треков,
  /// не заваливаем вопросами.
  bool _open = false;

  static String _time(int? ms) {
    if (ms == null || ms <= 0) return '';
    final s = ms ~/ 1000;
    return ' · ${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Future<void> offer(Track original, List<Track> options) async {
    final ctx = navigatorKey.currentContext;
    if (ctx == null || _open || options.isEmpty) return;
    _open = true;
    try {
      final from = sourceLabel(original.source);
      // null — закрыли окно (спросим в следующий запуск),
      // original — «Оставить как есть», иначе — выбранная замена.
      final choice = await showDialog<Track>(
        context: ctx,
        builder: (c) => AlertDialog(
          title: Text('«${original.title}» не играет с $from'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(options.length == 1
                    ? 'Нашёлся этот же трек в другом месте. Включить его оттуда? '
                        'Дальше трек будет играть из выбранного источника.'
                    : 'Нашёлся этот же трек в других местах. Выбери, откуда '
                        'включить — дальше трек будет играть оттуда.'),
                const SizedBox(height: 12),
                for (final o in options)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.play_circle_outline_rounded),
                    title: Text(o.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${o.artist} · ${sourceLabel(o.source)}${_time(o.durationMs)}',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.of(c).pop(o),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(c).pop(original),
              child: Text('Оставить $from'),
            ),
          ],
        ),
      );
      if (choice == null) return;
      if (identical(choice, original)) {
        player.declineSubstitute(original);
      } else {
        await player.useSubstitute(original, choice);
      }
    } finally {
      _open = false;
    }
  }
}
