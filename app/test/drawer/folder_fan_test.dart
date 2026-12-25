// 文件夹扇形打开:预览卡封顶 +N、扇完落成列表、关闭反向收回。
import 'package:dsh_app/ui/shell/drawer/folder_fan.dart';
import 'package:dsh_app/ui/shell/drawer/folder_header.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(bool open, List<String> titles) => MaterialApp(
  theme: buildLightTheme(),
  home: Scaffold(
    body: DrawerFolderBody(
      open: open,
      previewTitles: titles,
      childrenBuilder: () => [for (final t in titles) Text('row-$t')],
    ),
  ),
);

void main() {
  test('fan angles: middle upright, sides tilt out', () {
    expect(folderFanAngle(2, 5), 0);
    expect(folderFanAngle(0, 5), lessThan(0));
    expect(folderFanAngle(4, 5), greaterThan(0));
    expect(folderFanAngle(0, 1), 0);
  });

  testWidgets('opening fans capped preview cards then lands as list', (tester) async {
    final titles = [for (var i = 0; i < 8; i++) '会话$i'];
    await tester.pumpWidget(_host(false, titles));
    await tester.pumpWidget(_host(true, titles));
    await tester.pump(const Duration(milliseconds: 200));
    // 扇形预览在场:前 5 张 + 一张 +3,列表还没落。
    expect(find.byType(FolderFanStrip), findsOneWidget);
    expect(find.text('+3'), findsOneWidget);
    expect(find.text('row-会话0'), findsNothing);
    await tester.pumpAndSettle();
    // 扇完落成列表,预览撤掉。
    expect(find.byType(FolderFanStrip), findsNothing);
    expect(find.text('row-会话7'), findsOneWidget);
  });

  testWidgets('closing folds the fan back and hides the list', (tester) async {
    final titles = ['甲', '乙', '丙'];
    await tester.pumpWidget(_host(true, titles));
    await tester.pumpAndSettle();
    expect(find.text('row-甲'), findsOneWidget);
    await tester.pumpWidget(_host(false, titles));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(FolderFanStrip), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(FolderFanStrip), findsNothing);
    expect(find.text('row-甲'), findsNothing);
  });
}
