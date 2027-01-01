import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart';
import 'package:http/http.dart' as http;

import 'work_accounts.dart';

/// 借 cockpit 的接口思路自研:Codex 配额走 wham/usage,唤醒是真发一
/// 次最小模型请求,网关是本机回环 OpenAI 兼容转发。不抄其代码。
String effectiveBaseUrl(WorkAccount a) {
  final raw = a.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  if (raw.isNotEmpty) return raw;
  return switch (a.provider.toLowerCase()) {
    'deepseek' => 'https://api.deepseek.com/v1',
    'gemini' => 'https://generativelanguage.googleapis.com/v1beta/openai',
    'openai' => 'https://api.openai.com/v1',
    _ => '',
  };
}

bool isCodexAccount(WorkAccount a) =>
    a.provider.toLowerCase().contains('chatgpt') || a.provider.toLowerCase().contains('codex');

class WorkAccountRuntime {
  WorkAccountRuntime([http.Client? client]) : _client = client ?? http.Client();
  final http.Client _client;
  static final _quotaFlights = <String, Future<WorkAccount>>{};
  static final _tokenFlights = <String, Future<Map<String, String>>>{};

  /// 刷额度唯一入口:连着 bridge 且是 Codex 账号走 bridge(cockpit 路由,
  /// 401 时 refresh token 单飞刷新重试一次);没连 bridge 走本机直连。
  /// [onTokens] 收到刷新后的新 token,由调用方写回安全存储。
  Future<WorkAccount> refreshQuota(
    WorkAccount a, {
    DshClient? bridge,
    List<WorkAccount> all = const [],
    void Function(String access, String refresh)? onTokens,
  }) {
    final flight = _quotaFlights[a.id];
    if (flight != null) return flight;
    final operation = _refreshQuota(a, bridge: bridge, all: all, onTokens: onTokens);
    _quotaFlights[a.id] = operation;
    return operation.whenComplete(() {
      if (identical(_quotaFlights[a.id], operation)) _quotaFlights.remove(a.id);
    });
  }

  Future<WorkAccount> _refreshQuota(
    WorkAccount a, {
    DshClient? bridge,
    List<WorkAccount> all = const [],
    void Function(String access, String refresh)? onTokens,
  }) async {
    if (bridge != null && isCodexAccount(a) && a.apiKey.trim().isNotEmpty) {
      try {
        return await refreshQuotaViaBridge(bridge, a, all.isEmpty ? [a] : all, onTokens: onTokens);
      } on DshRemoteException catch (e) {
        // 旧引擎没有 cockpit 路由才回退直连;其余错误如实抛,不掩盖。
        if (!e.code.contains('404') && !e.code.contains('route-not-found')) rethrow;
      } on DshProtocolException {
        // 非 HTTP 载体(远程隧道)到不了 bridge,走直连。
      }
    }
    if (a.apiKey.trim().isEmpty) throw StateError('没填密钥/登录令牌,刷不了');
    if (!isCodexAccount(a)) {
      // 通用 OpenAI 兼容接口没有统一额度端点,只验连通,不编百分比。
      final base = effectiveBaseUrl(a);
      if (base.isEmpty) throw StateError('填接口地址后才能刷新');
      final r = await _client
          .get(Uri.parse('$base/models'), headers: {'Authorization': 'Bearer ${a.apiKey.trim()}'})
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw StateError('接口返回 ${r.statusCode}');
      return a.copyWith(lastStatus: '接口连通 · 该服务商无统一额度接口,百分比仍手动登记');
    }
    final r = await _client
        .get(
          Uri.parse('https://chatgpt.com/backend-api/wham/usage'),
          headers: {
            'Authorization': 'Bearer ${a.apiKey.trim()}',
            'Accept': 'application/json',
            if (a.accountId.trim().isNotEmpty) 'ChatGPT-Account-Id': a.accountId.trim(),
          },
        )
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw StateError('额度接口返回 ${r.statusCode},令牌可能过期');
    return applyCodexUsage(a, jsonDecode(r.body));
  }

  /// 唤醒唯一入口:连着 bridge 走 bridge 调度(真执行,凭据随请求);
  /// 没连走本机直连最小请求。Codex 账号 bridge 用 wham/usage 真唤醒,
  /// 不要求填接口地址/模型。
  Future<WorkAccount> wakeup(WorkAccount a, {DshClient? bridge, List<WorkAccount> all = const []}) async {
    if (bridge != null) {
      try {
        return await wakeupViaBridge(bridge, a, all.isEmpty ? [a] : all);
      } on DshRemoteException catch (e) {
        if (!e.code.contains('404') && !e.code.contains('route-not-found')) rethrow;
      } on DshProtocolException {
        // 远程隧道到不了 bridge,走直连。
      }
    }
    final base = effectiveBaseUrl(a);
    if (base.isEmpty || a.apiKey.trim().isEmpty) {
      throw StateError('唤醒要填接口地址和密钥;ChatGPT 登录令牌不能直接当 API 密钥');
    }
    if (a.model.trim().isEmpty) throw StateError('填唤醒模型名');
    final r = await _client
        .post(
          Uri.parse('$base/chat/completions'),
          headers: {'Authorization': 'Bearer ${a.apiKey.trim()}', 'Content-Type': 'application/json'},
          body: jsonEncode({
            'model': a.model.trim(),
            'messages': [
              {'role': 'user', 'content': 'hi'},
            ],
            'max_tokens': 1,
          }),
        )
        .timeout(const Duration(seconds: 60));
    if (r.statusCode < 200 || r.statusCode >= 300) throw StateError('唤醒返回 ${r.statusCode}');
    return a.copyWith(lastStatus: '已真唤醒 ${DateTime.now().hour}:${DateTime.now().minute.toString().padLeft(2, '0')}');
  }
}

WorkAccount applyCodexUsage(WorkAccount a, Object? raw) {
  if (raw is! Map) throw StateError('额度响应格式不对');
  final rate = raw['rate_limit'];
  if (rate is! Map) throw StateError('响应里没有额度窗口');
  (int, DateTime?)? window(Object? w) {
    if (w is! Map || w['used_percent'] is! num) return null;
    final used = (w['used_percent'] as num).toDouble().clamp(0, 100);
    final reset = w['reset_at'] is num
        ? DateTime.fromMillisecondsSinceEpoch((w['reset_at'] as num).toInt() * 1000)
        : w['reset_after_seconds'] is num
        ? DateTime.now().add(Duration(seconds: (w['reset_after_seconds'] as num).toInt()))
        : null;
    return ((100 - used).ceil(), reset);
  }

  final primary = window(rate['primary_window']);
  final secondary = window(rate['secondary_window']) ?? primary;
  if (secondary == null) throw StateError('响应里没有额度窗口');
  return a.copyWith(
    weeklyRemainingPercent: secondary.$1,
    resetAt: secondary.$2,
    primaryRemainingPercent: primary?.$1,
    primaryResetAt: primary?.$2,
    plan: raw['plan_type'] is String && (raw['plan_type'] as String).isNotEmpty
        ? (raw['plan_type'] as String).toUpperCase()
        : null,
    health: 'available',
    lastStatus: '额度已真刷新',
  );
}

/// bridge 归一化额度(cockpit quota)落回工作台账号,双窗口+健康态。
WorkAccount applyCockpitQuota(WorkAccount a, CockpitAccount remote) {
  final quota = remote.quota;
  DateTime? at(int? seconds) => seconds == null ? null : DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  return a.copyWith(
    weeklyRemainingPercent: quota?.secondaryWindow?.remainingPercent ?? quota?.primaryWindow?.remainingPercent,
    resetAt: at(quota?.secondaryWindow?.resetAt ?? quota?.primaryWindow?.resetAt),
    primaryRemainingPercent: quota?.primaryWindow?.remainingPercent,
    primaryResetAt: at(quota?.primaryWindow?.resetAt),
    plan: quota?.planType == null || quota!.planType!.isEmpty ? null : quota.planType!.toUpperCase(),
    health: remote.health,
    lastStatus: '额度已真刷新(bridge)',
  );
}

/// 本机回环网关:池内账号轮询转发 /v1/chat/completions,流式透传。
/// 前台运行;锁屏杀后台不保证常驻,界面明说。
class WorkGateway {
  HttpServer? _server;
  int _cursor = 0;
  bool get running => _server != null;
  int? get port => _server?.port;

  Future<void> start(
    List<WorkAccount> Function() pool,
    String gatewayKey, {
    int port = 8317,
    WorkPoolConfig Function()? config,
  }) async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _server!.listen((req) => _handle(req, pool(), gatewayKey, config?.call() ?? const WorkPoolConfig()));
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _handle(HttpRequest req, List<WorkAccount> accounts, String gatewayKey, WorkPoolConfig config) async {
    final pool = accounts.where((a) => a.inApiPool && a.apiKey.isNotEmpty && effectiveBaseUrl(a).isNotEmpty).toList();
    Future<void> json(int code, Object body) async {
      req.response.statusCode = code;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(body));
      await req.response.close();
    }

    if (gatewayKey.isNotEmpty && req.headers.value('authorization') != 'Bearer $gatewayKey') {
      return json(401, {
        'error': {'message': '网关密钥不对'},
      });
    }
    if (req.uri.path == '/health') return json(200, {'ok': true, 'pool': pool.length});
    if (req.uri.path == '/v1/models') {
      return json(200, {
        'object': 'list',
        'data': [
          for (final a in pool) {'id': a.model.isEmpty ? a.provider : a.model, 'object': 'model'},
        ],
      });
    }
    if (req.uri.path != '/v1/chat/completions' || req.method != 'POST')
      return json(404, {
        'error': {'message': 'not found'},
      });
    final candidates = selectPoolCandidates(pool, config, cursor: _cursor);
    if (candidates.isEmpty)
      return json(503, {
        'error': {'message': 'API 池为空、没填接口地址/密钥,或额度低于下限'},
      });
    _cursor++;
    final body = await req.fold<List<int>>([], (b, c) => b..addAll(c));
    // 故障转移:上游 5xx/网络失败换下一个候选,4xx 是请求本身的问题直接透传。
    for (var i = 0; i < candidates.length; i++) {
      final account = candidates[i];
      final client = HttpClient();
      try {
        final upstream = await client.postUrl(Uri.parse('${effectiveBaseUrl(account)}/chat/completions'));
        upstream.headers.contentType = ContentType.json;
        upstream.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${account.apiKey.trim()}');
        upstream.add(body);
        final resp = await upstream.close();
        if (resp.statusCode >= 500 && i + 1 < candidates.length) {
          await resp.drain<void>();
          continue;
        }
        req.response.statusCode = resp.statusCode;
        resp.headers.forEach((name, values) {
          if (name != 'content-length' && name != 'transfer-encoding') req.response.headers.set(name, values);
        });
        await req.response.addStream(resp);
        await req.response.close();
        return;
      } catch (e) {
        if (i + 1 >= candidates.length)
          await json(502, {
            'error': {'message': '上游转发失败'},
          });
      } finally {
        client.close(force: true);
      }
    }
  }
}

/// 账号可用剩余:双窗口取小;都没登记为 null(未知不算 100%,同 bridge pool.js)。
int? accountRemaining(WorkAccount a) {
  final values = [a.primaryRemainingPercent, a.weeklyRemainingPercent].where((v) => v >= 0).toList();
  return values.isEmpty ? null : values.reduce(min);
}

bool _poolEnabled(WorkAccount a) =>
    a.health != 'cooldown' && a.health != 'error' && a.health != 'forbidden' && a.health != 'auth-required';

/// 号池选号,算法与 bridge pool.js 一致:健康过滤、配额下限(未知额度过不了
/// 正下限)、优先级、策略 auto/quota_high_first 额度高优先、single_account
/// 单账号、random 随机、round_robin 本机网关轮询。返回有序候选供故障转移。
List<WorkAccount> selectPoolCandidates(
  List<WorkAccount> pool,
  WorkPoolConfig config, {
  Set<String> excludedIds = const {},
  int cursor = 0,
  Random? random,
}) {
  final eligible = [
    for (final a in pool)
      if (!excludedIds.contains(a.id) &&
          _poolEnabled(a) &&
          (accountRemaining(a) ?? (config.quotaFloor > 0 ? -1 : config.quotaFloor.toInt())) >= config.quotaFloor)
        a,
  ];
  if (eligible.isEmpty) return const [];
  int priority(WorkAccount a) {
    final i = config.priorityAccountIds.indexOf(a.id);
    return i < 0 ? 1 << 30 : i;
  }

  switch (config.routingStrategy) {
    case 'single_account':
      final sorted = [...eligible]..sort((a, b) => priority(a).compareTo(priority(b)));
      return sorted;
    case 'random':
      final shuffled = [...eligible]..shuffle(random ?? Random());
      return shuffled;
    case 'round_robin':
      final start = cursor % eligible.length;
      return [...eligible.sublist(start), ...eligible.sublist(0, start)];
    default: // auto / quota_high_first
      final sorted = [...eligible]
        ..sort((a, b) {
          final pa = priority(a), pb = priority(b);
          if (pa != pb) return pa.compareTo(pb);
          return (accountRemaining(b) ?? -1).compareTo(accountRemaining(a) ?? -1);
        });
      return sorted;
  }
}

// ---- bridge(cockpit 路由)同步:工作台账号是唯一数据源,bridge 只持内存镜像 ----

String cockpitProviderOf(WorkAccount a) => isCodexAccount(a) ? 'codex' : a.provider.toLowerCase();

Map<String, Object?> cockpitSnapshotEntry(WorkAccount a) => {
  'id': a.id,
  'name': a.label,
  'provider': cockpitProviderOf(a),
  if (a.accountId.isNotEmpty) 'accountId': a.accountId,
  'disabled': false,
  'tags': [if (a.plan.isNotEmpty) a.plan, if (a.workspace.isNotEmpty) a.workspace],
  if (a.health.isNotEmpty) 'health': a.health,
  if (a.primaryRemainingPercent >= 0 || a.weeklyRemainingPercent >= 0)
    'quota': {
      if (a.plan.isNotEmpty) 'planType': a.plan.toLowerCase(),
      'rateLimit': {
        if (a.primaryRemainingPercent >= 0)
          'primaryWindow': {
            'usedPercent': 100 - a.primaryRemainingPercent,
            'remainingPercent': a.primaryRemainingPercent,
            if (a.primaryResetAt != null) 'resetAt': a.primaryResetAt!.millisecondsSinceEpoch ~/ 1000,
          },
        if (a.weeklyRemainingPercent >= 0)
          'secondaryWindow': {
            'usedPercent': 100 - a.weeklyRemainingPercent,
            'remainingPercent': a.weeklyRemainingPercent,
            if (a.resetAt != null) 'resetAt': a.resetAt!.millisecondsSinceEpoch ~/ 1000,
          },
      },
    },
};

Future<CockpitAccountsSnapshot> syncCockpitSnapshot(DshClient bridge, List<WorkAccount> accounts) =>
    bridge.snapshotCockpitAccounts([for (final a in accounts) cockpitSnapshotEntry(a)]);

Future<WorkAccount> refreshQuotaViaBridge(
  DshClient bridge,
  WorkAccount a,
  List<WorkAccount> all, {
  void Function(String access, String refresh)? onTokens,
}) async {
  await syncCockpitSnapshot(bridge, all);
  try {
    final remote = await bridge.refreshCodexQuota(
      accountId: a.id,
      accessToken: a.apiKey.trim(),
      chatgptAccountId: a.accountId,
    );
    return applyCockpitQuota(a, remote);
  } on DshRemoteException catch (e) {
    if (e.code != 'cockpit/auth-required' || a.refreshToken.trim().isEmpty) {
      throw StateError(switch (e.code) {
        'cockpit/auth-required' => '登录令牌过期,没填 refresh token 刷不了',
        'cockpit/forbidden' => '额度接口拒绝(403),账号可能被限制',
        'cockpit/rate-limited' => '额度接口限流(429),稍后再刷',
        _ => 'bridge 刷额度失败:${e.message}',
      });
    }
    final tokens = await _refreshTokensSingleFlight(bridge, a);
    onTokens?.call(tokens['accessToken']!, tokens['refreshToken']!);
    final remote = await bridge.refreshCodexQuota(
      accountId: a.id,
      accessToken: tokens['accessToken']!,
      chatgptAccountId: a.accountId,
    );
    return applyCockpitQuota(
      a.copyWith(apiKey: tokens['accessToken'], refreshToken: tokens['refreshToken']),
      remote,
    ).copyWith(lastStatus: '令牌已刷新,额度已真刷新(bridge)');
  }
}

Future<Map<String, String>> _refreshTokensSingleFlight(DshClient bridge, WorkAccount a) {
  final existing = WorkAccountRuntime._tokenFlights[a.id];
  if (existing != null) return existing;
  final operation = bridge.refreshCodexTokens(accountId: a.id, refreshToken: a.refreshToken.trim());
  WorkAccountRuntime._tokenFlights[a.id] = operation;
  return operation.whenComplete(() {
    if (identical(WorkAccountRuntime._tokenFlights[a.id], operation)) WorkAccountRuntime._tokenFlights.remove(a.id);
  });
}

/// 本机切换后同步 bridge 当前账号(revision CAS,冲突时重读再试一次)。
Future<void> switchViaBridge(DshClient bridge, WorkAccount a, List<WorkAccount> all) async {
  var snapshot = await syncCockpitSnapshot(bridge, all);
  try {
    await bridge.switchCockpitAccount(
      accountId: a.id,
      target: cockpitProviderOf(a),
      expectedRevision: snapshot.revision,
    );
  } on DshRemoteException catch (e) {
    if (e.code != 'cockpit/revision-conflict') rethrow;
    snapshot = await bridge.cockpitAccounts();
    await bridge.switchCockpitAccount(
      accountId: a.id,
      target: cockpitProviderOf(a),
      expectedRevision: snapshot.revision,
    );
  }
}

const String kWorkPoolId = 'workbench-pool';

Future<void> syncPoolViaBridge(DshClient bridge, List<WorkAccount> accounts, WorkPoolConfig config) async {
  await syncCockpitSnapshot(bridge, accounts);
  await bridge.saveCockpitPool(
    CockpitPool(
      id: kWorkPoolId,
      label: '工作台号池',
      accountIds: [
        for (final a in accounts)
          if (a.inApiPool) a.id,
      ],
      priorityAccountIds: config.priorityAccountIds,
      routingStrategy: config.routingStrategy == 'round_robin' ? 'auto' : config.routingStrategy,
      quotaFloor: config.quotaFloor,
    ),
  );
}

Future<String> routeViaBridge(DshClient bridge, List<WorkAccount> accounts, WorkPoolConfig config) async {
  await syncPoolViaBridge(bridge, accounts, config);
  final route = await bridge.routeCockpitGateway(kWorkPoolId);
  final id = route['accountId'];
  final account = accounts.where((a) => a.id == id).firstOrNull;
  return account == null ? 'bridge 选中 $id' : 'bridge 选中 ${account.provider} · ${account.label}';
}

String wakeupTaskId(WorkAccount a) => 'wake-${a.id}';

/// 自动唤醒账号 -> bridge wakeup 任务(保留已有任务状态/nextRunAt)。
Future<CockpitWakeupState> syncWakeupViaBridge(DshClient bridge, List<WorkAccount> accounts) async {
  final current = await bridge.cockpitWakeupState();
  final existing = {
    for (final task in current.tasks)
      if (task['id'] is String) task['id'] as String: task,
  };
  final tasks = <Map<String, Object?>>[
    for (final a in accounts)
      if (a.autoWakeup)
        {
          ...?existing[wakeupTaskId(a)],
          'id': wakeupTaskId(a),
          'provider': cockpitProviderOf(a),
          'accountId': a.id,
          'title': '${a.provider} · ${a.label}',
          'enabled': true,
          'nextRunAt': existing[wakeupTaskId(a)]?['nextRunAt'] ?? DateTime.now().toIso8601String(),
        },
  ];
  return bridge.saveCockpitWakeupState(CockpitWakeupState(enabled: true, revision: current.revision, tasks: tasks));
}

Future<WorkAccount> wakeupViaBridge(DshClient bridge, WorkAccount a, List<WorkAccount> all) async {
  await syncWakeupViaBridge(bridge, [for (final x in all) x.id == a.id ? a.copyWith(autoWakeup: true) : x]);
  final result = await bridge.runCockpitWakeupTask(
    wakeupTaskId(a),
    credential: {
      if (isCodexAccount(a)) ...{'accessToken': a.apiKey.trim(), if (a.accountId.isNotEmpty) 'accountId': a.accountId},
      if (effectiveBaseUrl(a).isNotEmpty) 'baseUrl': effectiveBaseUrl(a),
      if (a.apiKey.trim().isNotEmpty) 'apiKey': a.apiKey.trim(),
      if (a.model.trim().isNotEmpty) 'model': a.model.trim(),
    },
  );
  if (result['status'] == 'failed') {
    throw StateError('bridge 唤醒失败:${result['error'] ?? '执行器未配置'}');
  }
  return a.copyWith(
    health: 'available',
    lastStatus: '已真唤醒(bridge) ${DateTime.now().hour}:${DateTime.now().minute.toString().padLeft(2, '0')}',
  );
}
