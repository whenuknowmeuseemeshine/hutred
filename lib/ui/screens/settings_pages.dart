part of 'settings_screen.dart';

/// Страница группы настроек по макету (компьютер — колонками,
/// телефон — те же карточки друг под другом).
Widget settingsPageFor(String group) => switch (group) {
      'Внешний вид' => const _LookPage(),
      'Воспроизведение' => const _PlayPage(),
      'Медиатека и волна' => const _LibraryPage(),
      'Тексты и обложки' => const _LyricsPage(),
      'Сеть и YouTube' => const _NetPage(),
      'Discord' => const _DiscordPage(),
      'Загрузки и кэш' => const _DownloadsPage(),
      'Обновления' => const _UpdatesPage(),
      'Админ' => const _AdminPage(),
      _ => const SizedBox.shrink(),
    };

/// Подзаголовки страниц из макета.
const _pageSubtitles = {
  'Внешний вид': 'Как выглядит Hutred на этом устройстве',
  'Воспроизведение': 'Переходы, пауза и звук',
  'Медиатека и волна': 'Из чего «Моя волна» подбирает музыку и что она пропускает',
  'Тексты и обложки': 'Откуда брать караоке и картинки альбомов',
  'Сеть и YouTube': 'Как Hutred достаёт музыку, если что-то заблокировано',
  'Discord': 'Друзья в Discord видят, что ты слушаешь',
  'Загрузки и кэш': 'Что лежит на диске и сколько места занимает',
  'Обновления': 'Версия и что нового',
  'Админ': 'Общие ключи, сервер, сеть и YouTube — для всех пользователей Hutred',
};

Color _hashColor(String s) {
  // Без цветных «андроидных» кружков: все аватары-буквы серые.
  return const Color(0xFF2E2E2E);
}

String _fmtBytes(int b) => b >= 1024 * 1024 * 1024
    ? '${(b / (1024 * 1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} ГБ'
    : '${(b / (1024 * 1024)).round()} МБ';

// ───────────────────────────── Внешний вид ─────────────────────────────

class _LookPage extends StatelessWidget {
  const _LookPage();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 860;
      final list = _LookSections(wide: wide);
      if (!wide) {
        return SkGap(gap: 12, children: [
          const SizedBox(height: 150, child: _LookPreview()),
          Text('Так будет · цвета и фон меняются сразу', style: Sk.of(context).small),
          list,
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: list),
        const SizedBox(width: 28),
        SizedBox(
          width: 340,
          child: SkGap(gap: 10, children: [
            const SkCap('Так будет'),
            const SizedBox(height: 300, child: _LookPreview()),
            Text('Превью повторяет твой стиль, акцент, фон и масштаб', style: Sk.of(context).small),
          ]),
        ),
      ]);
    });
  }
}

/// Строки «Внешнего вида»: стиль, акцент, фон, масштаб, вкладки.
class _LookSections extends StatelessWidget {
  const _LookSections({required this.wide});
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final k = Sk.of(context);

    // Строка с подписью слева (компьютер) или сверху (телефон).
    Widget labeled(String label, Widget child, {bool top = false}) => wide
        ? Row(crossAxisAlignment: top ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
            SizedBox(
              width: 130,
              child: Padding(
                padding: EdgeInsets.only(top: top ? 8 : 0),
                child: Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            ),
            Expanded(child: child),
          ])
        : SkGap(gap: 10, children: [
            Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            child,
          ]);
    Widget divided(Widget child) => Container(
          padding: const EdgeInsets.only(top: 12),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: k.line))),
          child: child,
        );
    Widget card(List<Widget> rows) => SkCard(
          padding: EdgeInsets.symmetric(horizontal: wide ? 20 : 16, vertical: wide ? 18 : 14),
          child: SkGap(gap: 12, children: rows),
        );

    // ---------- Стиль ----------
    final style = card([
      labeled(
        'Стиль',
        SkSeg<String>(
          options: [for (final i in appStyles) (i.id, i.name)],
          value: s.chosenStyle,
          onChanged: s.applyStyle,
        ),
      ),
      if (s.styleRestartNeeded)
        Row(children: [
          if (wide) const SizedBox(width: 130),
          Expanded(child: Text('Стиль применится после перезапуска Hutred', style: k.small)),
          if (Platform.isWindows)
            SkButton('Перезапустить', height: 30, primary: true, onTap: () async {
              await XrayVpn.stop();
              await Future.delayed(const Duration(milliseconds: 400));
              await Process.start(Platform.resolvedExecutable, const [], mode: ProcessStartMode.detached);
              exit(0);
            }),
        ])
      else if (!wide)
        Text('Стиль меняется после перезапуска', style: k.small),
    ]);

    // ---------- Акцент ----------
    final isPreset = accentPresets.any((c) => c.toARGB32() == s.accent.toARGB32());
    void pickColor(String title, Color initial, ValueChanged<Color> apply) => showDialog(
          context: context,
          builder: (_) => ChangeNotifierProvider.value(
            value: s,
            child: _ColorPickerDialog(title: title, initial: initial, onApply: apply),
          ),
        );
    final accent = card([
      labeled(
        'Акцент',
        Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final c in accentPresets)
            _Swatch2(color: c, selected: s.accent.toARGB32() == c.toARGB32(), onTap: () => s.accent = c),
          SkButton(isPreset ? 'Свой…' : 'Свой', height: 30,
              onTap: () => pickColor('Свой акцентный цвет', s.accent, (c) => s.accent = c)),
        ]),
      ),
      divided(Row(children: [
        if (wide) const SizedBox(width: 130),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(wide ? 'Подкрашивать плеер под обложку' : 'Подкрашивать под обложку', style: k.rowTitle),
            Text(wide ? 'Цвет берётся из играющего трека' : 'Цвет из играющего трека', style: k.small),
          ]),
        ),
        SkToggle(value: s.tintFromCover, onChanged: (v) => s.tintFromCover = v),
      ])),
      if (Platform.isAndroid || Platform.isIOS)
        divided(Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Виджеты под цвет обложки', style: k.rowTitle),
              Text(s.widgetCover ? 'Фон виджета — цвет трека' : 'Виджет в цветах стиля приложения',
                  style: k.small),
            ]),
          ),
          SkToggle(value: s.widgetCover, onChanged: (v) => s.widgetCover = v),
        ])),
    ]);

    // ---------- Фон ----------
    final wavePath = s.waveBackground;
    final waveName = wavePath == null ? null : wavePath.split(RegExp(r'[\\/]')).last;
    Future<void> pickWave() async {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['gif', 'png', 'jpg', 'jpeg', 'webp'],
      );
      final path = res?.files.single.path;
      if (path != null) await s.setWaveBackground(path);
    }

    final bg = card([
      labeled(
        'Фон',
        Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final b in backgroundPresets)
            _Swatch2(
              color: b.ink,
              square: true,
              tooltip: b.name,
              selected: s.background.id == b.id,
              onTap: () => s.backgroundId = b.id,
            ),
          if (s.background.id == 'custom')
            _Swatch2(color: s.customBgColor, square: true, tooltip: 'Свой', selected: true, onTap: () {}),
          SkButton('Свой…', height: 30,
              onTap: () => pickColor('Свой цвет фона', s.customBgColor, (c) => s.customBgColor = c)),
        ]),
      ),
      if (s.style == 'mono')
        divided(SkRow(
          title: 'Живой фон',
          sub: 'Как на сайте Hutred: плывущий свет и эквалайзер, который двигается под музыку',
          trailing: SkToggle(value: s.monoLive, onChanged: (v) => s.monoLive = v),
        )),
      divided(Row(children: [
        if (wide)
          SizedBox(
            width: 130,
            child: Text('Картинка волны', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          ),
        ClipRRect(
          borderRadius: BorderRadius.circular(k.sharp ? 0 : 8),
          child: SizedBox(
            width: 60,
            height: 38,
            child: wavePath == null
                ? Container(color: k.inner, child: Icon(Ic.wallpaper_outlined, size: 18, color: k.muted))
                : Image.file(File(wavePath), fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: k.inner)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (!wide) Text('Картинка «Моей волны»', style: k.rowTitle),
            Text(waveName == null ? 'Нет — своя картинка или GIF за кругом «Моей волны»' : '$waveName${wide ? ' · за кругом «Моей волны»' : ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: k.small),
          ]),
        ),
        const SizedBox(width: 8),
        SkButton(wavePath == null ? 'Выбрать' : 'Заменить', height: 32, onTap: pickWave),
        if (wavePath != null) ...[
          const SizedBox(width: 4),
          TextButton(
            onPressed: () => s.setWaveBackground(null),
            child: Text('Убрать', style: TextStyle(color: k.muted)),
          ),
        ],
      ])),
      divided(labeled('Масштаб', const _ScaleSlider())),
    ]);

    // ---------- Вкладки ----------
    final tabs = card([
      if (wide)
        labeled('Вкладки', const _TabsGrid(columns: 2), top: true)
      else ...[
        Text(HutredTheme.desktop ? 'Вкладки' : 'Нижнее меню', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        Text('Подержи строку и перетащи, чтобы поменять порядок. Выключенные — в «Настройках»', style: k.small),
        const _TabsGrid(columns: 1),
      ],
    ]);

    return SkGap(gap: wide ? 14 : 12, children: [
      style,
      accent,
      bg,
      if (SettingsStore.supportsPhoneRotation)
        card([const _PhoneRotationTile()]),
      tabs,
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () {
            s.reset();
            s.resetNavOrder();
            s.tintFromCover = true;
          },
          child: Text('Вернуть всё как было', style: TextStyle(color: k.muted)),
        ),
      ),
    ]);
  }
}

class _PhoneRotationTile extends StatelessWidget {
  const _PhoneRotationTile();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    // Как остальные строки настроек: без лишнего отступа слева.
    return SkRow(
      filled: false,
      title: 'Разрешить поворот',
      sub: 'Поворачивать интерфейс вместе с телефоном',
      trailing: SkToggle(
        value: settings.allowPhoneRotation,
        onChanged: (value) => settings.allowPhoneRotation = value,
      ),
    );
  }
}

/// Кружок (акцент) или квадратик (фон) с обводкой у выбранного.
class _Swatch2 extends StatelessWidget {
  const _Swatch2({required this.color, required this.selected, required this.onTap, this.square = false, this.tooltip});
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  final bool square;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final k = Sk.of(context);
    final r = k.sharp ? 0.0 : square ? 8.0 : 15.0;
    final dot = InkResponse(
      onTap: onTap,
      radius: 22,
      child: Container(
        width: 34,
        height: 34,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(r + 2),
          border: Border.all(color: selected ? k.text : Colors.transparent, width: 2),
        ),
        child: Container(
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(r),
            border: square ? Border.all(color: const Color(0xFF333333)) : null,
          ),
        ),
      ),
    );
    return tooltip == null ? dot : Tooltip(message: tooltip!, child: dot);
  }
}

/// Масштаб интерфейса: на компьютере ползунок 100–150 % и «Авто»,
/// на телефоне 80–120 % и «Сброс».
class _ScaleSlider extends StatefulWidget {
  const _ScaleSlider();

  @override
  State<_ScaleSlider> createState() => _ScaleSliderState();
}

class _ScaleSliderState extends State<_ScaleSlider> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final k = Sk.of(context);
    final phone = !HutredTheme.desktop;
    final auto = s.uiScale == 0 && _drag == null;
    final lo = phone ? 0.8 : 1.0;
    var hi = 1.5;
    if (phone) {
      // Узкий телефон: крупнее, чем помещается, выбрать нельзя (см. _UiScale).
      final view = View.of(context);
      final side = view.physicalSize.shortestSide / view.devicePixelRatio;
      hi = ((side / 320).clamp(1.0, 1.2) * 20 + 0.001).floor() / 20;
    }
    final v = (_drag ?? (s.uiScale == 0 ? 1.0 : s.uiScale)).clamp(lo, hi);
    return Row(children: [
      Text('A', style: TextStyle(fontSize: 12, color: k.muted)),
      Expanded(
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            activeTrackColor: k.btn,
            inactiveTrackColor: k.off,
            thumbColor: k.text,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
            overlayShape: SliderComponentShape.noOverlay,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Slider(
              min: lo,
              max: hi,
              divisions: ((hi - lo) * 20).round(),
              value: v.toDouble(),
              onChanged: (x) => setState(() => _drag = x),
              // Применяем, когда отпустили: весь интерфейс перестраивается.
              onChangeEnd: (x) {
                s.uiScale = x;
                setState(() => _drag = null);
              },
            ),
          ),
        ),
      ),
      Text('A', style: TextStyle(fontSize: 18, color: k.muted)),
      SizedBox(
        width: 56,
        child: Text(auto && !phone ? 'Авто' : '${(v * 100).round()}%',
            textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
      ),
      const SizedBox(width: 8),
      if (!phone)
        SkChip('Авто', height: 28, selected: auto, onTap: () => s.uiScale = 0)
      else if (!auto)
        SkChip('Сброс', height: 28, onTap: () => s.uiScale = 0),
    ]);
  }
}

/// Вкладки: перетащить — порядок, переключатель — показывать ли.
class _TabsGrid extends StatelessWidget {
  const _TabsGrid({required this.columns});
  final int columns;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final k = Sk.of(context);
    final order = s.navOrder;

    Widget tile(int i, {bool dragging = false}) {
      final id = order[i];
      final hidden = s.isTabHidden(id);
      final label = _navLabel(context, id);
      final art = _navArt(context, id, 22);
      final handle = SizedBox(
        width: 28,
        height: double.infinity,
        child: Icon(Icons.drag_indicator_rounded, size: 18, color: k.muted),
      );
      final rowBox = Opacity(
        opacity: hidden && !dragging ? 0.55 : 1,
        child: Container(
          height: columns == 1 ? 46 : 40,
          padding: const EdgeInsets.only(left: 5, right: 10),
          decoration: BoxDecoration(color: k.inner, borderRadius: BorderRadius.circular(k.sharp ? 0 : 10)),
          child: Row(children: [
            // На телефоне ручки нет: строку переставляют долгим нажатием.
            if (columns == 1)
              const SizedBox(width: 7)
            else if (dragging)
              handle
            else
              Tooltip(
                message: 'Переместить «$label»',
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: columns == 1
                      ? ReorderableDragStartListener(index: i, child: handle)
                      : handle,
                ),
              ),
            const SizedBox(width: 3),
            if (art != null) ...[art, const SizedBox(width: 10)],
            Expanded(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: columns == 1 ? 15 : 14, fontWeight: FontWeight.w600)),
            ),
            if (!dragging)
              SkToggle(
                value: !hidden,
                onChanged: id == 'settings' ? null : (v) => s.setTabHidden(id, !v),
              ),
          ]),
        ),
      );
      return columns == 1 && !dragging
          ? ReorderableDelayedDragStartListener(index: i, child: rowBox)
          : rowBox;
    }

    if (columns == 1) {
      return ReorderableListView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        onReorder: s.reorderNav,
        proxyDecorator: (c, _, __) => Material(color: Colors.transparent, child: c),
        children: [
          for (var i = 0; i < order.length; i++)
            Padding(
              key: ValueKey(order[i]),
              padding: const EdgeInsets.only(bottom: 6),
              child: tile(i),
            ),
        ],
      );
    }

    // Две колонки: перетаскиваем плитку на место другой.
    return LayoutBuilder(builder: (context, box) {
      const gap = 12.0;
      final w = (box.maxWidth - gap) / 2;
      return Wrap(spacing: gap, runSpacing: 6, children: [
        for (var i = 0; i < order.length; i++)
          DragTarget<int>(
            onWillAcceptWithDetails: (d) => d.data != i,
            onAcceptWithDetails: (d) => s.reorderNav(d.data, d.data < i ? i + 1 : i),
            builder: (context, cand, _) => SizedBox(
              width: w,
              child: Draggable<int>(
                data: i,
                feedback: Material(color: Colors.transparent, child: SizedBox(width: w, child: tile(i, dragging: true))),
                childWhenDragging: Opacity(opacity: 0.3, child: tile(i)),
                child: Container(
                  decoration: cand.isNotEmpty
                      ? BoxDecoration(
                          border: Border.all(color: k.btn, width: 1.5),
                          borderRadius: BorderRadius.circular(k.sharp ? 0 : 11))
                      : null,
                  child: tile(i),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}

/// Маленькая копия приложения в текущих цветах: видно, как будет.
class _LookPreview extends StatelessWidget {
  const _LookPreview();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final k = Sk.of(context);
    final style = HutredStyle.byId(s.chosenStyle);
    final bg = s.background;
    final accent = s.accent;
    final mono = style.mono, glass = style.glass, sharp = style.sharp;
    final r = sharp ? 0.0 : glass ? 12.0 : 8.0;
    final text = Colors.white;
    final card = glass ? Colors.white.withValues(alpha: 0.08) : bg.surface;
    final btn = mono ? const Color(0xFFF5F5F5) : accent;
    final barTint = s.tintFromCover ? const Color(0xFF8A6A4A) : accent;
    return LayoutBuilder(builder: (context, box) {
      final small = box.maxHeight < 200;
      return ClipRRect(
        borderRadius: BorderRadius.circular(k.r),
        child: Container(
          decoration: BoxDecoration(
            color: bg.ink,
            gradient: glass
                ? RadialGradient(
                    center: const Alignment(-0.6, -0.8),
                    radius: 1.4,
                    colors: [accent.withValues(alpha: 0.35), bg.ink],
                  )
                : null,
            border: Border.all(color: k.line),
            borderRadius: BorderRadius.circular(k.r),
          ),
          child: Column(children: [
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (!small)
                  Container(
                    width: 64,
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
                    decoration: BoxDecoration(border: Border(right: BorderSide(color: Colors.white.withValues(alpha: 0.06)))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(height: 9, width: 40, decoration: BoxDecoration(color: sharp ? accent : text, borderRadius: BorderRadius.circular(sharp ? 0 : 4))),
                      for (var i = 0; i < 3; i++) ...[
                        const SizedBox(height: 10),
                        Container(height: 7, decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(sharp ? 0 : 4))),
                      ],
                    ]),
                  ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.all(small ? 10 : 14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(sharp ? 'МЕДИАТЕКА' : 'Медиатека',
                          style: style.display(small ? 14 : 18).copyWith(color: text)),
                      SizedBox(height: small ? 6 : 10),
                      Container(
                        height: small ? 38 : 56,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: card,
                          borderRadius: BorderRadius.circular(r),
                          border: sharp ? Border.all(color: const Color(0xFF2A2A2A)) : null,
                        ),
                        child: Row(children: [
                          Container(
                            width: small ? 24 : 36,
                            height: small ? 24 : 36,
                            decoration: BoxDecoration(color: btn, borderRadius: BorderRadius.circular(sharp ? 0 : glass ? 18 : 8)),
                            child: Icon(Icons.favorite_rounded, size: small ? 13 : 18, color: mono ? Colors.black : HutredTheme.onAccent(accent)),
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: Container(height: 7, decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(4)))),
                          const SizedBox(width: 8),
                          Container(
                            width: small ? 20 : 26,
                            height: small ? 20 : 26,
                            decoration: BoxDecoration(color: glass ? accent : text, shape: sharp ? BoxShape.rectangle : BoxShape.circle),
                          ),
                        ]),
                      ),
                      if (!small)
                        for (final c in const [Color(0xFF3B4A3A), Color(0xFF5B4A46), Color(0xFF2F3A4A)]) ...[
                          const SizedBox(height: 8),
                          Row(children: [
                            Container(width: 24, height: 24, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(sharp ? 0 : 4))),
                            const SizedBox(width: 8),
                            Expanded(child: Container(height: 6, decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(4)))),
                          ]),
                        ],
                    ]),
                  ),
                ),
              ]),
            ),
            Container(
              height: small ? 34 : 46,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: barTint.withValues(alpha: 0.14),
                border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.06))),
              ),
              child: Row(children: [
                Container(width: small ? 20 : 28, height: small ? 20 : 28, decoration: BoxDecoration(color: const Color(0xFF5B4A3A), borderRadius: BorderRadius.circular(sharp ? 0 : 4))),
                const SizedBox(width: 10),
                Expanded(
                  child: Container(
                    height: 3,
                    alignment: Alignment.centerLeft,
                    color: Colors.white.withValues(alpha: 0.15),
                    child: FractionallySizedBox(widthFactor: 0.4, child: Container(color: sharp || glass ? accent : text)),
                  ),
                ),
                const SizedBox(width: 10),
                Container(width: small ? 20 : 24, height: small ? 20 : 24, decoration: BoxDecoration(color: sharp ? accent : text, shape: sharp ? BoxShape.rectangle : BoxShape.circle)),
              ]),
            ),
          ]),
        ),
      );
    });
  }
}

class _StylePreview extends StatelessWidget {
  const _StylePreview({required this.info, required this.selected, required this.onTap});
  final AppStyleInfo info;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = Sk.of(context);
    final (Decoration pbg, double br, Color b1, Color b2) = switch (info.id) {
      'glass' => (
          BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: const RadialGradient(
              center: Alignment(-0.6, -0.8),
              radius: 1.4,
              colors: [Color(0xFF1F6F6A), Color(0xFF071C22)],
            ),
          ),
          10.0,
          Colors.white.withValues(alpha: 0.10),
          Colors.white.withValues(alpha: 0.18),
        ),
      'sharp' => (
          BoxDecoration(
            color: const Color(0xFF0A0A0A),
            border: Border.all(color: const Color(0xFF2A2A2A)),
          ),
          0.0,
          const Color(0xFF1C1C1C),
          const Color(0xFF3DDC97),
        ),
      _ => (
          BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(8)),
          5.0,
          const Color(0xFF161616),
          const Color(0xFF2A2A2A),
        ),
    };
    return Material(
      color: k.inner,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(k.ri),
        side: BorderSide(
            color: selected ? k.btn : const Color(0xFF2A2A2A), width: selected ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              height: 110,
              padding: const EdgeInsets.all(8),
              decoration: pbg,
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(
                  width: 30,
                  decoration:
                      BoxDecoration(color: b1, borderRadius: BorderRadius.circular(br)),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(children: [
                    Container(
                      height: 30,
                      decoration:
                          BoxDecoration(color: b2, borderRadius: BorderRadius.circular(br)),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      height: 30,
                      decoration:
                          BoxDecoration(color: b1, borderRadius: BorderRadius.circular(br)),
                    ),
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Text(info.name,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              ),
              if (selected)
                Text('Сейчас', style: TextStyle(fontSize: 13, color: k.ok)),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Кружок акцентного цвета; без [color] — «свой цвет».
class _Dot extends StatelessWidget {
  const _Dot({this.color, required this.selected, required this.onTap});
  final Color? color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = Sk.of(context);
    final shape = k.sharp ? BoxShape.rectangle : BoxShape.circle;
    return Tooltip(
      message: color == null ? 'Свой цвет' : '',
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: shape,
            color: color,
            gradient: color == null
                ? const SweepGradient(colors: [
                    Colors.red, Colors.yellow, Colors.green, Colors.cyan,
                    Colors.blue, Colors.purple, Colors.red,
                  ])
                : null,
            border: Border.all(color: selected ? k.text : Colors.transparent, width: 3),
          ),
          child: color == null ? Icon(Ic.colorize, size: 14, color: Colors.white) : null,
        ),
      ),
    );
  }
}

/// «Вкладки»: тянуть — порядок, нажать — скрыть/показать.
class _TabsCard extends StatelessWidget {
  const _TabsCard();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final k = Sk.of(context);
    final order = s.navOrder;
    Widget chip(int i) {
      final id = order[i];
      final hidden = s.isTabHidden(id);
      final label = _navLabel(context, id);
      return Padding(
        key: ValueKey(id),
        padding: const EdgeInsets.only(right: 8),
        child: Tooltip(
          message: id == 'settings'
              ? 'Настройки всегда на месте'
              : hidden
                  ? 'Скрыта — нажми, чтобы показать'
                  : 'Нажми, чтобы скрыть',
          child: ReorderableDragStartListener(
            index: i,
            child: Material(
              color: hidden ? Colors.transparent : k.inner,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(k.sharp ? 0 : 16),
                side: hidden ? BorderSide(color: k.ghost) : BorderSide.none,
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(k.sharp ? 0 : 16),
                onTap: id == 'settings' ? null : () => s.setTabHidden(id, !hidden),
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('⋮⋮', style: TextStyle(fontSize: 12, color: k.muted)),
                    const SizedBox(width: 6),
                    Text(label,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: hidden ? k.muted : k.text)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final list = SizedBox(
      height: 32,
      child: ReorderableListView(
        scrollDirection: Axis.horizontal,
        buildDefaultDragHandles: false,
        onReorder: s.reorderNav,
        proxyDecorator: (c, _, __) => Material(color: Colors.transparent, child: c),
        children: [for (var i = 0; i < order.length; i++) chip(i)],
      ),
    );
    return SkCard(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: LayoutBuilder(builder: (context, box) {
        final hint = Text('Тяни — поменять порядок, нажми — скрыть', style: k.small);
        final reset = SkButton('Как было', height: 30, onTap: s.resetNavOrder);
        if (box.maxWidth < 900) {
          return SkGap(gap: 12, children: [
            const SkCap('Вкладки'),
            list,
            Row(children: [Expanded(child: hint), reset]),
          ]);
        }
        return Row(children: [
          const SkCap('Вкладки'),
          const SizedBox(width: 14),
          Expanded(child: list),
          const SizedBox(width: 14),
          hint,
          const SizedBox(width: 10),
          reset,
        ]);
      }),
    );
  }
}

// ───────────────────────────── Воспроизведение ─────────────────────────────

class _PlayPage extends StatelessWidget {
  const _PlayPage();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final k = Sk.of(context);

    final crossfade = SkCard(
      child: SkGap(gap: 16, children: [
        SkHead(
          title: 'Плавный переход',
          sub: 'Трек доигрывает до конца, а следующий мягко вступает поверх',
          trailing: SkToggle(value: s.crossfade, onChanged: (v) => s.crossfade = v),
        ),
        // Два трека «наплывают» друг на друга — тем сильнее, чем дольше переход.
        Container(
          height: 70,
          decoration: BoxDecoration(color: k.deep, borderRadius: BorderRadius.circular(k.ri)),
          clipBehavior: Clip.antiAlias,
          child: Builder(builder: (context) {
            final overlap = s.crossfade ? 0.12 + 0.26 * (s.crossfadeSec - 0.1) / 11.9 : 0.0;
            final wf = 0.5 + overlap / 2;
            Widget bar(bool left) => Align(
                  alignment: left ? Alignment.centerLeft : Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: wf,
                    child: Opacity(
                      opacity: left ? 1 : (s.crossfade ? 0.85 : 0.3),
                      child: Container(
                        height: 38,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(k.ri),
                          gradient: LinearGradient(
                            begin: left ? Alignment.centerLeft : Alignment.centerRight,
                            end: left ? Alignment.centerRight : Alignment.centerLeft,
                            colors: left
                                ? [k.dim, k.dim, k.dim]
                                : [k.btn, k.btn, k.btn.withValues(alpha: 0)],
                            stops: const [0, 0.7, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
            return Stack(fit: StackFit.expand, children: [bar(true), bar(false)]);
          }),
        ),
        Row(children: [
          Text('0,1 с', style: k.small),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                activeTrackColor: k.btn,
                inactiveTrackColor: k.off,
                thumbColor: k.text,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                overlayShape: SliderComponentShape.noOverlay,
                disabledActiveTrackColor: k.dim,
                disabledInactiveTrackColor: k.off,
                disabledThumbColor: k.dim,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Slider(
                  min: 0.1,
                  max: 12,
                  divisions: 119,
                  value: s.crossfadeSec,
                  onChanged: s.crossfade ? (v) => s.crossfadeMs = (v * 1000).round() : null,
                ),
              ),
            ),
          ),
          // Точное значение можно вписать самому: «0,3», «1.5», «7».
          _CrossfadeSecondsField(
            enabled: s.crossfade,
            style: k.st.caption(color: k.text, size: 13).copyWith(fontWeight: FontWeight.w700),
            fill: k.inner,
            radius: k.ri,
          ),
        ]),
      ]),
    );

    final fade = SkCard(
      child: SkGap(gap: 16, children: [
        SkHead(
          title: 'Плавная пауза',
          sub: 'Звук затихает за полсекунды',
          trailing: SkToggle(value: s.fadePause, onChanged: (v) => s.fadePause = v),
        ),
        Container(
          height: 70,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: k.deep, borderRadius: BorderRadius.circular(k.ri)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < 24; i++) ...[
              if (i > 0) const SizedBox(width: 3),
              Expanded(
                child: Container(
                  height: s.fadePause ? (50 - i * 2).clamp(6, 50).toDouble() : 44,
                  decoration: BoxDecoration(
                    color: k.dim,
                    borderRadius: BorderRadius.circular(k.sharp ? 0 : 3),
                  ),
                ),
              ),
            ],
          ]),
        ),
        Text('При продолжении звук так же плавно нарастает', style: k.small),
      ]),
    );

    return SkGap(gap: 20, children: [
      SkCols(equal: true, children: [crossfade, fade]),
      if (Platform.isWindows)
        SkCard(
          child: SkHead(
            title: 'Игровой режим',
            sub: 'Без анимаций интерфейса. Пока ты в игре, окно Hutred '
                'обновляется 2 раза в секунду — его видно на втором мониторе, '
                'а FPS в игре не страдает.',
            trailing: SkToggle(value: s.gameMode, onChanged: (v) => s.gameMode = v),
          ),
        ),
      SkCard(
        child: SkHead(
          title: 'Похожее после плейлиста',
          sub: 'Когда плейлист или альбом закончился, дальше играют подобранные треки — как в Spotify',
          trailing: SkToggle(value: s.autoplayRecs, onChanged: (v) => s.autoplayRecs = v),
        ),
      ),
      if (Platform.isIOS || Platform.isMacOS)
        SkCard(
          child: SkHead(
            title: 'Эквалайзер',
            sub: 'Недоступен на устройствах Apple: системный плеер не даёт менять частоты',
          ),
        )
      else
        const EqualizerScreen(embedded: true, card: true),
    ]);
  }
}

// ───────────────────────────── Медиатека и волна ─────────────────────────────

class _LibraryPage extends StatefulWidget {
  const _LibraryPage();

  @override
  State<_LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<_LibraryPage> {
  bool _allHidden = false;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final wave = context.watch<WaveService>();
    final fav = context.watch<LibraryStore>().favorites.length;
    final k = Sk.of(context);
    final artists = wave.favoriteArtists;

    void editArtists() => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => const ArtistPickerScreen(standalone: true)));

    Widget avatar(String name, {String? label, Color? color}) => SizedBox(
          width: 64,
          child: Column(children: [
            Container(
              width: 60,
              height: 60,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color ?? _hashColor(name),
                shape: k.sharp ? BoxShape.rectangle : BoxShape.circle,
              ),
              child: Text(label ?? (name.isEmpty ? '?' : name.characters.first.toUpperCase()),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(height: 6),
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Color(0xFFCFCFCF))),
          ]),
        );

    final favCard = SkCard(
      child: SkGap(children: [
        Row(children: [
          Expanded(child: Text('Любимые исполнители', style: k.h)),
          TextButton(
            onPressed: editArtists,
            child: Text(artists.isEmpty ? 'Выбрать' : 'Изменить',
                style: TextStyle(fontWeight: FontWeight.w600, color: k.text)),
          ),
        ]),
        if (artists.isEmpty)
          InkWell(
            onTap: editArtists,
            child: Container(
              height: 80,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(k.ri),
                border: Border.all(color: k.ghost),
              ),
              child: Text('Пока никого — нажми, чтобы выбрать', style: k.sub),
            ),
          )
        else
          LayoutBuilder(builder: (context, box) {
            final fit = ((box.maxWidth + 14) / 78).floor().clamp(1, 12);
            final shown = artists.length > fit ? artists.take(fit - 1).toList() : artists;
            final more = artists.length - shown.length;
            return Wrap(spacing: 14, runSpacing: 10, children: [
              for (final a in shown) avatar(a),
              if (more > 0) avatar('ещё $more', label: '+$more', color: k.inner),
            ]);
          }),
        Text('Пока лайков мало, волна опирается на них', style: k.small),
      ]),
    );

    Widget stat(int n, String label) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$n', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            Text(label, style: k.small.copyWith(fontSize: 11)),
          ]),
        );

    final autoCard = SkCard(
      child: SkGap(gap: 12, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Добавленное — сразу в любимые',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text('Как в Spotify: сразу попадает в любимые и скачивается', style: k.small),
            ]),
          ),
          const SizedBox(width: 12),
          SkToggle(value: s.autoFavorite, onChanged: (v) => s.autoFavorite = v),
        ]),
        Container(
          padding: const EdgeInsets.only(top: 10),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: k.line))),
          child: Row(children: [
            stat(fav, 'любимых'),
            stat(wave.dislikedCount, 'скрыто'),
            stat(wave.blockedArtists.length, 'в чёрном списке'),
          ]),
        ),
      ]),
    );

    final blocked = wave.blockedArtists;
    final blackCard = SkCard(
      child: SkGap(gap: 12, children: [
        Text(blocked.isEmpty ? 'Чёрный список' : 'Чёрный список · ${blocked.length}', style: k.h),
        if (blocked.isEmpty)
          Container(
            constraints: const BoxConstraints(minHeight: 180),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(k.ri),
              border: Border.all(color: k.off),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Ic.person_off_outlined, size: 28, color: k.muted),
              const SizedBox(height: 8),
              const Text('Пусто', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(
                'Исполнитель отсюда не играет нигде, даже на фитах. '
                'Добавить — в меню трека',
                textAlign: TextAlign.center,
                style: k.small,
              ),
            ]),
          )
        else
          Column(children: [
            for (final n in blocked)
              SkRow(
                filled: false,
                divider: true,
                leading: Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _hashColor(n),
                    shape: k.sharp ? BoxShape.rectangle : BoxShape.circle,
                  ),
                  child: Text(n.isEmpty ? '?' : n.characters.first.toUpperCase(),
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
                title: n,
                trailing: SkChip('Вернуть', height: 30, onTap: () => wave.unblockArtist(n)),
              ),
          ]),
      ]),
    );

    final hidden = wave.dislikedTracks;
    final shownHidden = _allHidden ? hidden : hidden.take(6).toList();
    final hiddenCard = SkCard(
      child: SkGap(gap: 10, children: [
        Row(children: [
          Expanded(child: Text('Скрытые треки · ${hidden.length}', style: k.h)),
          SkButton('Вернуть все',
              height: 32, onTap: hidden.isEmpty ? null : wave.resetDislikes),
        ]),
        if (hidden.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text('Треки с «Не нравится» не играют в очередях, плейлистах и волне. Пока таких нет',
                style: k.sub),
          )
        else
          Column(children: [
            for (final t in shownHidden)
              SkRow(
                filled: false,
                divider: true,
                // Обложка — если трек есть в медиатеке, иначе серый квадрат с нотой.
                leading: Builder(builder: (context) {
                  final lt = t.title.toLowerCase(), la = t.artist.toLowerCase();
                  Track? found;
                  for (final x in context.read<LibraryStore>().tracks) {
                    if (x.title.toLowerCase() == lt && x.artist.toLowerCase() == la) {
                      found = x;
                      break;
                    }
                  }
                  if (found != null && found.artworkUrl != null) {
                    return Artwork(track: found, size: 36, radius: 6);
                  }
                  return Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFF262626),
                      borderRadius: BorderRadius.circular(k.sharp ? 0 : 6),
                    ),
                    child: Icon(Ic.library_music_outlined, size: 18, color: const Color(0xFF8A8A8A)),
                  );
                }),
                title: t.title,
                sub: t.artist,
                trailing: SkChip('Вернуть', height: 30, onTap: () => wave.undislikeKey(t.key)),
              ),
            if (hidden.length > shownHidden.length)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _allHidden = true),
                  child: Text('Показать ещё ${hidden.length - shownHidden.length}',
                      style: TextStyle(color: k.text)),
                ),
              ),
          ]),
      ]),
    );

    return SkGap(gap: 20, children: [
      SkCols(flex: const [12, 10], children: [favCard, autoCard]),
      SkCols(flex: const [10, 14], children: [blackCard, hiddenCard]),
    ]);
  }
}

// ───────────────────────────── Тексты и обложки ─────────────────────────────

class _LyricsPage extends StatelessWidget {
  const _LyricsPage();

  static const _info = {
    'lrclib': ('LRCLIB и NetEase', 'Тексты с таймингами — караоке'),
    'youtube': ('Субтитры YouTube', 'Если залиты в клип'),
    'genius': ('Genius', 'Полный текст без таймингов'),
  };

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final acc = context.watch<AccountService>();
    final k = Sk.of(context);
    final order = s.lyricsOrder;

    Widget toggleFor(String id) => switch (id) {
          'youtube' => SkToggle(value: s.youtubeLyrics, onChanged: (v) => s.youtubeLyrics = v),
          'genius' => SkToggle(value: s.geniusLyrics, onChanged: (v) => s.geniusLyrics = v),
          _ => const Tooltip(
              message: 'Основной источник — всегда включён',
              child: SkToggle(value: true),
            ),
        };

    final lyrics = SkCard(
      child: SkGap(children: [
        const SkCap('Тексты песен'),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: k.deep, borderRadius: BorderRadius.circular(k.ri)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Я иду по ночному городу',
                style: TextStyle(fontSize: 15, color: k.text.withValues(alpha: 0.35))),
            const SizedBox(height: 8),
            Text.rich(TextSpan(children: [
              const TextSpan(text: 'И не помню, '),
              TextSpan(
                  text: 'куда и зачем',
                  style: TextStyle(color: k.text.withValues(alpha: 0.4))),
            ]), style: k.st.display(20).copyWith(fontSize: 20)),
            const SizedBox(height: 8),
            Text('Свет витрин отражает лица',
                style: TextStyle(fontSize: 15, color: k.text.withValues(alpha: 0.35))),
          ]),
        ),
        Text('Где искать по порядку — перетащи, чтобы поменять', style: k.sub),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorder: s.moveLyricsSource,
          proxyDecorator: (c, _, __) => Material(color: Colors.transparent, child: c),
          children: [
            for (final (i, id) in order.indexed)
              Padding(
                key: ValueKey(id),
                padding: const EdgeInsets.only(bottom: 8),
                child: ReorderableDragStartListener(
                  index: i,
                  child: SkRow(
                    leading: Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: k.sharp ? Colors.transparent : const Color(0xFF262626),
                        border: k.sharp ? Border.all(color: k.ghost) : null,
                        shape: k.sharp ? BoxShape.rectangle : BoxShape.circle,
                      ),
                      child: Text('${i + 1}',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                    title: _info[id]!.$1,
                    sub: _info[id]!.$2,
                    trailing: toggleFor(id),
                  ),
                ),
              ),
          ],
        ),
        if (Platform.isAndroid || Platform.isIOS)
          SkRow(
            title: 'Строка текста на обложке',
            sub: 'В плеере поверх обложки — текущая строка песни',
            trailing: SkToggle(value: s.lyricsOnCover, onChanged: (v) => s.lyricsOnCover = v),
          ),
      ]),
    );

    final covers = SkCard(
      child: SkGap(children: [
        const SkCap('Обложки'),
        Row(children: [
          Container(
            width: 120,
            height: 68,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF2C2C2C),
              borderRadius: BorderRadius.circular(k.sharp ? 0 : 8),
            ),
            child: const Text('кадр из клипа',
                style: TextStyle(fontSize: 11, color: Color(0xFF9A9A9A))),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Icon(Ic.arrow_forward_rounded, size: 22, color: k.muted),
          ),
          Container(
            width: 96,
            height: 96,
            padding: const EdgeInsets.all(8),
            alignment: Alignment.bottomLeft,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(k.ri),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [k.mono ? const Color(0xFF5B4A3A) : k.accent, const Color(0xFF2A2A2A)],
              ),
            ),
            child: Text('обложка альбома',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: k.mono ? Colors.white : HutredTheme.onAccent(k.accent))),
          ),
        ]),
        SkRow(
          title: 'Искать автоматически',
          sub: 'Когда трек заиграл: Genius → Spotify → iTunes',
          trailing: SkToggle(value: s.geniusCovers, onChanged: (v) => s.geniusCovers = v),
        ),
        SkRow(
          title: 'Заменять превью YouTube',
          sub: 'Квадрат альбома вместо кадра',
          trailing: SkToggle(
              value: s.replaceYoutubeCovers,
              onChanged: s.geniusCovers ? (v) => s.replaceYoutubeCovers = v : null),
        ),
        SkRow(
          title: 'Сверять новые треки',
          sub: s.hasSpotifyKeys
              ? 'Точные название, исполнитель и обложка из Spotify'
              : 'Нужны ключи Spotify',
          trailing: SkToggle(
              value: s.spotifyCheck,
              onChanged: s.hasSpotifyKeys ? (v) => s.spotifyCheck = v : null),
        ),
        if (acc.isAdmin)
          SkRow(
            filled: false,
            title: 'Ключи Spotify',
            sub: s.hasSpotifyKeys ? 'Заданы' : 'Не заданы — Spotify пропускается',
            trailing: SkButton('Изменить',
                height: 30,
                onTap: () =>
                    showDialog(context: context, builder: (_) => const _SpotifyKeysDialog())),
          ),
        // ИИ для текстов — статус; настроить может админ.
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: acc.isAdmin
                ? () => showDialog(context: context, builder: (_) => const _AiKeyDialog())
                : null,
            borderRadius: BorderRadius.circular(k.ri),
            child: Ink(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(k.ri),
                border: Border.all(color: k.sharp ? k.ghost : const Color(0xFF262626)),
              ),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('ИИ для текстов', style: k.rowTitle),
                    Text('Подгоняет тайминги, если их нет', style: k.small),
                  ]),
                ),
                Text(s.hasAi ? 'Подключён' : 'Не подключён',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: s.hasAi ? k.ok : k.muted)),
              ]),
            ),
          ),
        ),
      ]),
    );

    return SkCols(children: [lyrics, covers]);
  }
}

// ───────────────────────────── Сеть и YouTube ─────────────────────────────

class _NetPage extends StatelessWidget {
  const _NetPage();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final acc = context.watch<AccountService>();
    final k = Sk.of(context);

    final relayUrl = HutredRelay.url;
    final relayStatus = relayUrl == null
        ? 'Не настроен'
        : !acc.signedIn
            ? 'Нужен вход'
            : switch (s.relayMode) {
                'always' => 'Всегда',
                'off' => 'Выключен',
                _ => 'Когда нужно',
              };

    final noVpn = SkCard(
      child: SkGap(gap: 12, children: [
        SkRow(
          title: 'Сервер Hutred',
          sub: 'Через сервер, когда трек не открывается напрямую',
          trailing: Text(relayStatus,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: relayUrl != null && acc.signedIn && s.relayMode != 'off'
                      ? k.ok
                      : k.muted)),
        ),
        if (relayUrl != null)
          SkSeg<String>(
            options: const [('auto', 'Когда нужно'), ('always', 'Всегда'), ('off', 'Никогда')],
            value: s.relayMode,
            onChanged: (v) => s.relayMode = v,
          ),
      ]),
    );

    return SkGap(gap: 20, children: [
      if (XrayVpn.supported) const SkCard(child: _VpnTile()),
      const _SourcesCard(),
      SkCols(children: [noVpn, const _HostCheckCard()]),
    ]);
  }
}

/// Способы разрезания соединения и «подобрать заново».
class _DpiStrategies extends StatefulWidget {
  const _DpiStrategies();

  @override
  State<_DpiStrategies> createState() => _DpiStrategiesState();
}

class _DpiStrategiesState extends State<_DpiStrategies> {
  String? _progress;

  Future<void> _tune() async {
    final s = context.read<SettingsStore>();
    setState(() => _progress = 'Проверяю…');
    final best = await DpiBypass.autotune(
        onProgress: (p) => mounted ? setState(() => _progress = p) : null);
    s.setDpiStrategy(best);
    if (mounted) setState(() => _progress = null);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final k = Sk.of(context);
    return ValueListenableBuilder<String>(
      valueListenable: DpiBypass.status,
      builder: (_, st, __) => SkGap(gap: 8, children: [
        Text(
            _progress ??
                (st.isEmpty ? 'Способ ещё не подбирался — Hutred проверит сам' : st),
            style: k.small),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final key in DpiBypass.strategies)
            SkChip(
              DpiBypass.strategyLabel(key),
              selected: (s.dpiStrategy ?? 'split') == key,
              onTap: () {
                DpiBypass.strategy = key;
                s.setDpiStrategy(key);
                DpiBypass.status.value =
                    'Способ: ${DpiBypass.strategyLabel(key)} (выбран вручную)';
              },
            ),
          SkButton(_progress == null ? 'Подобрать заново' : 'Подбираю…',
              height: 32, onTap: _progress == null ? _tune : null),
        ]),
      ]),
    );
  }
}

/// Где искать музыку: порядок стрелками, выключение — переключателем.
class _SourcesCard extends StatelessWidget {
  const _SourcesCard();

  static const _subs = {
    'spotify': 'Перенос: название и обложка',
    'soundcloud': 'Поиск, перенос, включение',
    'youtube': 'Перенос и включение. Для всех',
    'mp3party': 'Поиск и перенос',
    'audius': 'Поиск, перенос, включение',
  };

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final k = Sk.of(context);
    final order = s.sourceOrder;

    Widget arrow(String id, int by, bool enabled) => Semantics(
          button: true,
          enabled: enabled,
          label: by < 0 ? 'Выше' : 'Ниже',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? () => s.moveSource(id, by) : null,
            child: SizedBox(
              width: 30,
              height: 36,
              child: Icon(by < 0 ? Ic.expand_less : Ic.expand_more,
                  size: 20, color: enabled ? k.text : k.off),
            ),
          ),
        );

    return SkCard(
      child: SkGap(gap: 8, children: [
        const SkHead(
          title: 'Где искать музыку',
          sub: 'Сверху — где искать сначала. Выключенный источник не участвует '
              'в поиске и переносе. «Моя волна» всегда берёт похожее с SoundCloud',
        ),
        for (final (i, id) in order.indexed)
          SkRow(
            title: SettingsStore.sourceNames[id]!,
            sub: _subs[id],
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              arrow(id, -1, i > 0),
              arrow(id, 1, i < order.length - 1),
              const SizedBox(width: 6),
              SkToggle(
                value: s.sourceOn(id),
                onChanged: (v) {
                  s.setSourceOn(id, v);
                  // YouTube админ включает сразу всем пользователям.
                  if (id == 'youtube') {
                    unawaited(context.read<AccountService>().shareAdminKeys());
                  }
                },
              ),
            ]),
          ),
      ]),
    );
  }
}

/// «Проверка связи» прямо на странице: какие сайты отвечают и как быстро.
class _HostCheckCard extends StatefulWidget {
  const _HostCheckCard();

  @override
  State<_HostCheckCard> createState() => _HostCheckCardState();
}

class _HostCheckCardState extends State<_HostCheckCard> {
  static const _hosts = [
    ('youtube.com', 'https://www.youtube.com/generate_204'),
    ('googlevideo.com', 'https://redirector.googlevideo.com/generate_204'),
    ('soundcloud.com', 'https://soundcloud.com/'),
    ('api.deezer.com', 'https://api.deezer.com/'),
    // Spotify проверяем так, как им пользуется приложение: поиском через
    // свои ключи или через сервер Hutred (сайт open.spotify.com не нужен).
    ('spotify', ''),
    ('lrclib.net', 'https://lrclib.net/'),
    // Мало открыть сайт: пускает ли он в поиск и отдаёт ли сами файлы.
    ('mp3party.net', ''),
  ];

  /// null — проверяется; -1 — нет связи; иначе мс.
  final Map<String, int?> _ms = {};
  final Map<String, String> _err = {};
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    if (_running) return;
    final settings = context.read<SettingsStore>();
    final sp = context.read<SpotifyService>();
    setState(() {
      _running = true;
      _ms.clear();
      _err.clear();
    });
    await Future.wait(_hosts.map((h) async {
      final sw = Stopwatch()..start();
      int v;
      try {
        if (h.$1 == 'spotify') {
          if (!settings.hasSpotifyKeys) throw Exception('нет ключей и не выполнен вход в аккаунт');
          await sp
              .searchTracks(id: settings.spotifyId, secret: settings.spotifySecret, query: 'test')
              .timeout(const Duration(seconds: 15));
        } else if (h.$1 == 'mp3party.net') {
          final source = Mp3PartySource();
          try {
            final found = await source.search('queen', limit: 1);
            if (found.isEmpty) throw Exception('поиск открылся, но треков на странице нет');
            v = sw.elapsedMilliseconds;
            if (!await Mp3PartySource.hasAudio(found.first.uri)) {
              throw Exception('поиск работает, но сам файл сайт не отдал');
            }
          } finally {
            source.dispose();
          }
        } else {
          await http.get(Uri.parse(h.$2)).timeout(const Duration(seconds: 8));
        }
        v = sw.elapsedMilliseconds;
      } catch (e) {
        v = -1;
        _err[h.$1] = '$e'.replaceFirst('Exception: ', '');
      }
      if (mounted) setState(() => _ms[h.$1] = v);
    }));
    if (mounted) setState(() => _running = false);
  }

  static const _browsers = {
    '': 'Без входа',
    'firefox': 'Firefox',
    'chrome': 'Chrome',
    'edge': 'Edge',
  };

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final k = Sk.of(context);
    final mono = TextStyle(fontSize: 14, color: k.text, fontFeatures: const [FontFeature.tabularFigures()]);
    final browser = _browsers.containsKey(s.youtubeCookiesBrowser) ? s.youtubeCookiesBrowser : '';
    return SkCard(
      child: SkGap(gap: 12, children: [
        Row(children: [
          const Expanded(child: SkCap('Проверка связи')),
          SkButton(_running ? 'Проверяю…' : 'Ещё раз', height: 30, onTap: _running ? null : _run),
        ]),
        for (final h in _hosts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: k.sharp ? BoxShape.rectangle : BoxShape.circle,
                  color: switch (_ms[h.$1]) {
                    null => k.off,
                    -1 => k.bad,
                    final int v when v > 1500 => k.warn,
                    _ => k.ok,
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(h.$1, style: mono.copyWith(letterSpacing: 0))),
              Text(
                  switch (_ms[h.$1]) {
                    null => '…',
                    -1 => h.$1 == 'mp3party.net' ? 'не работает' : 'нет связи',
                    final int v when v > 1500 => 'медленно',
                    final int v => '$v мс',
                  },
                  style: mono.copyWith(color: k.muted, letterSpacing: 0)),
            ]),
          ),
        // Почему нет связи — коротко, чтобы было что прислать.
        for (final e in _err.entries)
          Text('${e.key}: ${e.value.length > 160 ? '${e.value.substring(0, 160)}…' : e.value}',
              style: TextStyle(fontSize: 12, color: k.bad)),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(k.ri),
            border: Border.all(color: k.sharp ? k.ghost : const Color(0xFF262626)),
          ),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Вход в YouTube для 18+', style: k.rowTitle),
                Text('Берёт вход из браузера. Лучше Firefox и второй аккаунт',
                    style: k.small),
              ]),
            ),
            PopupMenuButton<String>(
              initialValue: browser,
              onSelected: (v) => s.youtubeCookiesBrowser = v,
              itemBuilder: (_) => [
                for (final e in _browsers.entries)
                  PopupMenuItem(value: e.key, child: Text(e.value)),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text('${_browsers[browser]} ▾',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

// ───────────────────────────── Discord ─────────────────────────────

class _DiscordPage extends StatelessWidget {
  const _DiscordPage();

  String _t(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final acc = context.watch<AccountService>();
    final player = context.watch<PlayerService>();
    final k = Sk.of(context);
    final t = player.current;

    final preview = SkCard(
      child: SkGap(children: [
        const SkCap('Так это выглядит в профиле'),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF1E1F22),
            borderRadius: BorderRadius.circular(k.ri),
          ),
          child: StreamBuilder<Duration>(
            stream: player.visualPositionStream,
            builder: (context, _) {
              final pos = player.position;
              final dur = player.duration ?? Duration.zero;
              final frac = dur.inMilliseconds == 0
                  ? 0.28
                  : (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
              final hiddenNow = s.discordHideOnPause && !player.playing && t != null;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                    !s.discordPresence || hiddenNow
                        ? 'СТАТУС СКРЫТ'
                        : player.playing || t == null
                            ? 'СЛУШАЕТ HUTRED'
                            : 'НА ПАУЗЕ · HUTRED',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                        color: Color(0xFFB5BAC1))),
                const SizedBox(height: 10),
                Opacity(
                  opacity: !s.discordPresence || hiddenNow ? 0.35 : 1,
                  child: Row(children: [
                    SizedBox.square(
                      dimension: 72,
                      child: t == null
                          ? Container(
                              decoration: BoxDecoration(
                                  color: const Color(0xFF5B4A3A),
                                  borderRadius: BorderRadius.circular(8)))
                          : Artwork(track: t, size: 72, radius: 8),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t?.title ?? 'Призрак Оперы',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white)),
                        const SizedBox(height: 3),
                        Text(t?.artist ?? '3umph',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, color: Color(0xFFDBDEE1))),
                        if (s.discordTime) ...[
                          const SizedBox(height: 3),
                          Text(
                              t == null ? '0:53 из 3:13' : '${_t(pos)} из ${_t(dur)}',
                              style: const TextStyle(fontSize: 12, color: Color(0xFFB5BAC1))),
                        ],
                      ]),
                    ),
                  ]),
                ),
                if (s.discordTime) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: SizedBox(
                      height: 4,
                      child: LinearProgressIndicator(
                        value: frac,
                        backgroundColor: const Color(0xFF4E5058),
                        color: const Color(0xFFF2F3F5),
                      ),
                    ),
                  ),
                ],
                if (s.discordButton) ...[
                  const SizedBox(height: 10),
                  Container(
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFF4E5058),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text('Слушать трек',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
                  ),
                ],
              ]);
            },
          ),
        ),
      ]),
    );

    final opts = SkCard(
      child: SkGap(gap: 10, children: [
        const SkCap('Что показывать'),
        SkRow(
          title: 'Показывать трек',
          sub: 'Название, исполнитель, обложка',
          trailing: SkToggle(value: s.discordPresence, onChanged: (v) => s.discordPresence = v),
        ),
        SkRow(
          title: 'Время трека',
          sub: 'Полоска «сколько осталось»',
          trailing: SkToggle(
              value: s.discordTime, onChanged: s.discordPresence ? (v) => s.discordTime = v : null),
        ),
        SkRow(
          title: 'Кнопка «Слушать трек»',
          sub: 'Друг откроет трек на YouTube, Spotify или Deezer',
          trailing: SkToggle(
              value: s.discordButton,
              onChanged: s.discordPresence ? (v) => s.discordButton = v : null),
        ),
        SkRow(
          title: 'Скрывать на паузе',
          sub: 'Статус пропадает, пока музыка стоит',
          trailing: SkToggle(
              value: s.discordHideOnPause,
              onChanged: s.discordPresence ? (v) => s.discordHideOnPause = v : null),
        ),
        if (acc.isAdmin)
          SkRow(
            filled: false,
            title: 'Application ID',
            sub: s.ownDiscordAppId.isEmpty
                ? 'Не задан. discord.com/developers → New Application → Application ID'
                : s.ownDiscordAppId,
            trailing: SkButton('Изменить', height: 30, onTap: () async {
              final v = await AppActions.askText(context,
                  title: 'Application ID Discord',
                  hint: 'Например 1234567890123456789',
                  initial: s.ownDiscordAppId);
              if (v != null) s.discordAppId = v;
            }),
          ),
      ]),
    );

    final status = SkCard(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: ValueListenableBuilder<String>(
        valueListenable: DiscordPresence.status,
        builder: (_, st, __) {
          final connected = st.startsWith('Подключено');
          final String label;
          final Color color;
          if (!s.discordPresence) {
            label = 'Выключено';
            color = k.muted;
          } else if (s.discordAppId.isEmpty) {
            label = 'Нет Application ID';
            color = k.warn;
          } else if (connected) {
            label = 'Подключено';
            color = k.ok;
          } else if (st.isEmpty) {
            label = 'Подключаюсь…';
            color = k.muted;
          } else {
            label = 'Не подключено';
            color = k.warn;
          }
          return Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Discord должен быть открыт на этом компьютере',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                    s.discordPresence && st.isNotEmpty && !connected
                        ? st
                        : 'Статус обновляется сам при смене трека и паузе',
                    style: k.sub),
              ]),
            ),
            const SizedBox(width: 14),
            SkStatus(label, color: color),
          ]);
        },
      ),
    );

    return SkGap(gap: 20, children: [
      SkCols(children: [preview, opts]),
      status,
    ]);
  }
}

// ───────────────────────────── Загрузки и кэш ─────────────────────────────

class _DownloadsPage extends StatefulWidget {
  const _DownloadsPage();

  @override
  State<_DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<_DownloadsPage> {
  int? _cache;

  @override
  void initState() {
    super.initState();
    _refreshCache();
  }

  Future<void> _refreshCache() async {
    try {
      final b = await YoutubeSource.cacheSize() + await _dirSize(await SoundcloudSource.cacheDir());
      if (mounted) setState(() => _cache = b);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final off = context.watch<OfflineService>();
    final k = Sk.of(context);
    final mobile = Platform.isAndroid || Platform.isIOS;

    final downloads = SkCard(
      child: SkGap(gap: 10, children: [
        Text('Загрузки', style: k.h),
        Text(
          off.count == 0 && off.pending == 0
              ? 'Пока ничего не скачано. Скачать можно из меню трека или кнопкой «Скачать» на странице плейлиста'
              : '${tracksWord(off.count)} играют без интернета'
                  '${off.pending > 0 ? ' · качается ещё ${off.pending}' : ''}',
          style: k.sub,
        ),
        SkRow(
          filled: false,
          divider: true,
          title: 'Качать любимые',
          sub: 'Новые любимые скачиваются сами',
          trailing: SkToggle(
            value: off.isPinned(null),
            onChanged: (v) async {
              if (!v) {
                final ok = await AppActions.confirm(context,
                    title: 'Не качать любимые?',
                    body: 'Скачанные любимые удалятся с устройства, в медиатеке они останутся.');
                if (!ok) return;
              }
              off.pin(null, v);
            },
          ),
        ),
        if (mobile)
          SkRow(
            filled: false,
            divider: true,
            title: 'Только по Wi-Fi',
            sub: off.waitingForWifi ? 'Сейчас мобильный интернет — ждём Wi-Fi' : null,
            trailing: SkToggle(value: s.wifiOnly, onChanged: (v) => s.wifiOnly = v),
          ),
        const SizedBox(height: 4),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (HutredTheme.desktop && off.folder != null)
            SkButton('Открыть папку', height: 40, onTap: () {
              final path = off.folder!.path;
              if (Platform.isWindows) {
                Process.start('explorer', [path]);
              } else if (Platform.isMacOS) {
                Process.start('open', [path]);
              } else {
                Process.start('xdg-open', [path]);
              }
            }),
          SkButton('Удалить все',
              height: 40,
              onTap: off.count == 0 && off.pending == 0
                  ? null
                  : () async {
                      final ok = await AppActions.confirm(context,
                          title: 'Удалить все загрузки?',
                          body: 'Треки останутся в медиатеке, но без интернета играть не будут.');
                      if (ok) await off.removeAll();
                    }),
        ]),
      ]),
    );

    final cache = SkCard(
      child: SkGap(gap: 10, children: [
        Text('Кэш прослушанного', style: k.h),
        Text('Треки, которые ты слушал недавно, — чтобы второй раз включались мгновенно',
            style: k.sub),
        SkSeg<int>(
          options: const [(500, '500 МБ'), (1024, '1 ГБ'), (3072, '3 ГБ'), (0, 'Без лимита')],
          value: s.cacheLimitMb,
          onChanged: (v) => s.cacheLimitMb = v,
        ),
        Text('Старые файлы удаляются сами, загрузки не трогаются', style: k.small),
        const SizedBox(height: 4),
        SkButton(
          _cache == null ? 'Очистить' : 'Очистить ${_fmtBytes(_cache!)}',
          primary: true,
          height: 40,
          expand: true,
          onTap: () async {
            await YoutubeSource.clearCache();
            await _clearDir(await SoundcloudSource.cacheDir());
            await _refreshCache();
          },
        ),
      ]),
    );

    const sizes = {'best': '~6 МБ', 'normal': '~3 МБ', 'saver': '~1,5 МБ'};
    final quality = SkCard(
      child: SkGap(gap: 10, children: [
        Text('Качество', style: k.h),
        SkSeg<String>(
          options: const [('best', 'Лучшее'), ('normal', 'Обычное'), ('saver', 'Экономия')],
          value: sizes.containsKey(s.audioQuality) ? s.audioQuality : 'best',
          onChanged: (v) => s.audioQuality = v,
        ),
        Text('${sizes[s.audioQuality] ?? sizes['best']} на трек · для треков с YouTube', style: k.small),
      ]),
    );

    return SkGap(gap: 20, children: [
      const SkCard(padding: EdgeInsets.all(24), child: _StorageBar()),
      SkCols(minWidth: 900, children: [downloads, cache, quality]),
    ]);
  }
}

// ───────────────────────────── Обновления ─────────────────────────────

class _UpdatesPage extends StatelessWidget {
  const _UpdatesPage();

  @override
  Widget build(BuildContext context) {
    final u = context.watch<UpdateService>();
    final k = Sk.of(context);
    final desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;

    final status = !u.supported
        ? 'Эта копия собрана вручную — сама не обновляется'
        : u.checking
            ? 'Проверяю…'
            : u.progress != null
                ? 'Скачиваю обновление… ${(u.progress! * 100).round()}%'
                : u.readyToInstall
                    ? 'Новая версия скачана — поставится при перезапуске'
                    : u.available
                        ? 'Доступна сборка ${u.latestBuild}'
                        : u.error ?? 'Последняя версия';
    final ok = !u.available && !u.readyToInstall && u.error == null && u.supported && !u.checking;

    final hero = SkCard(
      padding: const EdgeInsets.all(24),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 20,
        runSpacing: 14,
        children: [
          HutredLogo(size: 72, radius: k.sharp ? 0 : null),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 220, maxWidth: 460),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  'Hutred ${UpdateService.build == 0 ? '· локальная сборка' : '1.4.${UpdateService.build}'}${UpdateService.isBeta ? ' · тест' : ''}',
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(ok ? '● $status' : status,
                  style: TextStyle(fontSize: 13, color: ok ? k.ok : k.muted)),
            ]),
          ),
          if (u.available || u.readyToInstall)
            SkButton(u.readyToInstall ? 'Перезапустить' : 'Обновить',
                primary: true, height: 42, onTap: u.updateNow)
          else
            SkButton('Проверить обновления',
                primary: true,
                height: 42,
                onTap: u.supported && !u.checking ? () => u.check(manual: true) : null),
        ],
      ),
    );

    final notes = (u.notes ?? '').replaceAll(RegExp(r'\s*\(#\d+\)'), '').trim();
    final news = SkCard(
      child: SkGap(gap: 12, children: [
        const SkCap('Что нового'),
        if (notes.isEmpty)
          Text(u.checking ? 'Загружаю…' : 'Нажми «Проверить обновления», чтобы увидеть список',
              style: k.sub)
        else
          Container(
            padding: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: k.line))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(TextSpan(children: [
                TextSpan(text: 'Сборка ${u.latestBuild ?? UpdateService.build}'),
                TextSpan(
                    text: (u.latestBuild ?? 0) > UpdateService.build ? ' · новая' : ' · у тебя',
                    style: TextStyle(fontWeight: FontWeight.w500, color: k.muted)),
              ]), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(notes,
                  style: const TextStyle(fontSize: 13, color: Color(0xFFCFCFCF), height: 1.45)),
            ]),
          ),
      ]),
    );

    return SkGap(gap: 20, children: [
      hero,
      if (desktop) SkCols(children: [const _DesktopOpts(), news]) else news,
    ]);
  }
}

/// Автообновление, трей и автозапуск.
class _DesktopOpts extends StatefulWidget {
  const _DesktopOpts();

  @override
  State<_DesktopOpts> createState() => _DesktopOptsState();
}

class _DesktopOptsState extends State<_DesktopOpts> {
  bool? _autostart;

  @override
  void initState() {
    super.initState();
    if (WindowsAutostart.supported) {
      WindowsAutostart.isEnabled().then((v) {
        if (mounted) setState(() => _autostart = v);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    return SkCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(padding: EdgeInsets.only(bottom: 8), child: SkCap('На компьютере')),
        if (Platform.isWindows)
          SkRow(
            filled: false,
            divider: true,
            title: 'Обновляться автоматически',
            sub: 'Качает в фоне, ставит, когда музыка не играет',
            trailing: SkToggle(value: s.autoUpdate, onChanged: (v) => s.autoUpdate = v),
          ),
        SkRow(
          filled: false,
          divider: true,
          title: 'Крестик сворачивает в трей',
          sub: 'Музыка играет дальше. Выйти — правой кнопкой по значку',
          trailing: SkToggle(value: s.closeToTray, onChanged: (v) => s.closeToTray = v),
        ),
        SkRow(
          filled: false,
          divider: true,
          title: 'Запускать в трее',
          sub: s.startInTray
              ? 'Hutred открывается свёрнутым — окно по нажатию на значок'
              : 'Hutred открывается обычным окном',
          trailing: SkToggle(value: s.startInTray, onChanged: (v) => s.startInTray = v),
        ),
        if (WindowsAutostart.supported)
          SkRow(
            filled: false,
            divider: true,
            title: 'Запускать вместе с Windows',
            trailing: SkToggle(
              value: _autostart ?? false,
              onChanged: _autostart == null
                  ? null
                  : (v) async {
                      await WindowsAutostart.set(v);
                      final now = await WindowsAutostart.isEnabled();
                      if (mounted) setState(() => _autostart = now);
                    },
            ),
          ),
      ]),
    );
  }
}

// ───────────────────────────── Админ ─────────────────────────────

class _AdminPage extends StatefulWidget {
  const _AdminPage();

  @override
  State<_AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<_AdminPage> {
  int? _users;

  @override
  void initState() {
    super.initState();
    () async {
      try {
        final n = await Supabase.instance.client.from('profiles').count(CountOption.exact);
        if (mounted) setState(() => _users = n);
      } catch (_) {}
    }();
  }

  String _mask(String v) {
    if (v.isEmpty) return 'не задан';
    if (v.length <= 8) return '•••• $v';
    return '${v.substring(0, 4)} •••• ${v.substring(v.length - 4)}';
  }

  @override
  Widget build(BuildContext context) {
    final acc = context.watch<AccountService>();
    // Как бы сюда ни попали: не админ — страница пустая.
    if (!acc.isAdmin) return const SizedBox.shrink();
    final s = context.watch<SettingsStore>();
    final jam = context.watch<JamService>();
    final latest = context.watch<UpdateService>().latestBuild ?? UpdateService.build;
    final k = Sk.of(context);
    final cfg = acc.appConfig;
    final f = cfg['features'];
    final aiForAll = f is Map && f['aiForEveryone'] == true;

    bool shared(String key, String field) {
      final m = cfg[key];
      return m is Map && (m['enabled'] == true || '${m[field] ?? ''}'.isNotEmpty);
    }

    Future<void> push(String key, Map<String, dynamic> value, String done) async {
      final err = await acc.pushConfig(key, value);
      if (context.mounted) AppActions.toast(context, err ?? done);
    }

    // Три цифры всегда в одну строку — и на телефоне тоже.
    Widget stat(String v, String label) => Expanded(
          child: SkCard(
            padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(v, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: k.small),
            ]),
          ),
        );

    Widget keyRow({
      required String name,
      required String desc,
      required String value,
      required bool isShared,
      required VoidCallback onEdit,
      VoidCallback? onPush,
      String pushLabel = 'Разослать',
    }) =>
        LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth > 640;
          final info = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: k.rowTitle),
            const SizedBox(height: 2),
            Text(desc, style: k.small),
          ]);
          final val = Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: Color(0xFF9A9A9A)));
          final st = Text(isShared ? 'У всех' : 'Нет',
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w600, color: isShared ? k.ok : k.muted));
          final buttons = Row(mainAxisSize: MainAxisSize.min, children: [
            SkButton('Изменить', height: 34, onTap: onEdit),
            if (onPush != null) ...[
              const SizedBox(width: 8),
              SkButton(pushLabel, height: 34, onTap: onPush),
            ],
          ]);
          return Container(
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: k.line))),
            child: wide
                ? Row(children: [
                    SizedBox(width: 260, child: info),
                    const SizedBox(width: 14),
                    Expanded(child: val),
                    const SizedBox(width: 14),
                    st,
                    const SizedBox(width: 14),
                    buttons,
                  ])
                : SkGap(gap: 8, children: [
                    info,
                    Row(children: [Expanded(child: val), st]),
                    Align(alignment: Alignment.centerLeft, child: buttons),
                  ]),
          );
        });

    Future<void> editRelay() async {
      final ctrl = TextEditingController(text: HutredRelay.url ?? '');
      final v = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Адрес сервера'),
          content: TextField(
            // Ровная строка: буквы не прыгают при наборе.
            strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'https://1-2-3-4.sslip.io'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Отмена')),
            FilledButton(
                onPressed: () => Navigator.pop(d, ctrl.text.trim()),
                child: const Text('Сохранить')),
          ],
        ),
      );
      if (v == null) return;
      var url = v;
      if (url.isNotEmpty && !url.startsWith('http')) url = 'https://$url';
      final err = await acc.pushConfig('relay', {'url': url});
      if (context.mounted) {
        AppActions.toast(
            context, err ?? (url.isEmpty ? 'Сервер убран' : 'Сервер сохранён для всех'));
      }
    }

    return SkGap(gap: 20, children: [
      Row(children: [
        stat(_users == null ? '…' : '$_users', 'пользователей'),
        const SizedBox(width: 8),
        stat('${jam.onlineCount}', 'в сети'),
        const SizedBox(width: 8),
        stat('${jam.onLatest(latest)}', 'на сборке $latest'),
      ]),
      // Сеть и YouTube — теперь здесь: обычные пользователи их не видят.
      const _NetPage(),
      SkCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Padding(padding: EdgeInsets.only(bottom: 8), child: SkCap('Общие ключи')),
          keyRow(
            name: 'Spotify',
            desc: 'Запасной поиск и обложки',
            value: _mask(s.ownSpotifyId),
            isShared: shared('spotify', 'id'),
            onEdit: () => showDialog(context: context, builder: (_) => const _SpotifyKeysDialog()),
            onPush: s.ownSpotifyId.isEmpty
                ? null
                : () => push('spotify', {'id': s.ownSpotifyId, 'secret': s.ownSpotifySecret},
                    'Ключи Spotify разосланы всем'),
          ),
          keyRow(
            name: 'ИИ для текстов',
            desc: 'Подгонка таймингов',
            value: _mask(s.ownAiKey),
            isShared: shared('ai', 'key'),
            onEdit: () => showDialog(context: context, builder: (_) => const _AiKeyDialog()),
            onPush: s.ownAiKey.isEmpty
                ? null
                : () => push('ai', {
                      'baseUrl': s.ownAiBaseUrl,
                      'key': s.ownAiKey,
                      'model': s.ownAiModel,
                    }, 'Ключи ИИ разосланы всем'),
          ),
          keyRow(
            name: 'Discord Application ID',
            desc: 'Статус «Слушает Hutred»',
            value: _mask(s.ownDiscordAppId),
            isShared: shared('discord', 'appId'),
            onEdit: () async {
              final v = await AppActions.askText(context,
                  title: 'Application ID Discord',
                  hint: 'Например 1234567890123456789',
                  initial: s.ownDiscordAppId);
              if (v != null) s.discordAppId = v;
            },
            onPush: s.ownDiscordAppId.isEmpty
                ? null
                : () => push('discord', {'appId': s.ownDiscordAppId}, 'Discord ID разослан всем'),
          ),
          keyRow(
            name: 'Сервер Hutred',
            desc: 'Для заблокированного',
            value: HutredRelay.url ?? 'не задан',
            isShared: HutredRelay.url != null,
            onEdit: editRelay,
          ),
          Container(
            padding: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: k.line))),
            child: SkRow(
              filled: false,
              title: 'ИИ-подгонка текста для всех',
              sub: 'Если выключено, кнопку ИИ видишь только ты',
              trailing: SkToggle(
                value: aiForAll,
                onChanged: (v) => push('features', {'aiForEveryone': v},
                    v ? 'Теперь ИИ доступен всем' : 'ИИ теперь только у тебя'),
              ),
            ),
          ),
        ]),
      ),
    ]);
  }
}


/// Поле «сколько секунд длится переход»: вписываешь число (0,1–12,
/// через запятую или точку), Enter или клик мимо — сохранилось.
class _CrossfadeSecondsField extends StatefulWidget {
  const _CrossfadeSecondsField({
    required this.enabled,
    required this.style,
    this.fill,
    this.radius = 8,
  });

  final bool enabled;
  final TextStyle style;
  final Color? fill;
  final double radius;

  @override
  State<_CrossfadeSecondsField> createState() => _CrossfadeSecondsFieldState();
}

class _CrossfadeSecondsFieldState extends State<_CrossfadeSecondsField> {
  final _c = TextEditingController();
  final _focus = FocusNode();

  static String _format(int ms) {
    final tenths = ms ~/ 100;
    final whole = tenths ~/ 10, frac = tenths % 10;
    return frac == 0 ? '$whole' : '$whole,$frac';
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    final s = context.read<SettingsStore>();
    final v = double.tryParse(_c.text.trim().replaceAll(',', '.'));
    if (v != null && v > 0) s.crossfadeMs = (v * 1000).round();
    // Вписали ерунду или вне 0,1–12 — показываем то, что сохранилось.
    _c.text = _format(s.crossfadeMs);
  }

  @override
  Widget build(BuildContext context) {
    final ms = context.select<SettingsStore, int>((s) => s.crossfadeMs);
    // Пока поле не редактируют — показываем текущее значение (его же
    // двигает ползунок).
    if (!_focus.hasFocus && _c.text != _format(ms)) _c.text = _format(ms);
    return SizedBox(
      width: 74,
      child: TextField(
        // Ровная строка: буквы не прыгают при наборе.
        strutStyle: const StrutStyle(forceStrutHeight: true, height: 1.3),
        controller: _c,
        focusNode: _focus,
        enabled: widget.enabled,
        textAlign: TextAlign.center,
        style: widget.style,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
        onSubmitted: (_) => _commit(),
        decoration: InputDecoration(
          isDense: true,
          suffixText: 'с',
          suffixStyle: widget.style,
          filled: widget.fill != null,
          fillColor: widget.fill,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(widget.radius),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}


/// Пункт порядка вкладок: вкладка или закреплённый плейлист («pl:<id>»).
String _navLabel(BuildContext context, String id) {
  if (id.startsWith('pl:')) {
    final p = context.watch<LibraryStore>().playlistById(id.substring(3));
    return p?.name ?? 'Удалённый плейлист';
  }
  return navTabs[id]?.label ?? id;
}

IconData _navIcon(String id) =>
    id.startsWith('pl:') ? Ic.queue_music : (navTabs[id]?.icon ?? Ic.queue_music);

/// Обложка закреплённого плейлиста (у вкладок — null).
Widget? _navArt(BuildContext context, String id, double size) {
  if (!id.startsWith('pl:')) return null;
  final lib = context.watch<LibraryStore>();
  final p = lib.playlistById(id.substring(3));
  if (p == null) return null;
  return SizedBox.square(
    dimension: size,
    child: PlaylistCollage(tracks: lib.tracksOf(p), cover: p.cover, size: size),
  );
}
