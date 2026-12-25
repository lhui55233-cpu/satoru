// 设置 › 权限 › 操控权限:五开关都在,各接各的原有逻辑——逐次确认开=
// 每次都询问,后台浏览器开关落 prefs。

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:dsh_app/state/control_permissions_state.dart';
import 'package:dsh_app/state/phone_state.dart';
import 'package:dsh_app/ui/settings/control_permissions_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePhone extends PhoneController {
  PhoneConfirmMode? confirmModeSet;

  @override
  PhoneState build() => const PhoneState(
    loaded: true,
    status: PhoneStatus(enabled: true),
    policies: PhonePolicies(confirmMode: PhoneConfirmMode.task),
    disclosureAccepted: true,
  );

  @override
  Future<bool> refresh() async => true;

  @override
  Future<bool> setConfirmMode(PhoneConfirmMode mode) async {
    confirmModeSet = mode;
    state = state.copyWith(policies: state.policies!.withConfirmMode(mode));
    return true;
  }
}

class _FakeOverlay extends PetOverlayController {
  @override
  PetOverlayStatus build() => const PetOverlayStatus(enabled: true, permission: PetOverlayPermission.granted);

  @override
  Future<PetOverlayStatus> refresh() async => state;
}

void main() {
  testWidgets('五开关渲染,逐次确认与后台浏览器接线', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final phone = _FakePhone();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneProvider.overrideWith(() => phone),
          phoneBlockerProvider.overrideWithValue(null),
          petOverlayProvider.overrideWith(_FakeOverlay.new),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: const ControlPermissionsPage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    for (final key in [
      'control-perm-phone',
      'control-perm-confirm-each',
      'control-perm-always-allow',
      'control-perm-browser',
      'control-perm-overlay',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    expect(find.text('操控权限'), findsWidgets);
    expect(find.text('敏感操作逐次确认'), findsOneWidget);
    expect(find.text('后台浏览器操作'), findsOneWidget);

    // 本任务免确认时逐次确认开关是关的;打开它写回每次都询问。
    final confirmSwitch = find.descendant(
      of: find.byKey(const ValueKey('control-perm-confirm-each')),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(confirmSwitch).value, isFalse);
    await tester.tap(confirmSwitch);
    await tester.pump();
    expect(phone.confirmModeSet, PhoneConfirmMode.ask);

    // 后台浏览器默认开;关掉落 prefs。
    final browserSwitch = find.descendant(
      of: find.byKey(const ValueKey('control-perm-browser')),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(browserSwitch).value, isTrue);
    await tester.tap(browserSwitch);
    await tester.pump();
    await tester.pump();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(browserAgentEnabledKey), isFalse);
  });
}
