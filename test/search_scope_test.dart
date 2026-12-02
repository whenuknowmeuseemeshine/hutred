import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hutred/services/library_store.dart';
import 'package:hutred/services/player_service.dart';
import 'package:hutred/services/settings_store.dart';
import 'package:hutred/services/soundcloud_source.dart';
import 'package:hutred/services/youtube_source.dart';
import 'package:hutred/ui/screens/search_screen.dart';
import 'package:hutred/ui/theme.dart';
import 'package:hutred/ui/widgets/style_bits.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('search shows three controls and finds saved playlists',
      (tester) async {
    final settings = SettingsStore();
    final store = LibraryStore();
    final player = PlayerService(
      youtube: YoutubeSource(),
      soundcloud: SoundcloudSource(),
    );
    addTearDown(settings.dispose);
    addTearDown(store.dispose);
    addTearDown(player.dispose);
    store.createPlaylist('Плейлист для поездок');
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider.value(value: player),
      ],
      child: MaterialApp(
        theme: HutredTheme.build(settings.accent, settings.background, 'mono'),
        home: const SearchScreen(),
      ),
    ));

    expect(
        tester
            .widgetList<StyleChip>(find.byType(StyleChip))
            .map((chip) => chip.label),
        ['Медиатека', 'Треки', 'Плейлисты']);
    await tester.tap(find.text('Медиатека'));
    await tester.pump();
    await tester.tap(find.text('Плейлисты'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'поездок');
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.text('Плейлист для поездок'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 400));
  });
}
