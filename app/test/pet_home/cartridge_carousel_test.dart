import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/pet_home.dart';
import 'package:dsh_app/ui/pet_home/cartridge_carousel.dart';
import 'package:dsh_app/ui/pet_home/pet_home_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

double scaleOf(WidgetTester tester, String id) {
  final transform = tester.widget<Transform>(find.byKey(ValueKey('pet_home_cartridge_scale_$id')));
  return transform.transform.storage[0];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget buildApp(WidgetTester tester, {bool disableAnimations = false}) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return ProviderScope(
      child: MaterialApp(
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        theme: buildLightTheme(),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: disableAnimations),
          child: PetHomePage(clock: () => DateTime(2026, 12, 26, 10)),
        ),
      ),
    );
  }

  testWidgets('selected cartridge is enlarged, neighbours shrink back', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(buildApp(tester));
    await tester.pumpAndSettle();

    expect(scaleOf(tester, 'gojo'), closeTo(1.0, 0.01));
    expect(scaleOf(tester, 'whale-girl'), lessThan(0.9));
  });

  testWidgets('tap cartridge switches pet and recentres enlarged', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(buildApp(tester));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('pet_home_cartridge_whale-girl')));
    await tester.pumpAndSettle();

    expect(find.text('鲸娘'), findsWidgets);
    expect(scaleOf(tester, 'whale-girl'), closeTo(1.0, 0.01));
    final prefs = await SharedPreferences.getInstance();
    expect(PetHomeState.decode(prefs.getString(kPetHomePrefsKey)).cartridge, 'whale-girl');
  });

  testWidgets('dragging carousel selects the centred cartridge on settle', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(buildApp(tester));
    await tester.pumpAndSettle();

    await tester.drag(find.byKey(const ValueKey('pet_home_cartridges')), const Offset(-220, 0));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(PetHomeState.decode(prefs.getString(kPetHomePrefsKey)).cartridge, isNot('gojo'));
    expect(scaleOf(tester, 'gojo'), lessThan(0.9));
  });

  testWidgets('reduced motion: tap switches immediately without animation', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(buildApp(tester, disableAnimations: true));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('pet_home_cartridge_whale-girl')));
    await tester.pump();
    await tester.pump();

    expect(scaleOf(tester, 'whale-girl'), closeTo(1.0, 0.01));
    final prefs = await SharedPreferences.getInstance();
    expect(PetHomeState.decode(prefs.getString(kPetHomePrefsKey)).cartridge, 'whale-girl');
  });

  test('palette covers every cartridge with pastel shell', () {
    for (final cart in petCartridges) {
      expect(cartridgePalette[cart.id], isNotNull, reason: cart.id);
    }
  });
}
