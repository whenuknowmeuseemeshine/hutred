import 'package:flutter_test/flutter_test.dart';
import 'package:hutred/services/meta_clean.dart';

void main() {
  test('имя файла чистится перед поиском', () {
    expect(MetaClean.query('drugz x emotionz [audiovk.com]'), 'drugz x emotionz');
    expect(MetaClean.query('guardian+angel [audiovk.com]'), 'guardian angel');
    expect(MetaClean.query('i+cry (audiovk com)'), 'i cry');
    expect(MetaClean.query('Song (slowed)'), 'Song (slowed)');
    expect(MetaClean.query('Amazon.com'), 'Amazon.com');
  });

  test('неизвестный исполнитель отделяется по тире', () {
    expect(MetaClean.queries('', 'AQUAKEY-Такая разная любовь'), [
      (artist: 'AQUAKEY', title: 'Такая разная любовь'),
      (artist: '', title: 'AQUAKEY-Такая разная любовь'),
    ]);
    expect(MetaClean.queries('areli777', 'i+cry [audiovk.com]'),
        [(artist: 'areli777', title: 'i cry')]);
  });
}
