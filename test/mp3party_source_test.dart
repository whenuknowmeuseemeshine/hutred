import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hutred/models/track.dart';
import 'package:hutred/services/mp3party_source.dart';

const _page = '''
<div class="track__user-panel" data-js-id="12" data-js-artist-name="Tom &amp; Co" data-js-song-title="It&#39;s > ok"></div>
<div class="track__info-item">3:20</div>
<a class="btn js-download" data-track-id="12" data-download-url="https://dl.mp3party.net/12"></a>
<div class="track__user-panel" data-js-id="13" data-js-artist-name="X" data-js-song-title="Чужая ссылка"></div>
<a class="js-download" data-track-id="13" data-download-url="https://example.com/13"></a>
''';

void main() {
  test('разбирает треки и пропускает чужие ссылки', () {
    final track = Mp3PartySource.parse(_page).single;
    expect(track.artist, 'Tom & Co');
    expect(track.title, "It's > ok");
    expect(track.source, TrackSource.url);
    expect(track.uri, 'https://dl.mp3party.net/12');
    expect(track.durationMs, 200000);
  });

  test('текст ошибки вместо файла — не звук', () {
    expect(Mp3PartySource.looksLikeAudio('failed to get file info: nil'.codeUnits), isFalse);
    expect(Mp3PartySource.looksLikeAudio('<!DOCTYPE html><html>'.codeUnits), isFalse);
    expect(Mp3PartySource.looksLikeAudio([0x49, 0x44, 0x33, 4, 0, 0, 0, 0]), isTrue);
    expect(Mp3PartySource.looksLikeAudio([0xFF, 0xFB, 0x90, 0x64]), isTrue);
  });

  test('код 451 — понятная ошибка', () async {
    final source = Mp3PartySource(client: MockClient((_) async => http.Response('', 451)));
    await expectLater(
      source.search('queen'),
      throwsA(isA<SourceException>().having((e) => e.message, 'message', contains('451'))),
    );
  });
}
