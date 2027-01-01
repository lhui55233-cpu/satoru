// 编辑 AI 消息:原地替换正文 + 登记表落盘重启还在。
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/state/hidden_messages_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('deriveRows replaces edited assistant text in place', () {
    final rows = deriveRows(
      items: [
        UserChatItem(seq: 1, time: DateTime.utc(2026), text: '问', images: const [], files: const []),
        const AssistantChatItem(id: 'a2', seq: 2, text: '原文', reasoning: ''),
      ],
      editedAssistantTexts: const {2: '编辑版'},
    );
    expect(rows.whereType<AssistantRow>().single.item.text, '编辑版');
  });

  test('edited assistant registry persists and reloads', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(editedAssistantMessagesProvider);
    container.read(editedAssistantMessagesProvider.notifier).edit('s1', 2, '编辑版', host: HostRef.local);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(EditedAssistantMessagesController.prefsKey), contains('编辑版'));

    final reloaded = ProviderContainer();
    addTearDown(reloaded.dispose);
    reloaded.read(editedAssistantMessagesProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final key = HiddenMessagesController.keyFor(HostRef.local, 's1');
    expect(reloaded.read(editedAssistantMessagesProvider)[key]?[2], '编辑版');
  });
}
