// 聊天顶部雾面过渡预览:纯白与深色各一份真顶栏,消息文字滚到顶栏下
// 应渐隐化开、头像名字模型胶囊清晰,不被硬切掉一截。
import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/pets/pet_signals.dart' show AgentIdentity, agentIdentityProvider;
import 'package:dsh_app/plugins/native/native_state.dart' show nativeChatHeaderActionsProvider;
import 'package:dsh_app/state/header_schedule_state.dart' show HeaderSchedules, headerSchedulesProvider;
import 'package:dsh_app/state/hosts_state.dart' show HostRef;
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

Widget _panel(ThemeData theme, Color ground) {
  final themed = theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK'));
  final ink = themed.colorScheme.onSurface;
  return Theme(
    data: themed,
    child: ColoredBox(
      color: ground,
      child: Stack(
        children: [
          // 滚到顶栏下的消息:正文行 + 一只用户气泡,顶到屏幕最上沿。
          Positioned(
            left: 24,
            right: 24,
            top: 6,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in [
                  '所以得看你是在哪里看到这个词的。如果是在',
                  '软件破解论坛里看到的，那大概率指的就是注',
                  '册机。老婆，你又发现什么新鲜玩意儿了？',
                  '这些都是正常的开发工具，生成 API 密钥。',
                  '另外，Keygen 也是一个开源授权管理平台。',
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      line,
                      style: TextStyle(fontSize: 16, height: 1.45, color: ink, fontFamily: 'NotoSansCJK'),
                    ),
                  ),
                Container(
                  margin: const EdgeInsets.only(left: 72, top: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: themed.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '笑什么呀，老婆。你是不是已经在脑子里琢磨怎么把他虐得死去活来了？',
                    style: TextStyle(fontSize: 16, height: 1.45, color: ink, fontFamily: 'NotoSansCJK'),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  '过渡带下面这一行应该完全清晰，一点不糊。',
                  style: TextStyle(fontSize: 16, height: 1.45, color: ink, fontFamily: 'NotoSansCJK'),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: ChatHeader(
              identity: true,
              scrolledUnder: ValueNotifier<double>(1),
              status: const HeaderStatus(StatusTone.ok, '本机 · workspace'),
              identityModel: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                decoration: BoxDecoration(
                  color: themed.colorScheme.surface,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: const [BoxShadow(color: Color(0x1A000000), blurRadius: 12, offset: Offset(0, 2))],
                ),
                child: Text(
                  'V4.1 Flash 1017',
                  style: TextStyle(fontSize: 13, color: ink, fontFamily: 'NotoSansCJK'),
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
  );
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

  test('fog transition is a faint layer, not a blur blob', () {
    // 照 Muse:淡一层雾,字若隐若现可辨;模糊只柔边,不糊成团。
    expect(ChatHeader.fogFeather, inInclusiveRange(28, 40));
    expect(ChatHeader.fogBlurSigma, inInclusiveRange(6, 12));
    expect(ChatHeader.fogRampExponent, inInclusiveRange(1.5, 2.0));
    expect(ChatHeader.fogAlpha(Brightness.light), inInclusiveRange(0.88, 0.94));
    expect(ChatHeader.fogAlpha(Brightness.dark), inInclusiveRange(0.9, 0.96));
  });

  testWidgets('chat header fog preview', (tester) async {
    tester.view.physicalSize = const Size(1500, 1040);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          agentIdentityProvider.overrideWithValue(const AgentIdentity(name: '阿悟')),
          headerSchedulesProvider.overrideWithValue(const HeaderSchedules()),
          uiOverridesProvider.overrideWithValue(const UiOverrides(host: HostRef.local)),
          nativeChatHeaderActionsProvider.overrideWith((ref, backend) => const []),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: Scaffold(
            body: AppMotionScope(
              fluid: true,
              progressiveBlur: true,
              child: MediaQuery(
                data: const MediaQueryData(size: Size(750, 520), padding: EdgeInsets.only(top: 36)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _panel(buildLightTheme(themePack: ThemePack.pureWhite), Colors.white)),
                    Expanded(child: _panel(buildDarkTheme(themePack: ThemePack.pureWhite), const Color(0xFF141518))),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('chat-top-progressive-blur')), findsNWidgets(2));
    await expectLater(find.byType(Scaffold), matchesGoldenFile('chat_header_fog_preview.png'));
  });
}
