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
        home: const PetHomePage(),
      ),
    );
  }

  test('state encode/decode round-trips counts and cartridge', () {
    const state = PetHomeState(cartridge: 'pink-fish', counts: {'gojo': [2, 3, 1]});
    final back = PetHomeState.decode(state.encode());
    expect(back.cartridge, 'pink-fish');
    expect(back.countsFor('gojo'), [2, 3, 1]);
    expect(PetHomeState.decode('损坏').cartridge, 'gojo');
  });

  testWidgets('device buttons count, cartridge switches pet, counts persist', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(buildApp(tester));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pet_home_device')), findsOneWidget);
    expect(find.text('悟鱼烧'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('pet_home_button_0')));
    await tester.pump();
    expect(find.byKey(const ValueKey('pet_home_frame_1')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.textContaining('喂食 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pet_home_cartridge_pink-fish')));
    await tester.pumpAndSettle();
    expect(find.text('小粉鱼'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('pet_home_button_1')));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.textContaining('摸摸 1'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    final saved = PetHomeState.decode(prefs.getString(kPetHomePrefsKey));
    expect(saved.cartridge, 'pink-fish');
    expect(saved.countsFor('gojo'), [1, 0, 0]);
    expect(saved.countsFor('pink-fish'), [0, 1, 0]);
  });
}
