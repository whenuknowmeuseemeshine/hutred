import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/library_store.dart';
import '../../services/player_service.dart';
import '../../services/settings_store.dart';
import '../screens/now_playing_screen.dart';
import '../screens/artist_screen.dart';
import '../../services/device_sync.dart';
import 'devices.dart';
import '../theme.dart';
import '../../models/track.dart';
import 'artwork.dart';
import 'track_tile.dart';
import 'controls.dart';
import 'like_buttons.dart';
import '../icons.dart';

/// Мини-плеер внизу экрана. Нажатие открывает полноэкранный плеер.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerService>();
    final store = context.watch<LibraryStore>();
    final sync = context.watch<DeviceSync>();
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 800;
    // Здесь тихо, а музыка играет на другом моём устройстве — показываем пульт.
    if (sync.remoteMode) return wide ? const RemoteBar() : const RemoteMini();
    final current = player.current;
    if (current == null) return const SizedBox.shrink();
    final track = store.byId(current.id) ?? current;
    final tint = context.watch<SettingsStore>().tintFromCover
        ? Artwork.tint(track)
        : Theme.of(context).colorScheme.primary;
    // На компьютере — широкая панель в три части, как в настольных плеерах.
    if (wide) return PlayerBar(track: track);

    final style = HutredStyle.of(context);
    final scheme = Theme.of(context).colorScheme;
    final phoneMono = style.mono && !HutredTheme.desktop;
    // Мини-плеер — отдельная плашка над нижним меню (у «Резкого» — без скруглений).
    final radius = BorderRadius.circular(style.sharp ? 0 : style.glass ? 18 : 10);
    final progress = StreamBuilder<Duration>(
      stream: player.visualPositionStream,
      builder: (context, snap) {
        final dur = player.duration?.inMilliseconds ?? 0;
        final pos = snap.data?.inMilliseconds ?? 0;
        return LinearProgressIndicator(
          value: dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0,
          minHeight: 2,
          backgroundColor: Colors.white12,
          color: style.sharp ? scheme.primary : Colors.white,
        );
      },
    );
    return Padding(
      padding: style.sharp ? EdgeInsets.zero : EdgeInsets.fromLTRB(style.glass ? 10 : 8, 0, style.glass ? 10 : 8, style.glass ? 8 : 6),
      child: Material(
      color: style.glass
          ? const Color(0xFF0C3B3D).withValues(alpha: 0.72)
          : style.sharp
              ? scheme.surface
              : Color.alphaBlend(
                  tint.withValues(alpha: phoneMono ? 0.12 : 0.18),
                  phoneMono ? scheme.surface : scheme.surfaceContainerHighest,
                ),
      shape: style.sharp
          ? const Border(top: BorderSide(color: Color(0xFF222222)))
          : RoundedRectangleBorder(
              borderRadius: radius,
              side: style.mono
                  ? BorderSide.none
                  : BorderSide(color: Colors.white.withValues(alpha: 0.14)),
            ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => NowPlayingScreen.open(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
              child: Row(
                children: [
                  Hero(
                    tag: 'artwork-mini',
                    child: TrackContextMenu(
                        track: track,
                        child: Artwork(
                            track: track,
                            size: 46,
                            radius: style.sharp ? 0 : style.glass ? 12 : 4)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        // На телефоне нажатие на исполнителя открывает плеер,
                        // а не карточку исполнителя.
                        Row(children: [
                          if (player.error == null && player.isRecommended(track)) const SmartMark(),
                          Flexible(child:                         GestureDetector(
                          child: Text(
                          player.error ??
                              (player.isRecommended(track)
                                  ? '${track.artist} · Умное перемешивание'
                                  : track.artist),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: player.error != null
                                ? Theme.of(context).colorScheme.error
                                : HutredTheme.muted,
                          ),
                        ),
                        )),
                        ]),
                      ],
                    ),
                  ),
                  const DevicesButton(),
                  if (HutredTheme.desktop && width >= 380) LikeButtons(track: track),
                  // Пока грузится, кнопка остаётся кнопкой: нажал — пауза.
                  style.mono
                          ? IconButton(
                              tooltip: player.wantsPlay ? 'Пауза' : 'Играть',
                              iconSize: 32,
                              onPressed: player.togglePlay,
                              icon: SizedBox.square(
                                dimension: 32,
                                child: Center(
                                  child: PlayGlyph(
                                    loading: player.showLoading,
                                    child: SwapIcon(player.wantsPlay
                                        ? Ic.pause_rounded
                                        : Ic.play_arrow_rounded),
                                  ),
                                ),
                              ),
                            )
                          // Стекло — белый круг, Резкий — квадрат цвета акцента.
                          : Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: Material(
                                color: style.glass ? Colors.white : scheme.primary,
                                shape: style.glass ? const CircleBorder() : const RoundedRectangleBorder(),
                                child: InkWell(
                                  customBorder: style.glass ? const CircleBorder() : const RoundedRectangleBorder(),
                                  onTap: player.togglePlay,
                                  child: SizedBox.square(
                                    dimension: 44,
                                    child: Center(
                                      child: PlayGlyph(
                                        loading: player.showLoading,
                                        ringColor: style.glass
                                            ? const Color(0xFF06221F)
                                            : HutredTheme.onAccent(scheme.primary),
                                        child: Icon(
                                          player.wantsPlay ? Ic.pause_rounded : Ic.play_arrow_rounded,
                                          color: style.glass
                                              ? const Color(0xFF06221F)
                                              : HutredTheme.onAccent(scheme.primary),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                  IconButton(
                    tooltip: 'Следующий',
                    onPressed: player.next,
                    icon: Icon(Ic.skip_next_rounded),
                  ),
                ],
              ),
            ),
            progress,
            const DevicesStrip(),
          ],
        ),
      ),
      ),
    );
  }
}

/// Нижняя панель на компьютере: слева трек, в центре управление и
/// перемотка, справа текст, очередь и громкость.
class PlayerBar extends StatelessWidget {
  const PlayerBar({super.key, required this.track, this.inFullScreen = false});
  final Track track;

  /// Внутри полноэкранного плеера: прозрачный фон, кнопка «свернуть».
  final bool inFullScreen;

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerService>();
    final scheme = Theme.of(context).colorScheme;
    final settings = context.watch<SettingsStore>();

    final style = HutredStyle.of(context);
    // «Стекло»: панель парит над страницей; остальные — во всю ширину с линией сверху.
    final floating = style.glass && !inFullScreen;
    final bar = Material(
      color: inFullScreen
          ? Colors.black.withValues(alpha: 0.25)
          : floating
              ? const Color(0xFF14121F).withValues(alpha: 0.72)
              : Theme.of(context).canvasColor,
      shape: floating
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.1)))
          : null,
      clipBehavior: floating ? Clip.antiAlias : Clip.none,
      child: Container(
        height: floating ? 80 : (style.sharp ? 92 : 84),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: floating
            ? null
            : BoxDecoration(
                border: Border(
                    top: BorderSide(
                        color: Colors.white.withValues(alpha: style.sharp ? 0.14 : 0.07))),
              ),
        child: LayoutBuilder(builder: (context, box) {
          // Равные боковины держат перемотку по центру. Оставляем справа
          // место для кнопок и громкости даже рядом с боковой навигацией.
          final sideWidth = (box.maxWidth * 0.3).clamp(240.0, double.infinity);
          return Row(
            children: [
              // Слева: обложка, название, сердечко.
              SizedBox(
                width: sideWidth,
                child: InkWell(
                  onTap: inFullScreen ? null : () => NowPlayingScreen.open(context),
                  borderRadius: BorderRadius.circular(6),
                  child: Row(
                    children: [
                      TrackContextMenu(
                        track: track,
                        child: Hero(
                            tag: 'artwork-mini', child: Artwork(track: track, size: 52, radius: 6)),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 2),
                            Row(mainAxisSize: MainAxisSize.min, children: [
                            if (player.error == null && player.isRecommended(track)) const SmartMark(),
                            Flexible(child: MouseRegion(
                              cursor: player.error == null ? SystemMouseCursors.click : MouseCursor.defer,
                              child: GestureDetector(
                                // На телефоне нажатие на бар открывает плеер, а не исполнителя.
                                onTap: player.error != null || !HutredTheme.desktop
                                    ? null
                                    : () => openArtist(context, track.artist),
                                child: Text(
                                    player.error ??
                                        (player.isRecommended(track)
                                            ? '${track.artist} · Умное перемешивание'
                                            : track.artist),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: player.error != null
                                            ? scheme.error
                                            : HutredTheme.muted)),
                              ),
                            )),
                            ]),
                          ],
                        ),
                      ),
                      LikeButtons(track: track, size: 20),
                    ],
                  ),
                ),
              ),
              // Центр: кнопки и перемотка.
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          height: 48,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: TransportControls(big: false, compact: true),
                          ),
                        ),
                        SeekBar(compact: true),
                      ],
                    ),
                  ),
                ),
              ),
              // Справа: текст, очередь, громкость.
              SizedBox(
                width: sideWidth,
                child: LayoutBuilder(builder: (context, box) {
                  const lyricsLabel = 'Текст';
                  const coverLabel = 'Обложка';
                  const queueLabel = 'Очередь';
                  const volumeWidth = 150.0;
                  const volumeGap = 4.0;
                  var panelsWidth = 3 * kMinInteractiveDimension;
                  if (style.glass || style.mono) {
                    final labelStyle = Theme.of(context).textTheme.bodyMedium!
                        .merge(_PanelToggle.labelStyle);
                    panelsWidth = 0;
                    for (final label in [lyricsLabel, coverLabel, queueLabel]) {
                      panelsWidth += 30 + TextPainter.computeWidth(
                        text: TextSpan(text: label, style: labelStyle),
                        textDirection: Directionality.of(context),
                        textScaler: MediaQuery.textScalerOf(context),
                      );
                    }
                  }
                  final regularWidth = panelsWidth + kMinInteractiveDimension +
                      volumeGap + volumeWidth;
                  final compact = box.maxWidth < regularWidth;
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      // Текст, обложка, очередь: в полноэкранном плеере прячут/показывают
                      // свою часть, снаружи — открывают плеер с ней.
                      _PanelToggle(
                        label: lyricsLabel,
                        icon: Ic.lyrics_outlined,
                        compact: compact,
                        on: settings.fullscreenLyrics && inFullScreen,
                        onTap: () {
                          if (inFullScreen) {
                            settings.fullscreenLyrics = !settings.fullscreenLyrics;
                          } else {
                            settings.fullscreenLyrics = true;
                            NowPlayingScreen.open(context);
                          }
                        },
                      ),
                      _PanelToggle(
                        label: coverLabel,
                        icon: Ic.album_outlined,
                        compact: compact,
                        on: settings.fullscreenCover && inFullScreen,
                        onTap: () {
                          if (inFullScreen) {
                            settings.fullscreenCover = !settings.fullscreenCover;
                          } else {
                            settings.fullscreenCover = true;
                            NowPlayingScreen.open(context);
                          }
                        },
                      ),
                      _PanelToggle(
                        label: queueLabel,
                        icon: Ic.queue_music,
                        compact: compact,
                        on: settings.queuePanel && inFullScreen,
                        onTap: () {
                          if (inFullScreen) {
                            settings.queuePanel = !settings.queuePanel;
                          } else {
                            settings.queuePanel = true;
                            NowPlayingScreen.open(context);
                          }
                        },
                      ),
                      if (compact)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 36),
                          child: const DevicesButton(),
                        )
                      else
                        const DevicesButton(),
                      const SizedBox(width: volumeGap),
                      Flexible(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: volumeWidth),
                          child: VolumeSlider(compact: compact),
                        ),
                      ),
                    ],
                  );
                }),
              ),
            ],
          );
        }),
      ),
    );
    final withStrip = inFullScreen
        ? bar
        : Column(mainAxisSize: MainAxisSize.min, children: [
            const DevicesStrip(align: MainAxisAlignment.end),
            bar,
          ]);
    return floating ? Padding(padding: const EdgeInsets.only(top: 12), child: withStrip) : withStrip;
  }
}

/// Кнопка панели плеера: у «Стекла» — капсула со словом, у остальных — значок.
class _PanelToggle extends StatelessWidget {
  const _PanelToggle({
    required this.label,
    required this.icon,
    required this.on,
    required this.onTap,
    required this.compact,
  });
  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback onTap;
  final bool compact;
  static const labelStyle = TextStyle(fontSize: 12, fontWeight: FontWeight.w700);

  @override
  Widget build(BuildContext context) {
    final style = HutredStyle.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    // «Моно», как в макете: просто слова, включённое — белое.
    if (style.mono && !compact) {
      return Tooltip(
        message: on ? 'Скрыть: ${label.toLowerCase()}' : label,
        child: GestureDetector(
          onTap: onTap,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
              child: Text(label,
                  style: labelStyle.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: on ? Colors.white : const Color(0xFFA3A3A3))),
            ),
          ),
        ),
      );
    }
    if (style.glass && !compact) {
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Material(
          color: on ? accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.07),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(label,
                  style: labelStyle.copyWith(
                      color: on ? Colors.white : const Color(0xFFD6D6E2))),
            ),
          ),
        ),
      );
    }
    final button = IconButton(
      tooltip: on ? 'Скрыть: ${label.toLowerCase()}' : label,
      isSelected: on,
      onPressed: onTap,
      icon: Icon(icon, size: 20),
      selectedIcon: Icon(icon, size: 20, color: accent),
    );
    return compact ? SizedBox(width: 36, child: button) : button;
  }
}
