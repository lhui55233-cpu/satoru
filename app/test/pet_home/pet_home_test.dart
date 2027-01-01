import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/pet_home.dart';
import 'package:dsh_app/ui/pet_home/pet_home_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget buildApp(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return ProviderScope(
      child: MaterialApp(
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        theme: buildLightTheme(),
        home: PetHomePage(clock: () => DateTime(2026, 12, 26, 10)),
      ),
    );
  }

  test('state encode/decode round-trips counts, vitals, names, coins', () {
    const state = PetHomeState(
      cartridge: 'whale-girl',
      counts: {
        'gojo': [2, 3, 1],
      },
      vitals: {
        'gojo': [80, 60, 10],
      },
      names: {'gojo': '阿悟鱼'},
      coins: 42,
    );
    final back = PetHomeState.decode(state.encode());
    expect(back.cartridge, 'whale-girl');
    expect(back.countsFor('gojo'), [2, 3, 1]);
    expect(back.vitalsFor('gojo'), [80, 60, 10]);
    expect(back.nameFor('gojo'), '阿悟鱼');
    expect(back.coins, 42);
    expect(PetHomeState.decode('损坏').cartridge, 'gojo');
  });

  test('old archive without new fields gets defaults, no decay', () {
    final back = PetHomeState.decode('{"cartridge":"whale-girl","counts":{"whale-girl":[1,0,0]}}');
    expect(back.cartridge, 'whale-girl');
    expect(back.vitalsFor('whale-girl'), [70, 70, 0]);
    expect(back.coins, 0);
    expect(back.nameFor('whale-girl'), isNull);
  });

  test('offline decay caps at 8 hours', () {
    final then = DateTime(2026, 12, 26, 8);
    final raw = PetHomeState(
      vitals: const {
        'gojo': [90, 90, 90],
      },
      lastSeenMs: then.millisecondsSinceEpoch,
    ).encode();
    final back = PetHomeState.decode(raw, now: then.add(const Duration(hours: 30)));
    expect(back.vitalsFor('gojo'), [90 - 24, 90 - 8, 90 - 8]);
  });

  testWidgets('three buttons drive the screen menu: feed, pat, rename', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(buildApp(tester));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byKey(const ValueKey('pet_home_device')), findsOneWidget);
    expect(find.byKey(const ValueKey('pet_home_bars')), findsOneWidget);
    expect(find.text('饱腹'), findsOneWidget);
    expect(find.text('悟鱼烧'), findsWidgets);
    // 不显示/导入等价入口在卡带下方.
    expect(find.byKey(const ValueKey('pet_home_none')), findsOneWidget);
    expect(find.byKey(const ValueKey('pet_home_import')), findsOneWidget);

    Future<void> tapButton(int i) async {
      await tester.tap(find.byKey(ValueKey('pet_home_button_$i')));
      await tester.pump();
    }

    // 任意钮开菜单 -> 喂食 -> 选食材(牛奶) -> 选碗(陶瓷碗) -> 喂成回宠物画面.
    await tapButton(1);
    expect(find.text('菜单'), findsOneWidget);
    await tapButton(1);
    expect(find.text('选食材'), findsOneWidget);
    await tapButton(1);
    expect(find.text('选一个心仪的猫碗'), findsOneWidget);
    await tapButton(1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('pet_home_frame_1')), findsOneWidget);
    expect(find.text('「微风奢华猫饭」做好啦！'), findsOneWidget);

    // 菜单 -> 右选两次到摸摸 -> 确认.
    await tapButton(0);
    await tapButton(2);
    await tapButton(2);
    await tapButton(1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('pet_home_frame_2')), findsOneWidget);

    // 菜单 -> 改名 -> 输入 -> 中间钮保存.
    await tapButton(1);
    await tapButton(2);
    await tapButton(2);
    await tapButton(2);
    await tapButton(1);
    expect(find.byKey(const ValueKey('pet_home_rename_input')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('pet_home_rename_input')), '小悟');
    await tapButton(1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('我有新名字啦：小悟'), findsOneWidget);
    expect(find.text('小悟'), findsWidgets);

    // 卡带切换同步 + 数值落盘.
    await tester.tap(find.byKey(const ValueKey('pet_home_cartridge_whale-girl')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('鲸娘'), findsWidgets);

    final prefs = await SharedPreferences.getInstance();
    final saved = PetHomeState.decode(prefs.getString(kPetHomePrefsKey));
    expect(saved.cartridge, 'whale-girl');
    expect(saved.countsFor('gojo'), [1, 1, 0]);
    // 喂食 饱腹 70+25=95/亲密度+2;摸摸 心情 70+8=78/亲密度再+3.
    expect(saved.vitalsFor('gojo'), [95, 78, 5]);
    expect(saved.nameFor('gojo'), '小悟');
    // 气泡/帧/名字闪的定时器跑完,免得 test 结束时还有 pending timer.
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('pet wanders only when visible, then chases the ball and reacts to touch', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final page = buildApp(tester);
    Widget view(bool visible) => TickerMode(enabled: visible, child: page);
    await tester.pumpWidget(view(true));
    await tester.pump(const Duration(milliseconds: 500));
    final pet = find.byKey(const ValueKey('pet_home_pet_tap'));
    AlignmentGeometry position() =>
        tester.widget<AnimatedAlign>(find.ancestor(of: pet, matching: find.byType(AnimatedAlign)).first).alignment;
    final start = position();
    await tester.pumpWidget(view(false));
    await tester.pump(const Duration(seconds: 4));
    expect(position(), start);
    await tester.pumpWidget(view(true));
    await tester.pump(const Duration(milliseconds: 3300));
    expect(position(), isNot(start));
    for (final button in [1, 2, 1]) {
      await tester.tap(find.byKey(ValueKey('pet_home_button_$button')));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('pet_home_ball')), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(pet);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('pet_home_hearts')), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('full pet refuses food and stays on bowl page', (tester) async {
    SharedPreferences.setMockInitialValues({
      kPetHomePrefsKey: const PetHomeState(
        vitals: {
          'gojo': [99, 70, 0],
        },
      ).encode(),
    });
    await tester.pumpWidget(buildApp(tester));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byKey(const ValueKey('pet_home_button_1')));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('选一个心仪的猫碗'), findsOneWidget);
    expect(find.text('吃不下啦'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('night: pet sleeps with Zzz and sleeping status', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          theme: buildLightTheme(),
          home: PetHomePage(clock: () => DateTime(2026, 12, 26, 23)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('睡着了，Z z z…'), findsOneWidget);
    expect(find.text('Z'), findsOneWidget);
  });
}
