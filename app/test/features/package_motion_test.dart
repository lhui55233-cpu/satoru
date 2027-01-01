import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/widgets/conversation_share.dart';
import 'package:dsh_app/ui/common/text_shimmer.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_app/ui/theme/motion.dart';
import 'package:dsh_app/ui/workbench/quota_countdown.dart';
import 'package:dsh_app/ui/workbench/work_accounts_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child, {bool visible = true, bool reduced = false}) => ProviderScope(
  child: MaterialApp(
    theme: buildLightTheme(),
    locale: AppLocale.zhCN,
    supportedLocales: AppLocale.supported,
    localizationsDelegates: L10n.localizationsDelegates,
    home: Scaffold(
      body: TickerMode(
        enabled: visible,
        child: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: AppMotionScope(fluid: true, textShimmer: true, child: child),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('登记账号分四组，高级默认折叠', (tester) async {
    tester.view.physicalSize = const Size(420, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const WorkAccountCreatePage()));
    await tester.pumpAndSettle();
    for (final label in ['基本信息', '额度', '连接', '高级']) {
      expect(find.ancestor(of: find.text(label), matching: find.byType(Card)), findsOneWidget);
    }
    expect(find.text('代理备注'), findsNothing);
    await tester.ensureVisible(find.text('高级'));
    await tester.tap(find.text('高级'));
    await tester.pumpAndSettle();
    expect(find.text('代理备注'), findsOneWidget);
  });

  testWidgets('倒计时只在可见且跨过显示边界时刷新，恢复时重算', (tester) async {
    var now = DateTime(2026, 12, 31, 12);
    final reset = now.add(const Duration(minutes: 1, seconds: 5));
    final label = QuotaCountdown(reset, clock: () => now);
    await tester.pumpWidget(_app(label));
    expect(find.text('1分钟后重置'), findsOneWidget);
    now = now.add(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('0分钟后重置'), findsOneWidget);
    await tester.pumpWidget(_app(label, visible: false));
    now = now.add(const Duration(minutes: 2));
    await tester.pump(const Duration(minutes: 2));
    expect(find.text('0分钟后重置'), findsOneWidget);
    await tester.pumpWidget(_app(label));
    expect(find.text('已到重置点'), findsOneWidget);
  });

  testWidgets('流光在隐藏、关闭动画时停止，恢复后只让一条扫光', (tester) async {
    const labels = Column(children: [TextShimmer('x', exclusive: true), TextShimmer('y', exclusive: true)]);
    await tester.pumpWidget(_app(labels));
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.byType(ShaderMask), findsOneWidget);
    await tester.pumpWidget(_app(labels, visible: false));
    await tester.pump(const Duration(seconds: 10));
    expect(find.byType(ShaderMask), findsNothing);
    await tester.pumpWidget(_app(labels));
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.byType(ShaderMask), findsOneWidget);
    await tester.pumpWidget(_app(labels, reduced: true));
    await tester.pump(const Duration(seconds: 10));
    expect(find.byType(ShaderMask), findsNothing);
  });

  testWidgets('旁聊分享时纸飞机飞出，减少动态效果时静止', (tester) async {
    const icon = SharePlane(sending: true);
    await tester.pumpWidget(_app(icon));
    final plane = find.byIcon(Icons.send_rounded);
    final start = tester.getCenter(plane);
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.getCenter(plane).dy, lessThan(start.dy));
    await tester.pumpWidget(_app(icon, reduced: true));
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.getCenter(plane), start);
  });
}
