// 普通分支父子记录与提示行点回解析:引擎不记 parentSession,靠本地记录。
import 'package:dsh_app/state/branch_origin_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fork 记录 child→parent,落盘后新容器读回', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final links = container.read(branchOriginLinksProvider.notifier);
    links.record(childId: 'branch1', parentId: 'origin');
    links.record(childId: 'version1', parentId: 'origin');
    expect(links.parentOf('branch1'), 'origin');
    expect(links.parentOf('version1'), 'origin');
    expect(links.parentOf('origin'), isNull);
    // 自指与空 id 不记。
    links.record(childId: 'x', parentId: 'x');
    links.record(childId: '', parentId: 'origin');
    expect(links.parentOf('x'), isNull);

    await Future<void>.delayed(const Duration(milliseconds: 50));
    final fresh = ProviderContainer();
    addTearDown(fresh.dispose);
    final restored = fresh.read(branchOriginLinksProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(restored.parentOf('branch1'), 'origin');
  });

  test('记录有界:超上限丢最旧,刚记的不丢', () {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final links = container.read(branchOriginLinksProvider.notifier);
    for (var i = 0; i < BranchOriginLinksController.maxLinks + 5; i++) {
      links.record(childId: 'c$i', parentId: 'p');
    }
    expect(container.read(branchOriginLinksProvider), hasLength(BranchOriginLinksController.maxLinks));
    expect(links.parentOf('c0'), isNull);
    expect(links.parentOf('c${BranchOriginLinksController.maxLinks + 4}'), 'p');
  });

  test('删对话顺带清记录:删分支清自己,删原对话清指向它的', () {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final links = container.read(branchOriginLinksProvider.notifier);
    links.record(childId: 'b1', parentId: 'origin');
    links.record(childId: 'b2', parentId: 'origin');
    links.record(childId: 'b3', parentId: 'other');
    links.forgetSessions({'b1'});
    expect(links.parentOf('b1'), isNull);
    expect(links.parentOf('b2'), 'origin');
    links.forgetSessions({'origin'});
    expect(links.parentOf('b2'), isNull);
    expect(links.parentOf('b3'), 'other');
  });

  test('真分支判据:isSeeded 单独不算,必须有父对话证据', () {
    // 普通 seeded 会话(无父证据):不藏历史、不出提示行。
    expect(isConfirmedBranch(isSeeded: true), isFalse);
    expect(isConfirmedBranch(isSeeded: true, engineParentId: ''), isFalse);
    expect(isConfirmedBranch(isSeeded: true, localParentId: ''), isFalse);
    // 旁聊引擎 parentSession / 普通分支本地记录:真分支。
    expect(isConfirmedBranch(isSeeded: true, origin: 'side', engineParentId: 'main'), isTrue);
    expect(isConfirmedBranch(isSeeded: true, localParentId: 'origin'), isTrue);
    // 未 seeded 或子代理:永不算分支。
    expect(isConfirmedBranch(isSeeded: false, localParentId: 'origin'), isFalse);
    expect(isConfirmedBranch(isSeeded: true, origin: 'subagent', engineParentId: 'main'), isFalse);
  });

  test('提示行解析:普通分支靠本地记录有名可点', () {
    expect(resolveBranchParentId(localParentId: 'origin', knownSessionIds: {'origin', 'branch1'}), 'origin');
  });

  test('提示行解析:旁聊引擎 parentSession 优先,不被本地记录盖', () {
    expect(
      resolveBranchParentId(
        engineParentId: 'main',
        localParentId: 'stale',
        knownSessionIds: {'main', 'stale', 'side1'},
      ),
      'main',
    );
  });

  test('提示行解析:原对话已删/查不到降级不可点', () {
    expect(resolveBranchParentId(localParentId: 'gone', knownSessionIds: {'branch1'}), isNull);
    expect(resolveBranchParentId(engineParentId: 'gone', knownSessionIds: {'side1'}), isNull);
    expect(resolveBranchParentId(knownSessionIds: {'branch1'}), isNull);
  });

  test('提示行解析:会话列表未加载时先按记录走', () {
    expect(resolveBranchParentId(localParentId: 'origin', knownSessionIds: null), 'origin');
    expect(resolveBranchParentId(engineParentId: 'main', knownSessionIds: null), 'main');
  });

  test('加载未完成就记新分支:旧存档不被只含新记录的写覆盖', () async {
    SharedPreferences.setMockInitialValues({'branch_origin_links_v1': '{"old-branch":"origin"}'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final links = container.read(branchOriginLinksProvider.notifier);
    // 不等加载完成立刻记一条(冷启动马上分叉)。
    links.record(childId: 'new-branch', parentId: 'origin');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(links.parentOf('old-branch'), 'origin');
    expect(links.parentOf('new-branch'), 'origin');

    final fresh = ProviderContainer();
    addTearDown(fresh.dispose);
    final restored = fresh.read(branchOriginLinksProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(restored.parentOf('old-branch'), 'origin');
    expect(restored.parentOf('new-branch'), 'origin');
  });

  test('存档损坏:覆盖前先备份原文,新记录照常落盘', () async {
    SharedPreferences.setMockInitialValues({'branch_origin_links_v1': '{broken'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final links = container.read(branchOriginLinksProvider.notifier);
    links.record(childId: 'branch1', parentId: 'origin');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('branch_origin_links_v1.unread-backup'), '{broken');
    expect(prefs.getString('branch_origin_links_v1'), contains('branch1'));
  });
}
