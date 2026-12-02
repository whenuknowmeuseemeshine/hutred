import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/track.dart';
import '../services/cover_service.dart';
import '../services/library_store.dart';
import '../services/meta_clean.dart';
import '../services/player_service.dart';
import '../services/settings_store.dart';
import '../services/spotify_service.dart';

/// Автоматически уточняет сведения о новых треках.
class SpotifyCheck {
  SpotifyCheck({
    required this.covers,
    required this.store,
    required this.settings,
    required this.spotify,
    required this.player,
  }) {
    store.onTracksAdded = _onAdded;
  }

  final CoverService covers;
  final LibraryStore store;
  final SettingsStore settings;
  final SpotifyService spotify;
  final PlayerService player;

  /// Ищет трек в Spotify по очищенным вариантам названия.
  Future<Track?> matchLoose(Track t) async {
    for (final v in MetaClean.variants(t.artist, t.title)) {
      final m = await spotify.bestMatch(
        id: settings.spotifyId,
        secret: settings.spotifySecret,
        artist: v.artist,
        title: v.title,
        durationMs: t.durationMs,
      );
      if (m != null) return m;
    }
    return null;
  }

  /// Подставляет сведения из Spotify сразу многим трекам (без вопросов —
  /// пользователь сам выбрал треки и нажал кнопку). Возвращает число исправленных.
  Future<int> applyAll(
      List<Track> tracks, void Function(int done, int total) progress) async {
    var fixed = 0;
    for (var i = 0; i < tracks.length; i++) {
      progress(i, tracks.length);
      final t = tracks[i];
      // Трек из Spotify и так с точными сведениями.
      if (t.source == TrackSource.spotify) continue;
      try {
        final m = await matchLoose(t);
        if (m != null) {
          _apply(t, m);
          fixed++;
        }
      } catch (e) {
        debugPrint('[Сверка со Spotify] ${t.title}: $e');
        // Spotify попросил подождать — дальше не долбим, остальное потом.
        if (DateTime.now().isBefore(SpotifyService.coolingUntil)) break;
      }
    }
    progress(tracks.length, tracks.length);
    return fixed;
  }

  void _apply(Track t, Track m) {
    final stored = store.byId(t.id) ?? store.findBySource(t.source, t.uri);
    if (stored == null) return;
    // Свой текст (вставленный или подогнанный ИИ) при переименовании не трогаем.
    final changedName =
        (m.title != stored.title || m.artist != stored.artist) &&
            stored.lyricsSource != 'custom' &&
            stored.lyricsSource != 'ai';
    final updated = stored.copyWith(
      title: m.title,
      artist: m.artist,
      album: Track.sameAsTitle(m.album, m.title) ? '' : m.album,
      artworkUrl: m.artworkUrl ?? stored.artworkUrl,
      coverChecked: true,
      // Сведения поменялись — текст ищем заново, уже по точным данным.
      lyrics: changedName ? null : stored.lyrics,
      lyricsSource: changedName ? null : stored.lyricsSource,
    );
    store.updateTrack(updated);
    player.refreshTrack(updated);
  }

  Future<void> _pending = Future<void>.value();

  void _onAdded(List<Track> added) {
    final candidates = added.where((t) =>
        t.source == TrackSource.youtube ||
        t.source == TrackSource.soundcloud ||
        t.source == TrackSource.url);
    _pending = _pending.then((_) async {
      for (final track in candidates) {
        await _check(track);
      }
    });
    unawaited(_pending);
  }

  Future<void> _check(Track imported) async {
    final track = store.byId(imported.id);
    if (track == null ||
        track.coverChecked ||
        track.title != imported.title ||
        track.artist != imported.artist ||
        track.artworkUrl != imported.artworkUrl) {
      return;
    }
    try {
      if (settings.spotifyCheck && settings.hasSpotifyKeys) {
        final match = await matchLoose(track);
        if (match != null) {
          if (store.byId(track.id) == track) _apply(track, match);
          return;
        }
      }
    } catch (e) {
      debugPrint('[Сверка со Spotify] $e');
    }
    try {
      if (settings.geniusCovers &&
          store.byId(track.id) == track &&
          ((track.artworkUrl?.trim().isEmpty ?? true) ||
              (track.source == TrackSource.youtube &&
                  settings.replaceYoutubeCovers))) {
        await covers.fetchFor(track, useSpotify: false);
      }
    } catch (e) {
      debugPrint('[Обложка нового трека] $e');
    }
  }
}
