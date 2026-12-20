import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'relay.dart';

/// Фоновые загрузки на телефоне: качает система (WorkManager на Android,
/// фоновая URLSession на iPhone), поэтому загрузка идёт и со свёрнутым или
/// закрытым приложением. Звук берётся с сервера Hutred по подписанной ссылке
/// (живёт сутки), а сервер заранее начинает готовить эти треки.
class BgDownloads {
  BgDownloads._();

  static const group = 'hutred-offline';
  static bool get supported => Platform.isAndroid || Platform.isIOS;

  static bool _started = false;
  static StreamSubscription<TaskUpdate>? _sub;

  /// Запуск при старте приложения. [onDone] — файл скачан (ключ трека, путь),
  /// [onFailed] — не получилось (попробуем по-старому, пока приложение открыто).
  /// [active] — какие задачи ещё идут в системе (после перезапуска приложения).
  static Future<void> start({
    required Future<void> Function(String key, String path) onDone,
    required void Function(String key) onFailed,
    required void Function(Set<String> keys) active,
  }) async {
    if (!supported || _started) return;
    _started = true;
    try {
      final d = FileDownloader();
      d.configureNotificationForGroup(
        group,
        running: const TaskNotification('Hutred', 'Скачиваю {displayName}'),
        progressBar: true,
      );
      await d.trackTasks();
      _sub = d.updates.listen((u) async {
        if (u is! TaskStatusUpdate || u.task.group != group) return;
        final key = u.task.metaData;
        switch (u.status) {
          case TaskStatus.complete:
            await onDone(key, await u.task.filePath());
            unawaited(d.database.deleteRecordWithId(u.task.taskId));
          case TaskStatus.failed || TaskStatus.notFound || TaskStatus.canceled:
            onFailed(key);
            unawaited(d.database.deleteRecordWithId(u.task.taskId));
          default:
            break;
        }
      });
      await d.start();
      // Что случилось, пока приложение было закрыто.
      final still = <String>{};
      for (final r in await d.database.allRecords(group: group)) {
        final key = r.task.metaData;
        switch (r.status) {
          case TaskStatus.complete:
            await onDone(key, await r.task.filePath());
            await d.database.deleteRecordWithId(r.taskId);
          case TaskStatus.failed || TaskStatus.notFound || TaskStatus.canceled:
            onFailed(key);
            await d.database.deleteRecordWithId(r.taskId);
          default:
            still.add(key);
        }
      }
      if (still.isNotEmpty) active(still);
    } catch (e) {
      debugPrint('[Фоновые загрузки] запуск: $e');
    }
  }

  /// Отдать треки системному загрузчику. items: ключ трека → (вид, id, название,
  /// имя файла). Возвращает ключи, которые удалось поставить в очередь.
  static Future<Set<String>> enqueue(Map<String, (String, String, String, String)> items,
      {required bool wifiOnly}) async {
    final base = HutredRelay.url?.replaceAll(RegExp(r'/+$'), '');
    if (!supported || !_started || base == null || items.isEmpty || !HutredRelay.available) {
      return const {};
    }
    final keys = items.keys.toList();
    List<dynamic> urls;
    try {
      final r = await http
          .post(Uri.parse('$base/sign'),
              headers: {...HutredRelay.headers(const {}), 'Content-Type': 'application/json'},
              body: jsonEncode({
                'items': [for (final k in keys) [items[k]!.$1, items[k]!.$2]]
              }))
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) {
        debugPrint('[Фоновые загрузки] сервер не подписал ссылки: ${r.statusCode} ${r.body}');
        return const {};
      }
      urls = (jsonDecode(r.body) as Map)['urls'] as List;
    } catch (e) {
      debugPrint('[Фоновые загрузки] подпись: $e');
      return const {};
    }
    final ok = <String>{};
    for (var i = 0; i < keys.length && i < urls.length; i++) {
      final path = urls[i];
      if (path is! String) continue;
      final it = items[keys[i]]!;
      final task = DownloadTask(
        url: '$base$path',
        filename: it.$4,
        directory: 'offline',
        baseDirectory: BaseDirectory.applicationSupport,
        group: group,
        updates: Updates.status,
        requiresWiFi: wifiOnly,
        retries: 3,
        allowPause: true,
        metaData: keys[i],
        displayName: it.$3,
      );
      try {
        if (await FileDownloader().enqueue(task)) ok.add(keys[i]);
      } catch (e) {
        debugPrint('[Фоновые загрузки] ${it.$3}: $e');
      }
    }
    return ok;
  }

  /// Расширение по первым байтам файла: сервер мог отдать m4a, mp3 или webm,
  /// а плеер (особенно на iPhone) смотрит на расширение.
  static Future<String> sniffExtension(String path) async {
    try {
      final raf = await File(path).open();
      final b = await raf.read(12);
      await raf.close();
      if (b.length >= 8 && b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70) return 'm4a';
      if (b.length >= 4 && b[0] == 0x1A && b[1] == 0x45 && b[2] == 0xDF && b[3] == 0xA3) return 'webm';
      if (b.length >= 4 && b[0] == 0x4F && b[1] == 0x67 && b[2] == 0x67 && b[3] == 0x53) return 'opus';
      if (b.length >= 3 && b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33) return 'mp3';
      if (b.length >= 2 && b[0] == 0xFF && (b[1] & 0xE0) == 0xE0) return 'mp3';
    } catch (_) {}
    return 'm4a';
  }

  static void dispose() => _sub?.cancel();
}
