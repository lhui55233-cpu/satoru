// 编辑重发/重新回答的孤儿 fork:过期操作留下的版本子对话必须可识别、
// 可回收(抽屉露行、绑上首条 prompt 后恢复版本),版本索引落盘失败
// 不能让它在重启后变成同名裸分支。
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/reply_versions_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

SessionSummary row(String id) => SessionSummary(
  sessionId: id,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  running: false,
  blank: false,
  agentAvailable: true,
);

/// Fails the next [failures] version-index writes, then behaves.
class _FlakyStore extends InMemorySharedPreferencesStore {
  _FlakyStore() : super.empty();

  int failures = 0;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (failures > 0 && key.contains('reply.versions')) {
      failures--;
      return Future.value(false);
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const host = HostRef.local;

  Future<(ProviderContainer, ReplyVersionsController)> open() async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(replyVersionsProvider.future);
    return (container, container.read(replyVersionsProvider.notifier));
  }

  test('过期 fork 记为孤儿:抽屉露行不藏,重启后仍可识别', () async {
    SharedPreferences.setMockInitialValues({});
    final (container, versions) = await open();
    final saved = await versions.recordFork(
      host,
      parentSessionId: 'origin',
      parentPromptSeq: 10,
      childSessionId: 'stale-child',
      edited: true,
      orphaned: true,
    );
    expect(saved, isTrue);
    final index = container.read(replyVersionsProvider).value!;
    expect(index.needsPrompt('stale-child'), isTrue);
    expect(index.isOrphaned('stale-child'), isTrue);
    // 组代表行(origin)与孤儿行都在,不被折叠藏掉。
    expect(index.collapse([row('stale-child'), row('origin')]).map((r) => r.sessionId), ['stale-child', 'origin']);

    final (fresh, _) = await open();
    final restored = fresh.read(replyVersionsProvider).value!;
    expect(restored.isOrphaned('stale-child'), isTrue);
    expect(restored.drawerGroupId('stale-child'), 'origin');
  });

  test('正常等待 prompt 的版本仍折叠隐藏;事后过期标孤儿;绑 prompt 后恢复版本', () async {
    SharedPreferences.setMockInitialValues({});
    final (container, versions) = await open();
    await versions.recordFork(host, parentSessionId: 'origin', parentPromptSeq: 10, childSessionId: 'child');
    var index = container.read(replyVersionsProvider).value!;
    expect(index.isOrphaned('child'), isFalse);
    expect(index.collapse([row('child'), row('origin')]).map((r) => r.sessionId), ['origin']);

    await versions.markOrphaned(host, 'child');
    index = container.read(replyVersionsProvider).value!;
    expect(index.collapse([row('child'), row('origin')]).map((r) => r.sessionId), ['child', 'origin']);

    // 用户打开孤儿行发了第一条:孤儿标记清掉,成为真版本可切换。
    await versions.bindChildPrompt(host, 'child', 12);
    index = container.read(replyVersionsProvider).value!;
    expect(index.isOrphaned('child'), isFalse);
    expect(index.needsPrompt('child'), isFalse);
    final selection = index.selectionFor('origin', 10);
    expect(selection?.versions.map((v) => v.sessionId), ['origin', 'child']);
    // 已绑定的真版本不再被标孤儿。
    await versions.markOrphaned(host, 'child');
    expect(container.read(replyVersionsProvider).value!.isOrphaned('child'), isFalse);
  });

  test('索引落盘失败:内存仍分组,下次更新整表补写', () async {
    SharedPreferences.setMockInitialValues({});
    final store = _FlakyStore()..failures = 2; // 首次写与即时重试都失败
    SharedPreferencesStorePlatform.instance = store;
    final (container, versions) = await open();
    final saved = await versions.recordFork(
      host,
      parentSessionId: 'origin',
      parentPromptSeq: 10,
      childSessionId: 'child',
      orphaned: true,
    );
    expect(saved, isFalse);
    expect(container.read(replyVersionsProvider).value!.isOrphaned('child'), isTrue);
    expect((await store.getAll()).keys.where((k) => k.contains('reply.versions')), isEmpty);

    // 同一条记录重复记(本身无变化)也应把脏索引补写落盘。
    final retried = await versions.recordFork(
      host,
      parentSessionId: 'origin',
      parentPromptSeq: 10,
      childSessionId: 'child',
      orphaned: true,
    );
    expect(retried, isTrue);
    final onDisk = (await store.getAll()).entries.where((e) => e.key.contains('reply.versions')).toList();
    expect(onDisk, hasLength(1));
    expect(onDisk.single.value, contains('child'));
  });

  test('索引存档损坏:覆盖前先备份原文,新记录照常落盘', () async {
    final key = ReplyVersionsController.keyFor(host);
    SharedPreferences.setMockInitialValues({key: '{broken'});
    final (container, versions) = await open();
    final saved = await versions.recordFork(
      host,
      parentSessionId: 'origin',
      parentPromptSeq: 10,
      childSessionId: 'child',
    );
    expect(saved, isTrue);
    expect(container.read(replyVersionsProvider).value!.needsPrompt('child'), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('$key.unread-backup'), '{broken');
    expect(prefs.getString(key), contains('child'));
  });
}
