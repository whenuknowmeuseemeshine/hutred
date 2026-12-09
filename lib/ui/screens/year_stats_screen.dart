import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/listening_stats.dart';
import '../icons.dart';
import '../theme.dart';
import '../widgets/artwork.dart';
import '../widgets/settings_kit.dart';

/// «Итоги года»: пока — сводка того, что накопилось (любимый исполнитель,
/// трек, сколько минут и т. д.). Красивые «истории», как в Spotify, —
/// следующим шагом, на этих же данных.
class YearStatsScreen extends StatefulWidget {
  const YearStatsScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => const YearStatsScreen()));

  @override
  State<YearStatsScreen> createState() => _YearStatsScreenState();
}

class _YearStatsScreenState extends State<YearStatsScreen> {
  late Future<YearStats> _future;
  final int _year = DateTime.now().year;

  @override
  void initState() {
    super.initState();
    _future = context.read<ListeningStats>().yearTotal(_year);
  }

  Future<void> _reload() async {
    final f = context.read<ListeningStats>().yearTotal(_year);
    setState(() => _future = f);
    await f;
  }

  @override
  Widget build(BuildContext context) {
    final st = HutredStyle.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(st.sharp ? 'ИТОГИ $_year' : 'Итоги $_year'),
      ),
      body: FutureBuilder<YearStats>(
        future: _future,
        builder: (context, snap) {
          final s = snap.data;
          if (s == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
              children: s.ms < 60000 ? _empty(context, s) : _content(context, s),
            ),
          );
        },
      ),
    );
  }

  static const _months = [
    'января', 'февраля', 'марта', 'апреля', 'мая', 'июня',
    'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря',
  ];

  static String _date(DateTime d) => '${d.day} ${_months[d.month - 1]}';

  /// «12-09» → «9 декабря».
  static String _dayLabel(String mmdd) {
    final p = mmdd.split('-');
    final m = int.tryParse(p.first) ?? 1;
    final d = int.tryParse(p.length > 1 ? p[1] : '') ?? 1;
    return '$d ${_months[(m - 1).clamp(0, 11)]}';
  }

  static String _word(int n, String one, String few, String many) {
    final m10 = n % 10, m100 = n % 100;
    if (m10 == 1 && m100 != 11) return '$n $one';
    if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return '$n $few';
    return '$n $many';
  }

  static String _minutes(int ms) => _word(ms ~/ 60000, 'минута', 'минуты', 'минут');

  static String _plays(int n) => _word(n, 'прослушивание', 'прослушивания', 'прослушиваний');

  static const _sourceNames = {
    'youtube': 'YouTube',
    'soundcloud': 'SoundCloud',
    'spotify': 'Spotify',
    'local': 'Свои файлы',
    'url': 'Ссылки и радио',
  };

  List<Widget> _empty(BuildContext context, YearStats s) {
    final k = Sk.of(context);
    return [
      const SizedBox(height: 40),
      Icon(Ic.headphones, size: 48, color: k.muted),
      const SizedBox(height: 16),
      Text('Итоги копятся',
          textAlign: TextAlign.center,
          style: HutredStyle.of(context).display(24)),
      const SizedBox(height: 8),
      Text(
        'Hutred считает, что и сколько ты слушаешь, с ${_date(s.since)}. '
        'Включи музыку — и здесь появятся любимые исполнители и треки.',
        textAlign: TextAlign.center,
        style: k.sub,
      ),
    ];
  }

  List<Widget> _content(BuildContext context, YearStats s) {
    final k = Sk.of(context);
    final st = HutredStyle.of(context);
    final artists = s.topArtists(5);
    final tracks = s.topTracks(5);
    final hour = s.topHour;
    final day = s.topDay;
    final listenedDays = s.days.values.where((v) => v >= 60000).length;

    Widget card(String cap, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SkCard(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SkCap(cap),
              const SizedBox(height: 10),
              ...children,
            ]),
          ),
        );

    Widget big(String value, String label) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value, style: st.display(28)),
            const SizedBox(height: 2),
            Text(label, style: k.sub),
          ]),
        );

    Widget rank(int i, Widget leading, String title, String sub) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            SizedBox(
              width: 22,
              child: Text('${i + 1}', style: k.h.copyWith(color: k.muted)),
            ),
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: k.h),
                Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: k.sub),
              ]),
            ),
          ]),
        );

    Widget cover(String? url) {
      final r = BorderRadius.circular(k.sharp ? 0 : 6);
      return ClipRRect(
        borderRadius: r,
        child: SizedBox.square(
          dimension: 44,
          child: url == null
              ? ColoredBox(color: k.inner, child: Icon(Ic.headphones, size: 20, color: k.muted))
              : Image(
                  image: artworkProvider(url),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => ColoredBox(color: k.inner),
                ),
        ),
      );
    }

    Widget initial(String name) => CircleAvatar(
          radius: 22,
          backgroundColor: k.inner,
          child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(),
              style: k.h),
        );

    final totalSrc = s.sources.values.fold<int>(0, (a, b) => a + b);
    final sources = s.sources.entries.toList()..sort((a, b) => b.value - a.value);

    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 16),
        child: Text('Считаю с ${_date(s.since)}. Полные итоги с историями — в конце года.',
            style: k.sub),
      ),
      card('Всего', [
        Row(children: [
          big('${s.minutes}', _minutes(s.ms).replaceFirst('${s.minutes} ', '')),
          big('${s.plays}', _plays(s.plays).replaceFirst('${s.plays} ', '')),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          big('${s.tracks.length}', 'разных треков'),
          big('${s.artists.length}', 'исполнителей'),
        ]),
        if (listenedDays > 0) ...[
          const SizedBox(height: 14),
          Text('Музыка звучала ${_word(listenedDays, 'день', 'дня', 'дней')}', style: k.sub),
        ],
      ]),
      if (artists.isNotEmpty)
        card('Любимый исполнитель', [
          Text(artists.first.name, style: st.display(30)),
          const SizedBox(height: 4),
          Text('${_minutes(artists.first.ms)} · ${_plays(artists.first.plays)}', style: k.sub),
          if (artists.length > 1) ...[
            const SizedBox(height: 12),
            for (final (i, a) in artists.indexed)
              rank(i, initial(a.name), a.name, _minutes(a.ms)),
          ],
        ]),
      if (tracks.isNotEmpty)
        card('Любимый трек', [
          Row(children: [
            cover(tracks.first.art),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tracks.first.title,
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: st.display(22)),
                Text(tracks.first.artist,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: k.sub),
              ]),
            ),
          ]),
          const SizedBox(height: 6),
          Text('${_plays(tracks.first.plays)} · ${_minutes(tracks.first.ms)}', style: k.sub),
          if (tracks.length > 1) ...[
            const SizedBox(height: 12),
            for (final (i, t) in tracks.indexed)
              rank(i, cover(t.art), t.title, '${t.artist} · ${_plays(t.plays)}'),
          ],
        ]),
      if (hour != null || day != null)
        card('Когда слушаешь', [
          if (hour != null)
            Text('Чаще всего — с ${hour.toString().padLeft(2, '0')}:00 '
                'до ${((hour + 1) % 24).toString().padLeft(2, '0')}:00',
                style: k.h),
          if (day != null) ...[
            const SizedBox(height: 6),
            Text('Самый музыкальный день — ${_dayLabel(day.$1)}: ${_minutes(day.$2)}',
                style: k.sub),
          ],
        ]),
      if (totalSrc > 0)
        card('Откуда музыка', [
          for (final e in sources.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text(_sourceNames[e.key] ?? e.key, style: k.h)),
                Text('${(e.value * 100 / totalSrc).round()}%', style: k.sub),
              ]),
            ),
        ]),
    ];
  }
}

/// Пункт «Итоги года» для настроек.
class YearStatsTile extends StatelessWidget {
  const YearStatsTile({super.key});

  @override
  Widget build(BuildContext context) {
    final stats = context.watch<ListeningStats>().thisDevice;
    final sub = stats == null || stats.ms < 60000
        ? 'Любимые исполнители и треки за год'
        : 'В этом году уже ${stats.minutes} мин музыки';
    return ListTile(
      leading: Icon(Ic.auto_awesome, size: 20),
      title: Text('Итоги ${DateTime.now().year}'),
      subtitle: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Icon(Ic.chevron_right),
      onTap: () => YearStatsScreen.open(context),
    );
  }
}
