// 开子代理后顶栏不变形:子代理胶囊出现时头像仍居中、模型胶囊不被
// 挤成省略号、顶栏高度不变。左无子代理、右 4 个子代理,同宽对照。
import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/pets/pet_signals.dart' show AgentIdentity, agentIdentityProvider;
import 'package:dsh_app/plugins/native/native_state.dart' show nativeChatHeaderActionsProvider;
import 'package:dsh_app/state/agents_state.dart' show HeaderAgents, headerAgentsProvider;
import 'package:dsh_app/state/header_schedule_state.dart' show HeaderSchedules, headerSchedulesProvider;
import 'package:dsh_app/state/hosts_state.dart' show HostRef;
import 'package:dsh_app/state/sessions_state.dart' show CurrentSessionController, currentSessionProvider;
import 'package:dsh_app/themes/theme_pack.dart';
import 'package:dsh_app/ui_config/ui_config_state.dart' show UiOverrides, uiOverridesProvider;
import 'package:dsh_app/ui/chat/chat_header.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_app/ui/theme/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _panel({required bool agents, required String tag}) {
  final theme = buildLightTheme(themePack: ThemePack.pureWhite);
  final themed = theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK'));
  return ProviderScope(
    overrides: [
      agentIdentityProvider.overrideWithValue(const AgentIdentity(name: '阿悟')),
      headerSchedulesProvider.overrideWithValue(const HeaderSchedules()),
      uiOverridesProvider.overrideWithValue(const UiOverrides(host: HostRef.local)),
      nativeChatHeaderActionsProvider.overrideWith((ref, backend) => const []),
      currentSessionProvider.overrideWith(() => _FixedSession()),
      headerAgentsProvider.overrideWith(
        (ref, sessionId) => agents ? const HeaderAgents(children: 4, running: 4) : const HeaderAgents(),
      ),
    ],
    child: MediaQuery(
      data: const MediaQueryData(size: Size(390, 450), padding: EdgeInsets.only(top: 36)),
      child: Theme(
        data: themed,
        child: ColoredBox(
          color: Colors.white,
          child: Stack(
            children: [
              Positioned(
                left: 24,
                right: 24,
                top: 190,
                child: Text(
                  '消息正文应该在顶栏下面,字号不变,不被头像压住。',
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.5,
                    color: themed.colorScheme.onSurface,
                    fontFamily: 'NotoSansCJK',
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: ChatHeader(
                  key: ValueKey('header-$tag'),
                  identity: true,
                  status: const HeaderStatus(StatusTone.busy, '生成中'),
                  detail: 'workspace',
                  identityModel: Container(
                    key: ValueKey('model-$tag'),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                    decoration: BoxDecoration(
                      color: themed.colorScheme.surface,
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: const [BoxShadow(color: Color(0x1A000000), blurRadius: 12, offset: Offset(0, 2))],
                    ),
                    child: const Text(
                      'V4.1 Flash 1017 · 高',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, fontFamily: 'NotoSansCJK'),
                    ),
                  ),
                  onOpenDrawer: () {},
                  onCall: () {},
                  onMore: () {},
                  onIdentityTap: () {},
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _FixedSession extends CurrentSessionController {
  @override
  String? build() => 's1';
}

void main() {
  setUpAll(() async {
    final dir = Platform.environment['DSH_TEST_FONT_DIR'] ?? '';
    final loader = FontLoader('NotoSansCJK');
    for (final name in ['NotoSansCJK-Regular.ttc', 'NotoSansCJK-Bold.ttc']) {
      final file = File('$dir/$name');
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
      }
    }
    await loader.load();
    final icons = FontLoader('DshIcons');
    final iconFile = File('assets/fonts/DshIcons.ttf');
    if (await iconFile.exists()) {
      final bytes = await iconFile.readAsBytes();
      icons.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await icons.load();
  });

  testWidgets('subagents capsule does not deform the identity header', (tester) async {
    tester.view.physicalSize = const Size(1560, 900);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(
          body: AppMotionScope(
            fluid: true,
            progressiveBlur: true,
            child: MediaQuery(
              data: const MediaQueryData(size: Size(780, 450), padding: EdgeInsets.only(top: 36)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _panel(agents: false, tag: 'plain')),
                  Expanded(child: _panel(agents: true, tag: 'agents')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    // Each panel is 390 wide; the avatar stays centred in both.
    final plainAvatar = tester.getCenter(find.byKey(const ValueKey('chat-identity-avatar')).first);
    final agentsAvatar = tester.getCenter(find.byKey(const ValueKey('chat-identity-avatar')).last);
    expect(plainAvatar.dx, closeTo(195, 1));
    expect(agentsAvatar.dx, closeTo(390 + 195, 1));
    expect(agentsAvatar.dy, plainAvatar.dy);

    // The model chip keeps its full width (no ellipsis squeeze).
    final plainModel = tester.getSize(find.byKey(const ValueKey('model-plain')));
    final agentsModel = tester.getSize(find.byKey(const ValueKey('model-agents')));
    expect(agentsModel, plainModel);

    // Header height is identical with and without the capsule.
    final plainHeader = tester.getSize(find.byKey(const ValueKey('header-plain')));
    final agentsHeader = tester.getSize(find.byKey(const ValueKey('header-agents')));
    expect(agentsHeader.height, plainHeader.height);

    await expectLater(find.byType(Scaffold), matchesGoldenFile('chat_header_agents_preview.png'));
  });
}
