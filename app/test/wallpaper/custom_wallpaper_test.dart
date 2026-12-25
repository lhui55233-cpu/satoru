// 换壁纸的持久化:存下再读回是同一张;文件没了就当没设(回默认纯白/主题底),
// 不让一张丢了的壁纸把聊天页和抽屉拖成空白。

import 'dart:io';

import 'package:dsh_app/wallpaper/custom_wallpaper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late File picture;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wallpaper-test');
    picture = File('${dir.path}/wall.png');
    await picture.writeAsBytes([1, 2, 3]);
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  test('save then load returns the same wallpaper', () async {
    final wallpaper = CustomWallpaper(
      path: picture.path,
      width: 1080,
      height: 2400,
      zoom: 1.5,
      alignX: -0.25,
      blur: 0.4,
      lighten: 0.35,
    );
    expect(await CustomWallpaper.save(wallpaper), isTrue);
    expect(await CustomWallpaper.load(), wallpaper);
  });

  test('nothing stored loads as null (default backdrop)', () async {
    expect(await CustomWallpaper.load(), isNull);
  });

  test('a missing picture file loads as null, not a broken wallpaper', () async {
    await CustomWallpaper.save(
      CustomWallpaper(path: '${dir.path}/gone.png', width: 10, height: 10),
    );
    expect(await CustomWallpaper.load(), isNull);
  });

  test('switched off stays stored so it can come back', () async {
    final wallpaper = CustomWallpaper(
      path: picture.path,
      width: 100,
      height: 200,
      on: false,
    );
    await CustomWallpaper.save(wallpaper);
    final loaded = await CustomWallpaper.load();
    expect(loaded, wallpaper);
    expect(loaded!.on, isFalse);
  });
}
