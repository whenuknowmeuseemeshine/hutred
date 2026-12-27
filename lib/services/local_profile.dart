import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Личные данные на устройстве — у каждого аккаунта свои.
///
/// Раньше «Моя волна», история поиска, «Недавно играли», очередь и итоги
/// года лежали в одном файле на всё устройство: новый аккаунт на том же
/// компьютере получал вкус предыдущего. Теперь файл — с id аккаунта.
class LocalProfile {
  static final String _sep = Platform.pathSeparator;

  static String tag(String? userId) => userId ?? 'guest';

  /// Чьи старые общие данные: их отдаём одному аккаунту — тому, у кого на
  /// этом устройстве самая большая медиатека. Остальные начинают с чистого.
  static Future<bool> ownsLegacy(String? userId) async {
    final dir = await getApplicationSupportDirectory();
    return ownsLegacyIn(dir, userId);
  }

  @visibleForTesting
  static Future<bool> ownsLegacyIn(Directory dir, String? userId) async {
    final mine = userId == null ? 'library.json' : 'library_$userId.json';
    final re = RegExp(r'^library(_[0-9a-f-]+)?\.json$');
    String? best;
    var bestSize = 0;
    await for (final e in dir.list()) {
      if (e is! File) continue;
      final name = e.path.split(_sep).last;
      if (!re.hasMatch(name)) continue;
      final size = await e.length();
      if (size > bestSize || (size == bestSize && name == mine)) {
        best = name;
        bestSize = size;
      }
    }
    return best == null || best == mine;
  }

  /// Личный файл аккаунта: `wave` → `wave_<id>.json`. Старый общий `wave.json`
  /// один раз копируется владельцу (сам остаётся — на случай возврата на
  /// прошлую версию).
  static Future<File> file(String base, String? userId) async {
    final dir = await getApplicationSupportDirectory();
    return fileIn(dir, base, userId);
  }

  @visibleForTesting
  static Future<File> fileIn(Directory dir, String base, String? userId) async {
    await dir.create(recursive: true);
    final f = File('${dir.path}$_sep${base}_${tag(userId)}.json');
    if (await f.exists()) return f;
    final legacy = File('${dir.path}$_sep$base.json');
    final claimed = File('${dir.path}$_sep$base.claimed');
    if (await legacy.exists() && !await claimed.exists() && await ownsLegacyIn(dir, userId)) {
      await legacy.copy(f.path);
      await claimed.writeAsString(tag(userId));
    }
    return f;
  }
}
