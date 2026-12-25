// 个人页改名/换头像:盖过形象包、与桌宠解耦、持久化重启保留,清空回默认。

import 'package:dsh_app/pets/pet_prefs.dart';
import 'package:dsh_app/pets/pet_signals.dart' show agentIdentityProvider;
import 'package:dsh_app/pets/pet_state.dart' show noPetId;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('custom name and avatar win over the pack and persist', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final prefs = container.read(petPrefsProvider.notifier);

    await prefs.setCustomName('  阿悟  ');
    await prefs.setCustomAvatar('/support/agent_avatar/avatar_1.jpg');

    final identity = container.read(agentIdentityProvider);
    expect(identity.name, '阿悟');
    expect(identity.avatarPath, '/support/agent_avatar/avatar_1.jpg');

    // 换桌宠不动自定义身份。
    await prefs.setPack(noPetId);
    expect(container.read(agentIdentityProvider).name, '阿悟');

    // 重启(新 container)读回。
    final restarted = ProviderContainer();
    addTearDown(restarted.dispose);
    await restarted.read(petPrefsProvider.notifier).setCustomName('阿悟');
    expect(restarted.read(petPrefsProvider).customAvatarPath, '/support/agent_avatar/avatar_1.jpg');
    expect(restarted.read(agentIdentityProvider).name, '阿悟');
  });

  test('clearing custom name and avatar restores the default identity', () async {
    SharedPreferences.setMockInitialValues({
      'pet.custom_name': '阿悟',
      'pet.custom_avatar': '/support/agent_avatar/avatar_1.jpg',
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final prefs = container.read(petPrefsProvider.notifier);

    await prefs.setCustomName('   ');
    await prefs.setCustomAvatar(null);

    expect(container.read(petPrefsProvider).customName, isNull);
    expect(container.read(petPrefsProvider).customAvatarPath, isNull);
    expect(container.read(agentIdentityProvider).avatarPath, isNull);
  });
}
