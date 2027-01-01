import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:convert';
import 'dart:io';
import 'package:dsh_app/state/work_account_runtime.dart';
import 'package:dsh_app/state/work_accounts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:dsh_app/state/workbench.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  accountTests();
  runtimeTests();
  cockpitMergeTests();

  test('dispatch lands in queued and persists', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(workbenchProvider.future);
    final task = await container
        .read(workbenchProvider.notifier)
        .dispatch(title: '改书架', detail: '验收:真机横滑', lane: WorkLane.ui, route: DispatchRoute.web, repo: 'satoru');
    expect(task.status, WorkTaskStatus.queued);
    final reloaded = await WorkbenchRepository().load();
    expect(reloaded.single.title, '改书架');
    expect(reloaded.single.route, DispatchRoute.web);
  });

  test('all five dispatch states persist across failure, reopening and acceptance', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(workbenchProvider.future);
    final board = container.read(workbenchProvider.notifier);
    final task = await board.dispatch(title: '任务', detail: '', lane: WorkLane.feature, route: DispatchRoute.api, repo: 'r');
    final seen = {task.status};
    for (final status in [
      WorkTaskStatus.running,
      WorkTaskStatus.failed,
      WorkTaskStatus.queued,
      WorkTaskStatus.running,
      WorkTaskStatus.review,
      WorkTaskStatus.done,
    ]) {
      expect(await board.move(task.id, status, reviewNote: status == WorkTaskStatus.failed ? '退回' : null), isTrue);
      final saved = (await WorkbenchRepository().load()).single;
      expect(saved.status, status);
      seen.add(saved.status);
      if (status == WorkTaskStatus.done) expect(saved.failureReason, isEmpty);
    }
    expect(seen, unorderedEquals(WorkTaskStatus.values));
  });

  test('same repo queues: second running refused', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(workbenchProvider.future);
    final notifier = container.read(workbenchProvider.notifier);
    final a = await notifier.dispatch(title: 'A', detail: '', lane: WorkLane.feature, route: DispatchRoute.api, repo: 'satoru');
    final b = await notifier.dispatch(title: 'B', detail: '', lane: WorkLane.feature, route: DispatchRoute.api, repo: 'satoru');
    expect(await notifier.move(a.id, WorkTaskStatus.running), isTrue);
    expect(await notifier.move(b.id, WorkTaskStatus.running), isFalse);
    expect(await notifier.move(a.id, WorkTaskStatus.review, reviewNote: '看证据'), isTrue);
    expect(await notifier.move(b.id, WorkTaskStatus.running), isTrue);
    final tasks = container.read(workbenchProvider).value!;
    expect(workbenchByStatus(tasks, WorkTaskStatus.review).single.reviewNote, '看证据');
  });

  test('fromJson rejects junk, defaults lane/route/status', () {
    expect(WorkTask.fromJson('x'), isNull);
    expect(WorkTask.fromJson({'id': '1', 'title': ' '}), isNull);
    final t = WorkTask.fromJson({'id': '1', 'title': '粗活'})!;
    expect(t.lane, WorkLane.feature);
    expect(t.status, WorkTaskStatus.queued);
  });

  test('failed state, checklist, dependency, default tab, legacy migration', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(workbenchProvider.future);
    final n = container.read(workbenchProvider.notifier);
    final a = await n.dispatch(title: 'A', detail: '', lane: WorkLane.feature, route: DispatchRoute.api, repo: '', checklist: ['路径存在', '测试过']);
    final b = await n.dispatch(title: 'B', detail: '', lane: WorkLane.feature, route: DispatchRoute.api, repo: '', dependsOnId: a.id);
    expect(await n.move(b.id, WorkTaskStatus.running), isFalse, reason: '前置未完成拒绝');
    await n.toggleCheck(a.id, 0, true);
    expect(await n.move(a.id, WorkTaskStatus.running), isTrue);
    expect(await n.move(a.id, WorkTaskStatus.review), isTrue);
    var tasks = container.read(workbenchProvider).value!;
    expect(workbenchDefaultTab(tasks), WorkTaskStatus.review);
    expect(tasks.firstWhere((t) => t.id == a.id).checklist.first.checked, isTrue);
    expect(tasks.firstWhere((t) => t.id == a.id).timeline.length, greaterThan(2));
    expect(await n.move(a.id, WorkTaskStatus.failed, reviewNote: '编造路径'), isTrue);
    tasks = container.read(workbenchProvider).value!;
    expect(tasks.firstWhere((t) => t.id == a.id).failureReason, '编造路径');
    final legacy = WorkTask.fromJson({'id': '9', 'title': '旧', 'reviewNote': '旧备注'})!;
    expect(legacy.timeline.single.text, contains('旧备注'));
    expect(legacy.checklist, isEmpty);
  });
}


void accountTests() {
  test('mask, countdown, subscription days, quota sort', () {
    expect(maskSecret(''), '未填');
    expect(maskSecret('sk-1234567890abcd'), 'sk-1••••abcd');
    final now = DateTime(2026, 12, 30, 12);
    expect(resetCountdown(now.add(const Duration(days: 2, hours: 3)), now), contains('2天'));
    expect(resetCountdown(now.subtract(const Duration(hours: 1)), now), '已到重置点');
    expect(subscriptionDaysLeft(DateTime(2027, 1, 9), now), 10);
    final sorted = accountsByQuota(const [
      WorkAccount(id: '1', provider: 'ChatGPT', label: 'a', weeklyRemainingPercent: 90),
      WorkAccount(id: '2', provider: 'ChatGPT', label: 'b', weeklyRemainingPercent: 10, isActive: true),
      WorkAccount(id: '3', provider: 'Gemini', label: 'c'),
    ]);
    expect(sorted.map((a) => a.id), ['2', '1', '3']);
  });

  test('activate switches within provider only, pool toggle persists', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(workAccountsProvider.future);
    final n = container.read(workAccountsProvider.notifier);
    await n.add(const WorkAccount(id: '1', provider: 'ChatGPT', label: 'a', isActive: true));
    await n.add(const WorkAccount(id: '2', provider: 'ChatGPT', label: 'b'));
    await n.add(const WorkAccount(id: '3', provider: 'Gemini', label: 'c', isActive: true));
    await n.activate('2');
    await n.togglePool('2', true);
    final accounts = container.read(workAccountsProvider).value!;
    expect(accounts.firstWhere((a) => a.id == '1').isActive, isFalse);
    expect(accounts.firstWhere((a) => a.id == '2').isActive, isTrue);
    expect(accounts.firstWhere((a) => a.id == '2').inApiPool, isTrue);
    expect(accounts.firstWhere((a) => a.id == '3').isActive, isTrue);
    final reloaded = await WorkAccountsRepository().load();
    expect(reloaded.length, 3);
  });
  test('import parse, renewal flag, key stripped from json', () {
    final list = parseWorkAccountsImport('[{"id":"9","provider":"ChatGPT","label":"x","instanceLabel":"实例A","apiKey":"secret-value","mfaEnabled":true}]', DateTime(2026,12,30));
    expect(list.single.instanceLabel, '实例A');
    expect(list.single.toJson().containsKey('apiKey'), isFalse);
    expect(loginNeedsRenewal(WorkAccount(id:'1',provider:'p',label:'l',loginExpiresAt:DateTime(2027,1,1)), DateTime(2026,12,30)), isTrue);
  });
}

void runtimeTests() {
  test('codex usage parse weekly window', () {
    final a = applyCodexUsage(const WorkAccount(id:'1',provider:'ChatGPT',label:'x'), {'plan_type':'business','rate_limit':{'secondary_window':{'used_percent':25.2,'reset_at':2000000000}}});
    expect(a.weeklyRemainingPercent, 75);
    expect(a.plan, 'BUSINESS');
    expect(a.resetAt, isNotNull);
  });
  test('wakeup sends real chat completion request', () async {
    late http.Request seen;
    final runtime = WorkAccountRuntime(MockClient((req) async { seen = req; return http.Response('{}', 200); }));
    final a = await runtime.wakeup(const WorkAccount(id:'1',provider:'DeepSeek',label:'x',apiKey:'k',model:'deepseek-chat'));
    expect(seen.url.toString(), 'https://api.deepseek.com/v1/chat/completions');
    expect(jsonDecode(seen.body)['max_tokens'], 1);
    expect(a.lastStatus, contains('已真唤醒'));
  });
  test('gateway forwards to pool upstream and checks key', () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((req) async { await req.drain<void>(); req.response.headers.contentType = ContentType.json; req.response.write('{"ok":true}'); await req.response.close(); });
    addTearDown(() => upstream.close(force: true));
    final gateway = WorkGateway();
    await HttpOverrides.runZoned(() => gateway.start(() => [WorkAccount(id:'1',provider:'X',label:'x',apiKey:'k',model:'m',inApiPool:true,baseUrl:'http://127.0.0.1:${upstream.port}/v1')], 'gw', port: 0), createHttpClient: _RealHttpOverrides().createHttpClient);
    addTearDown(gateway.stop);
    final client = HttpOverrides.runZoned(() => HttpClient(), createHttpClient: _RealHttpOverrides().createHttpClient); addTearDown(() => client.close(force: true));
    final bad = await (await client.postUrl(Uri.parse('http://127.0.0.1:${gateway.port}/v1/chat/completions'))).close();
    expect(bad.statusCode, 401); await bad.drain<void>();
    final req = await client.postUrl(Uri.parse('http://127.0.0.1:${gateway.port}/v1/chat/completions'));
    req.headers.set('authorization', 'Bearer gw'); req.write('{"model":"m","messages":[]}');
    final resp = await req.close();
    expect(resp.statusCode, 200);
    expect(await utf8.decoder.bind(resp).join(), contains('ok'));
  });
  test('platforms include hark muse pickle gemini and canonicalize', () {
    expect(kWorkPlatforms, containsAll(['Hark','Muse','Pickle','Gemini']));
    expect(canonicalWorkPlatform('hark'), 'Hark');
    expect(canonicalWorkPlatform('MUSE'), 'Muse');
    expect(canonicalWorkPlatform(' pickle '), 'Pickle');
    expect(canonicalWorkPlatform('gemini'), 'Gemini');
    final list = parseWorkAccountsImport('[{"id":"1","provider":"hark","label":"x"}]', DateTime(2026,12,30));
    expect(list.single.provider, 'Hark');
  });
}

void cockpitMergeTests() {
  test('codex usage parses both windows, refresh token stripped from json', () {
    final a = applyCodexUsage(const WorkAccount(id:'1',provider:'ChatGPT',label:'x',refreshToken:'rt-secret'), {
      'plan_type':'pro',
      'rate_limit':{
        'primary_window':{'used_percent':20,'reset_at':2000000000},
        'secondary_window':{'used_percent':60,'reset_at':2000100000},
      },
    });
    expect(a.primaryRemainingPercent, 80);
    expect(a.weeklyRemainingPercent, 40);
    expect(a.health, 'available');
    expect(a.toJson().containsKey('refreshToken'), isFalse);
    expect(a.toJson().containsKey('apiKey'), isFalse);
    final imported = parseWorkAccountsImport('[{"id":"2","provider":"codex","label":"y","refresh_token":"rt-2"}]', DateTime(2026,12,30));
    expect(imported.single.refreshToken, 'rt-2');
    expect(imported.single.provider, 'Codex');
  });
  test('pool selection floor, priority, single, excluded, unknown quota', () {
    const pool = [
      WorkAccount(id:'a',provider:'X',label:'a',inApiPool:true),
      WorkAccount(id:'b',provider:'X',label:'b',inApiPool:true,weeklyRemainingPercent:80),
      WorkAccount(id:'c',provider:'X',label:'c',inApiPool:true,weeklyRemainingPercent:95,health:'cooldown'),
      WorkAccount(id:'d',provider:'X',label:'d',inApiPool:true,primaryRemainingPercent:30,weeklyRemainingPercent:90),
    ];
    final auto = selectPoolCandidates(pool, const WorkPoolConfig(quotaFloor: 10));
    expect(auto.map((a) => a.id), ['b','d'], reason: 'unknown quota fails floor, cooldown out, min window for d');
    final single = selectPoolCandidates(pool, const WorkPoolConfig(routingStrategy:'single_account', priorityAccountIds:['d','b']));
    expect(single.first.id, 'd');
    final failover = selectPoolCandidates(pool, const WorkPoolConfig(quotaFloor: 10), excludedIds: {'b'});
    expect(failover.map((a) => a.id), ['d']);
    final rr = selectPoolCandidates(pool, const WorkPoolConfig(routingStrategy:'round_robin'), cursor: 1);
    expect(rr.first.id, 'b');
  });
  test('pool config round-trips through repository', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = WorkAccountsRepository();
    await repo.savePoolConfig(const WorkPoolConfig(routingStrategy:'single_account', quotaFloor: 25, priorityAccountIds:['a','b']));
    final loaded = await repo.loadPoolConfig();
    expect(loaded.routingStrategy, 'single_account');
    expect(loaded.quotaFloor, 25);
    expect(loaded.priorityAccountIds, ['a','b']);
  });
  test('gateway fails over to next candidate on upstream 5xx', () async {
    var hits = 0;
    final bad = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    bad.listen((req) async { hits++; await req.drain<void>(); req.response.statusCode = 503; await req.response.close(); });
    addTearDown(() => bad.close(force: true));
    final good = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    good.listen((req) async { await req.drain<void>(); req.response.headers.contentType = ContentType.json; req.response.write('{"ok":true}'); await req.response.close(); });
    addTearDown(() => good.close(force: true));
    final gateway = WorkGateway();
    await HttpOverrides.runZoned(() => gateway.start(() => [
      WorkAccount(id:'1',provider:'X',label:'bad',apiKey:'k',model:'m',inApiPool:true,weeklyRemainingPercent:90,baseUrl:'http://127.0.0.1:${bad.port}/v1'),
      WorkAccount(id:'2',provider:'X',label:'good',apiKey:'k',model:'m',inApiPool:true,weeklyRemainingPercent:80,baseUrl:'http://127.0.0.1:${good.port}/v1'),
    ], '', port: 0), createHttpClient: _RealHttpOverrides().createHttpClient);
    addTearDown(gateway.stop);
    final client = HttpOverrides.runZoned(() => HttpClient(), createHttpClient: _RealHttpOverrides().createHttpClient);
    addTearDown(() => client.close(force: true));
    final req = await client.postUrl(Uri.parse('http://127.0.0.1:${gateway.port}/v1/chat/completions'));
    req.write('{"model":"m","messages":[]}');
    final resp = await req.close();
    expect(resp.statusCode, 200);
    expect(await utf8.decoder.bind(resp).join(), contains('ok'));
    expect(hits, 1);
  });
}

class _RealHttpOverrides extends HttpOverrides { @override HttpClient createHttpClient(SecurityContext? c) => super.createHttpClient(c); }
