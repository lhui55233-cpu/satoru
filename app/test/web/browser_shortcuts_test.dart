// 浏览器补丰富:内置快捷含 Google/GitHub;最近访问按账号真实记录、可清。

import 'package:dsh_app/ui/web/browser_accounts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('built-in shortcuts include Google and GitHub', () {
    final names = [for (final (name, _) in browserShortcuts) name];
    expect(names, containsAll(['Google', 'GitHub']));
    for (final (_, url) in browserShortcuts) {
      expect(Uri.parse(url).scheme, 'https');
    }
  });

  test('recent history is per account and clearable', () async {
    SharedPreferences.setMockInitialValues({});
    final store = BrowserAccountStore();
    const a = BrowserAccount(id: 'a', name: 'A');
    const b = BrowserAccount(id: 'b', name: 'B');
    await store.recordHistory(a, Uri.parse('https://github.com/x'));
    await store.recordHistory(a, Uri.parse('https://www.google.com'));
    await store.recordHistory(a, Uri.parse('https://github.com/x'));

    expect(await store.loadHistory(a), ['https://github.com/x', 'https://www.google.com']);
    expect(await store.loadHistory(b), isEmpty);

    await store.clearHistory(a);
    expect(await store.loadHistory(a), isEmpty);
  });
}
