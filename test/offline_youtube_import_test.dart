import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hutred/models/track.dart';
import 'package:hutred/services/library_store.dart';
import 'package:hutred/services/offline_service.dart';
import 'package:hutred/services/soundcloud_source.dart';
import 'package:hutred/services/youtube_source.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('YouTube import still plays after cache cleanup and restart', () async {
    final dir = await Directory.systemTemp.createTemp('hutred-offline-test');
    addTearDown(() => dir.delete(recursive: true));
    final messenger = binding.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    const network =
        MethodChannel('dev.fluttercommunity.plus/connectivity_status');
    messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
    messenger.setMockMethodCallHandler(network, (_) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(paths, null);
      messenger.setMockMethodCallHandler(network, null);
    });

    final temporary = await File(dir.uri.resolve('track.m4a').toFilePath())
        .writeAsBytes([1, 2, 3]);
    final store = LibraryStore();
    addTearDown(store.dispose);
    final track = Track(
      id: 'imported',
      title: 'Track',
      artist: 'Artist',
      source: TrackSource.youtube,
      uri: 'abcdefghijk',
      addedAt: DateTime(2026),
    );
    store.addTracks([track]);
    final youtube = _Youtube(temporary);
    final downloads = _Offline(store, youtube);
    await downloads.load();
    await downloads.pin(null, true);
    await downloads.keepYoutubeImports([track]);
    for (var i = 0; i < 100 && downloads.isDownloading(track); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(downloads.audioFor(track), isNotNull);
    await downloads.pin(null, false);
    expect(downloads.audioFor(track), isNotNull);
    downloads.dispose();
    await temporary.delete();

    final restored = _Offline(store, youtube);
    addTearDown(restored.dispose);
    await restored.load();
    expect(await File(restored.audioFor(track)!).readAsBytes(), [1, 2, 3]);
    expect(youtube.requests, 1);
    await restored.remove(track);
    expect(restored.audioFor(track), isNull);
  });
}

class _Offline extends OfflineService {
  _Offline(LibraryStore store, YoutubeSource youtube)
      : super(store: store, youtube: youtube, soundcloud: SoundcloudSource());

  @override
  Future<bool> checkOnline() async => true;
}

class _Youtube extends YoutubeSource {
  _Youtube(this.file);
  final File file;
  int requests = 0;

  @override
  Future<File> cachedAudio(String videoId) async {
    requests++;
    return file;
  }
}
