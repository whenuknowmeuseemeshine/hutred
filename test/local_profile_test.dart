import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hutred/services/local_profile.dart';

void main() {
  late Directory dir;
  const main_ = 'aaaaaaaa-0000-0000-0000-000000000001';
  const fresh = 'aaaaaaaa-0000-0000-0000-000000000002';
  File f(String n) => File('${dir.path}${Platform.pathSeparator}$n');

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hutred-profile');
    await f('library_$main_.json').writeAsString('x' * 500);
    await f('library_$fresh.json').writeAsString('x' * 20);
    await f('wave.json').writeAsString('old');
  });
  tearDown(() => dir.delete(recursive: true));

  test('new account does not get the previous taste', () async {
    final mine = await LocalProfile.fileIn(dir, 'wave', fresh);
    expect(await mine.exists(), isFalse);
    // Владелец устройства получает старые данные, даже если вошёл вторым.
    final owner = await LocalProfile.fileIn(dir, 'wave', main_);
    expect(await owner.readAsString(), 'old');
  });

  test('old data is handed over only once', () async {
    await LocalProfile.fileIn(dir, 'wave', main_);
    await f('library_$fresh.json').writeAsString('x' * 9000);
    expect(await (await LocalProfile.fileIn(dir, 'wave', fresh)).exists(), isFalse);
  });
}
