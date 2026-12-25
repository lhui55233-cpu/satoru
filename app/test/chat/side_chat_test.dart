// 旁聊父子关系、结论回带组装、同任务批量与逐次三样的壳侧守卫。
import 'package:dsh_app/state/dsh_control_state.dart';
import 'package:dsh_app/state/side_chat_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

SideChatLink link(String child, String parent) => SideChatLink(
  childId: child,
  parentId: parent,
  title: '查插件',
  task: '把市场查一遍',
  status: SideChatStatus.running,
  createdAt: DateTime(2026, 12, 24),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('父子关系存取:旁聊找主对话,主对话列旁聊', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final links = container.read(sideChatLinksProvider.notifier);
    links.record(link('c1', 'p1'));
    links.record(link('c2', 'p1'));
    links.record(link('c3', 'p2'));
    expect(links.parentOf('c1')?.parentId, 'p1');
    expect(links.childrenOf('p1').map((l) => l.childId), ['c1', 'c2']);
    links.settle('c1', status: SideChatStatus.done, conclusion: '查完了');
    expect(links.parentOf('c1')?.status, SideChatStatus.done);
    expect(links.parentOf('c1')?.conclusion, '查完了');
    // 落盘后新容器能读回。
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('side_chat_links_v1'), contains('c1'));
  });

  test('结论回带:标明旁聊,失败明说', () {
    final ok = buildSideChatReport(link('c1', 'p1'), conclusion: '结论正文', failure: null);
    expect(ok, contains('旁聊「查插件」汇报'));
    expect(ok, contains('结论正文'));
    final bad = buildSideChatReport(link('c1', 'p1'), conclusion: null, failure: '回合报错');
    expect(bad, contains('没跑成'));
    expect(bad, contains('回合报错'));
    final empty = buildSideChatReport(link('c1', 'p1'), conclusion: '  ', failure: null);
    expect(empty, contains('没有留下结论正文'));
  });

  test('同任务批量与逐次三样:免问不覆盖', () {
    DshControlRequest req(String action) => DshControlRequest(action: action, args: const {}, summary: action);
    for (final action in ['delete_session', 'stop_engine', 'create_session', 'install_plugin', 'task']) {
      expect(req(action).neverGrant, isTrue, reason: action);
    }
    expect(req('delete_session').dangerous, isTrue);
    expect(req('stop_engine').dangerous, isTrue);
    expect(req('switch_model').neverGrant, isFalse);
  });

  test('批量执行拒删对话与密钥字段,不执行一半', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    Future<String> run(Map<String, Object?> args) => executeDshControl(
      container,
      DshControlRequest(action: 'task', args: args, summary: '任务'),
      ownSessionId: 'p1',
      setModel: (_) async => true,
    );
    await expectLater(
      run({
        'steps': [
          {'action': 'delete_session', 'sessionId': 's1'},
        ],
      }),
      throwsA(predicate((e) => '$e'.contains('永远逐次确认'))),
    );
    await expectLater(
      run({
        'steps': [
          {
            'action': 'set_plugin_config',
            'namespace': 'n',
            'path': ['apiKey'],
            'value': 'k',
          },
        ],
      }),
      throwsA(predicate((e) => '$e'.contains('填密钥永远逐次确认'))),
    );
  });
}
