// 旁聊父子关系、结论回带组装、同任务批量与逐次三样的壳侧守卫。
import 'package:dsh_app/state/approval_policy.dart';
import 'package:dsh_app/state/dsh_control_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_client/dsh_client.dart';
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
    for (final action in [
      'delete_session',
      'stop_engine',
      'create_session',
      'install_plugin',
      'task',
      'rename_session',
      'switch_session',
      'set_engine_setting',
      'set_plugin_config',
      'set_shell_setting',
    ]) {
      expect(req(action).neverGrant, isTrue, reason: action);
    }
    expect(req('delete_session').dangerous, isTrue);
    expect(req('stop_engine').dangerous, isTrue);
    expect(req('switch_model').neverGrant, isFalse);
    // 开旁聊默认允许不弹卡;其余逐次的 autoAllowed 都是假。
    expect(req('create_session').autoAllowed, isTrue);
    for (final action in ['delete_session', 'stop_engine', 'install_plugin', 'rename_session', 'switch_session']) {
      expect(req(action).autoAllowed, isFalse, reason: action);
    }
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final grants = container.read(dshControlGrantsProvider.notifier);
    expect(grants.isGranted(req('create_session')), isTrue);
    // 设置里关掉开旁聊授权就留卡逐次问;默认开。
    expect(grants.isGranted(req('create_session'), sideChatAutoAllow: false), isFalse);
    expect(const AppSettings().sideChatAutoAllow, isTrue);
    expect(grants.isGranted(req('delete_session')), isFalse);
    expect(grants.isGranted(req('install_plugin')), isFalse);
    // 内置浏览器打开/点击/填写默认允许,关掉开关就留卡;只读始终免卡;
    // 提交类点击永远逐次,开关打开也不放行。
    expect(const AppSettings().browserAutoAllow, isTrue);
    expect(grants.isGranted(req('browser_open')), isTrue);
    expect(grants.isGranted(req('browser_click')), isTrue);
    expect(grants.isGranted(req('browser_open'), browserAutoAllow: false), isFalse);
    expect(grants.isGranted(req('browser_read'), browserAutoAllow: false), isTrue);
    expect(grants.isGranted(req('browser_list_environments'), browserAutoAllow: false), isTrue);
    const submit = DshControlRequest(
      action: 'browser_click',
      args: {'text': '提交'},
      summary: '提交',
    );
    expect(submit.dangerous, isTrue);
    expect(grants.isGranted(submit), isFalse);
    // 改名/切换对话默认逐次,开关打开才免卡;删对话不受开关影响。
    expect(const AppSettings().sessionManageAutoAllow, isFalse);
    expect(grants.isGranted(req('rename_session')), isFalse);
    expect(grants.isGranted(req('switch_session'), sessionManageAutoAllow: true), isTrue);
    expect(grants.isGranted(req('delete_session'), sessionManageAutoAllow: true), isFalse);
    // 读当前页/生成图片/素材箱默认逐次,各自开关打开才免卡。
    const settings = AppSettings();
    expect(settings.aiToolAutoAllowed('read_web'), isFalse);
    expect(settings.aiToolAutoAllowed('image_generate'), isFalse);
    expect(settings.aiToolAutoAllowed('generate_image'), isFalse);
    for (final name in ['generate_image', 'image_generate']) {
      expect(classifyApproval(name, null).risk, ApprovalRisk.danger);
    }
    expect(settings.aiToolAutoAllowed('file_push'), isFalse);
    expect(settings.aiToolAutoAllowed('bash'), isFalse);
    const opened = AppSettings(readWebAutoAllow: true, imageGenerateAutoAllow: true, fileDropAutoAllow: true);
    expect(opened.aiToolAutoAllowed('read_web'), isTrue);
    expect(opened.aiToolAutoAllowed('image_generate'), isTrue);
    expect(opened.aiToolAutoAllowed('generate_image'), isTrue);
    expect(opened.aiToolAutoAllowed('file_pull'), isTrue);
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

  test('回带去重:已 settle 不再认领,状态文案带状态', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final links = container.read(sideChatLinksProvider.notifier);
    links.record(link('c1', 'p1'));
    expect(links.trySettle('c1', status: SideChatStatus.done, conclusion: '好'), isTrue);
    expect(links.trySettle('c1', status: SideChatStatus.done, conclusion: '又来'), isFalse);
    expect(links.parentOf('c1')?.conclusion, '好');
    expect(sideChatRelationLabel(SideChatStatus.running), '旁聊 · 干活中');
    expect(sideChatRelationLabel(SideChatStatus.done), '旁聊 · 已汇报');
    expect(sideChatRelationLabel(SideChatStatus.failed), '旁聊 · 没跑成');
  });

  test('callId 缺失 fail-closed,不匹配第一条旧调用', () {
    const item = ToolChatItem(
      callId: 'c1',
      name: 'dsh_control',
      arguments: '{"action":"delete_session","sessionId":"s1"}',
      status: ToolStatus.awaitingApproval,
    );
    expect(
      DshControlRequest.parse(
        const ApprovalRequest(eventId: 'e1', sessionId: 's1', toolName: 'dsh_control'),
        const [item],
      ),
      isNull,
    );
    expect(
      DshControlRequest.parse(
        const ApprovalRequest(eventId: 'e1', sessionId: 's1', toolName: 'dsh_control', callId: 'other'),
        const [item],
      ),
      isNull,
    );
    expect(
      DshControlRequest.parse(
        const ApprovalRequest(eventId: 'e1', sessionId: 's1', toolName: 'dsh_control', callId: 'c1'),
        const [item],
      )?.action,
      'delete_session',
    );
  });

  test('请求带 action+params 时不靠 transcript 条目也能 parse(默认允许生效)', () {
    final req = DshControlRequest.parse(
      const ApprovalRequest(
        eventId: 'e9',
        sessionId: 's1',
        toolName: 'dsh_control',
        reason: '开旁聊',
        raw: {
          'action': 'create_session',
          'params': {'title': '旁聊', 'task': '干活'},
        },
      ),
      const [],
    );
    expect(req?.action, 'create_session');
    expect(req?.args['title'], '旁聊');
    expect(req?.autoAllowed, isTrue);
  });

  test('旁聊任务夹密钥壳侧拒,不建会话', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await expectLater(
      executeDshControl(
        container,
        const DshControlRequest(
          action: 'create_session',
          args: {'title': '旁聊', 'task': 'api_key=abc123 用这个干活'},
          summary: '开旁聊',
        ),
        ownSessionId: 'p1',
        setModel: (_) async => true,
      ),
      throwsA(predicate((e) => '$e'.contains('不许带密钥'))),
    );
  });

  test('install_plugin 来源超长/完整性格式壳侧拒', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    Future<String> run(Map<String, Object?> args) => executeDshControl(
      container,
      DshControlRequest(action: 'install_plugin', args: args, summary: '装插件'),
      confirmed: true,
      ownSessionId: 'p1',
      setModel: (_) async => true,
    );
    await expectLater(
      run({'plugin': 'x', 'spec': 'a' * 241}),
      throwsA(predicate((e) => '$e'.contains('来源太长'))),
    );
    await expectLater(
      run({
        'plugin': 'x',
        'integrity': {'version': '1.0.0', 'integrity': 'md5-abc'},
      }),
      throwsA(predicate((e) => '$e'.contains('integrity'))),
    );
  });

  test('批量执行拒开旁聊,逐个批准', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await expectLater(
      executeDshControl(
        container,
        DshControlRequest(
          action: 'task',
          args: {
            'steps': [
              {'action': 'create_session', 'title': '旁聊', 'task': '干活'},
            ],
          },
          summary: '任务',
        ),
        ownSessionId: 'p1',
        setModel: (_) async => true,
      ),
      throwsA(predicate((e) => '$e'.contains('永远逐次确认'))),
    );
  });

  test('旁聊可见性未设置不落默认值，明确私密后恢复也不发正文', () async {
    SharedPreferences.setMockInitialValues({});
    expect(const AppSettings().sideChatVisibility, SideChatVisibility.unset);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(sideChatVisibilityKey), isFalse);
    await prefs.setBool(sideChatVisibilityKey, false);
    final client = _FakeClient([
      _snapshot([
        _assistant('私密结论'),
        TurnEndedEvent(2, DateTime(2026), const {}, turn: 1, reason: const TurnEndReason('completed')),
      ]),
    ]);
    final claims = <(SideChatStatus, String?)>[];
    await watchSideChatConclusion(
      client: client,
      link: link('child', 'parent'),
      recover: true,
      claimSettled: (status, text) {
        claims.add((status, text));
        return true;
      },
    );
    expect(claims, [(SideChatStatus.withheld, null)]);
    expect(client.prompts, isEmpty);
  });

  test('恢复盯梢:快照回合已结束补发一次,去重闸拦第二次', () async {
    SharedPreferences.setMockInitialValues({});
    final ended = TurnEndedEvent(
      2,
      DateTime(2026, 12, 26),
      const {},
      turn: 1,
      reason: const TurnEndReason('completed'),
    );
    final client = _FakeClient([
      _snapshot([_assistant('结论正文'), ended]),
    ]);
    var claimed = false;
    bool claim(SideChatStatus status, String? conclusion) {
      if (claimed) return false;
      claimed = true;
      expect(status, SideChatStatus.done);
      expect(conclusion, '结论正文');
      return true;
    }

    await watchSideChatConclusion(client: client, link: link('c1', 'p1'), claimSettled: claim, recover: true);
    await watchSideChatConclusion(client: client, link: link('c1', 'p1'), claimSettled: claim, recover: true);
    expect(client.prompts.length, 1);
    expect(client.prompts.single.$1, 'p1');
    expect(client.prompts.single.$2, contains('结论正文'));
  });
}

class _FakeClient implements DshClient {
  _FakeClient(this.events);
  final List<DshEvent> events;
  final prompts = <(String, String)>[];

  @override
  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) =>
      Stream.fromIterable(events);

  @override
  Future<String> prompt(
    String sessionId,
    String text, {
    List<PromptImage> images = const [],
    List<String> fileReceiptIds = const [],
    String? requestId,
    PromptMode mode = PromptMode.queue,
    String? timeZone,
  }) async {
    prompts.add((sessionId, text));
    return 'r1';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AssistantMessageEvent _assistant(String text) => AssistantMessageEvent(
  1,
  DateTime(2026, 12, 26),
  const {},
  turn: 1,
  step: 1,
  message: Message(
    id: 'm1',
    role: MessageRole.assistant,
    parts: [TextPart(text)],
    source: const MessageSource('model', {}),
  ),
);

SessionSnapshotEvent _snapshot(List<SessionLogEvent> events) => SessionSnapshotEvent(
  sessionId: 'c1',
  header: SessionHeader(id: 'c1', version: 1, createdAt: DateTime(2026, 12, 26), isSeeded: false),
  cursor: 2,
  events: events,
  hasMore: false,
  projections: SessionProjections.empty,
  assistantRevision: null,
);
