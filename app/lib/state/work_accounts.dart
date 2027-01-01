import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../secrets/secure_storage.dart';
import 'archive_guard.dart';

/// 工作台账号库:借 cockpit-tools 的信息架构自研(不抄代码,CC BY-NC-SA)。
/// 只存本机:账号标签/套餐/工作空间/额度快照手动登记,密钥只存本机面板填入,
/// 界面只露掩码,绝不进聊天与仓库。ChatGPT/Codex 走 wham/usage 真刷新;OpenAI 兼容账号走真请求唤醒与本地网关转发。
const workAutomationInterval = Duration(hours: 1);
const String kWorkAccountsPrefsKey = 'workbench.accounts.v1';
const String kWorkGatewayKeyPrefsKey = 'workbench.gatewayKey.v1';
const String kWorkPoolPrefsKey = 'workbench.pool.v1';

/// 工作台平台选项。Hark/Muse/Pickle 无已知 OpenAI 兼容端点,不编地址:
/// 登记/切换/入池照常,填接口地址+密钥+模型后走真唤醒与网关转发。
const List<String> kWorkPlatforms = [
  'ChatGPT',
  'Codex',
  'Gemini',
  'Hark',
  'Muse',
  'Pickle',
  'DeepSeek',
  'Claude',
  'OpenAI',
  'Antigravity',
  'Kiro',
  'Cursor',
  'Copilot',
  'Windsurf',
  'Grok',
  '自定义',
];

String canonicalWorkPlatform(String raw) {
  final v = raw.trim();
  for (final p in kWorkPlatforms) {
    if (p.toLowerCase() == v.toLowerCase()) return p;
  }
  return v;
}

@immutable
class WorkAccount {
  const WorkAccount({
    required this.id,
    required this.provider,
    required this.label,
    this.plan = '',
    this.workspace = '',
    this.weeklyRemainingPercent = -1,
    this.resetAt,
    this.subscriptionEndsAt,
    this.resetCount = 0,
    this.inApiPool = false,
    this.proxyNote = '',
    this.isActive = false,
    this.apiKey = '',
    this.instanceLabel = '',
    this.loginExpiresAt,
    this.autoWakeup = false,
    this.autoRefresh = false,
    this.nextAutomationAt,
    this.mfaEnabled = false,
    this.baseUrl = '',
    this.model = '',
    this.accountId = '',
    this.lastStatus = '',
    this.refreshToken = '',
    this.primaryRemainingPercent = -1,
    this.primaryResetAt,
    this.health = '',
  });

  final String id;

  /// 服务商,如 ChatGPT / Gemini / DeepSeek。
  final String provider;

  /// 账号标签(她自己起的名字,不强制邮箱)。
  final String label;

  /// 套餐徽标,如 BUSINESS / PLUS / PRO。
  final String plan;
  final String workspace;

  /// 每周剩余百分比 0-100;-1 未登记。
  final int weeklyRemainingPercent;

  /// 额度重置时刻。
  final DateTime? resetAt;

  /// 订阅到期时刻。
  final DateTime? subscriptionEndsAt;

  /// 已重置次数。
  final int resetCount;

  /// 是否加入 API 池。
  final bool inApiPool;

  /// 代理备注(只记备注,不存代理凭据)。
  final String proxyNote;

  /// 同服务商当前启用账号。
  final bool isActive;

  /// 本机密钥,只露掩码。
  final String apiKey;
  final String instanceLabel;
  final DateTime? loginExpiresAt;
  final bool autoWakeup;
  final bool autoRefresh;
  final DateTime? nextAutomationAt;
  final bool mfaEnabled;
  final String baseUrl;
  final String model;
  final String accountId;
  final String lastStatus;

  /// Codex OAuth refresh token,只进安全存储(同 apiKey),不进 prefs/JSON。
  final String refreshToken;

  /// 5 小时窗口剩余百分比 0-100;-1 未登记(每周窗口是 weeklyRemainingPercent)。
  final int primaryRemainingPercent;
  final DateTime? primaryResetAt;

  /// bridge 健康态:available/cooldown/error/auth-required/forbidden;空未判定。
  final String health;

  String get switchTarget => instanceLabel.isEmpty ? provider : jsonEncode([provider, instanceLabel]);

  int? get remaining {
    if (primaryRemainingPercent < 0) return weeklyRemainingPercent < 0 ? null : weeklyRemainingPercent;
    if (weeklyRemainingPercent < 0 || primaryRemainingPercent < weeklyRemainingPercent) return primaryRemainingPercent;
    return weeklyRemainingPercent;
  }

  bool sameLogin(WorkAccount other) =>
      id == other.id &&
      switchTarget == other.switchTarget &&
      accountId == other.accountId &&
      apiKey == other.apiKey &&
      refreshToken == other.refreshToken &&
      baseUrl == other.baseUrl &&
      model == other.model;

  String get maskedKey => maskSecret(apiKey);
  String get maskedRefreshToken => maskSecret(refreshToken);

  WorkAccount copyWith({
    bool? isActive,
    bool? inApiPool,
    int? weeklyRemainingPercent,
    DateTime? resetAt,
    int? resetCount,
    String? apiKey,
    bool? autoWakeup,
    bool? autoRefresh,
    DateTime? nextAutomationAt,
    bool? mfaEnabled,
    DateTime? loginExpiresAt,
    bool replaceLoginExpiry = false,
    bool replaceQuotaWindows = false,
    String? plan,
    String? lastStatus,
    String? refreshToken,
    int? primaryRemainingPercent,
    DateTime? primaryResetAt,
    String? health,
  }) => WorkAccount(
    id: id,
    provider: provider,
    label: label,
    plan: plan ?? this.plan,
    workspace: workspace,
    weeklyRemainingPercent: weeklyRemainingPercent ?? this.weeklyRemainingPercent,
    resetAt: replaceQuotaWindows ? resetAt : resetAt ?? this.resetAt,
    subscriptionEndsAt: subscriptionEndsAt,
    resetCount: resetCount ?? this.resetCount,
    inApiPool: inApiPool ?? this.inApiPool,
    proxyNote: proxyNote,
    isActive: isActive ?? this.isActive,
    apiKey: apiKey ?? this.apiKey,
    instanceLabel: instanceLabel,
    loginExpiresAt: replaceLoginExpiry ? loginExpiresAt : loginExpiresAt ?? this.loginExpiresAt,
    autoWakeup: autoWakeup ?? this.autoWakeup,
    autoRefresh: autoRefresh ?? this.autoRefresh,
    nextAutomationAt: nextAutomationAt ?? this.nextAutomationAt,
    mfaEnabled: mfaEnabled ?? this.mfaEnabled,
    baseUrl: baseUrl,
    model: model,
    accountId: accountId,
    lastStatus: lastStatus ?? this.lastStatus,
    refreshToken: refreshToken ?? this.refreshToken,
    primaryRemainingPercent: primaryRemainingPercent ?? this.primaryRemainingPercent,
    primaryResetAt: replaceQuotaWindows ? primaryResetAt : primaryResetAt ?? this.primaryResetAt,
    health: health ?? this.health,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'provider': provider,
    'label': label,
    'plan': plan,
    'workspace': workspace,
    'weeklyRemainingPercent': weeklyRemainingPercent,
    'resetAt': resetAt?.toIso8601String(),
    'subscriptionEndsAt': subscriptionEndsAt?.toIso8601String(),
    'resetCount': resetCount,
    'inApiPool': inApiPool,
    'proxyNote': proxyNote,
    'isActive': isActive,
    'instanceLabel': instanceLabel,
    'loginExpiresAt': loginExpiresAt?.toIso8601String(),
    'autoWakeup': autoWakeup,
    'autoRefresh': autoRefresh,
    'nextAutomationAt': nextAutomationAt?.toUtc().toIso8601String(),
    'mfaEnabled': mfaEnabled,
    'baseUrl': baseUrl,
    'model': model,
    'accountId': accountId,
    'lastStatus': lastStatus,
    'primaryRemainingPercent': primaryRemainingPercent,
    'primaryResetAt': primaryResetAt?.toIso8601String(),
    'health': health,
  };

  static WorkAccount? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], provider = raw['provider'], label = raw['label'];
    if (id is! String || provider is! String || label is! String || label.trim().isEmpty) return null;
    String s(String k) => raw[k] is String ? raw[k] as String : '';
    DateTime? d(String k) => DateTime.tryParse(s(k));
    return WorkAccount(
      id: id,
      provider: canonicalWorkPlatform(provider),
      label: label,
      plan: s('plan'),
      workspace: s('workspace'),
      weeklyRemainingPercent: raw['weeklyRemainingPercent'] is int
          ? (raw['weeklyRemainingPercent'] as int).clamp(-1, 100)
          : -1,
      resetAt: d('resetAt'),
      subscriptionEndsAt: d('subscriptionEndsAt'),
      resetCount: raw['resetCount'] is int ? raw['resetCount'] as int : 0,
      inApiPool: raw['inApiPool'] == true,
      proxyNote: s('proxyNote'),
      isActive: raw['isActive'] == true,
      apiKey: s('apiKey'),
      instanceLabel: s('instanceLabel'),
      loginExpiresAt: d('loginExpiresAt'),
      autoWakeup: raw['autoWakeup'] == true,
      autoRefresh: raw['autoRefresh'] == true,
      nextAutomationAt: d('nextAutomationAt')?.toLocal(),
      mfaEnabled: raw['mfaEnabled'] == true,
      baseUrl: s('baseUrl').isEmpty ? s('base_url') : s('baseUrl'),
      model: s('model'),
      accountId: s('accountId').isEmpty ? s('account_id') : s('accountId'),
      lastStatus: s('lastStatus'),
      refreshToken: s('refreshToken').isEmpty ? s('refresh_token') : s('refreshToken'),
      primaryRemainingPercent: raw['primaryRemainingPercent'] is int
          ? (raw['primaryRemainingPercent'] as int).clamp(-1, 100)
          : -1,
      primaryResetAt: d('primaryResetAt'),
      health: s('health'),
    );
  }
}

String maskSecret(String secret) {
  final v = secret.trim();
  if (v.isEmpty) return '未填';
  if (v.length <= 8) return '••••';
  return '${v.substring(0, 4)}••••${v.substring(v.length - 4)}';
}

/// 重置倒计时文案;已过重置点提示可刷新登记。
String resetCountdown(DateTime? resetAt, DateTime now) {
  if (resetAt == null) return '重置未登记';
  final diff = resetAt.difference(now);
  if (diff.isNegative) return '已到重置点';
  if (diff.inDays >= 1) return '${diff.inDays}天${diff.inHours % 24}小时后重置';
  if (diff.inHours >= 1) return '${diff.inHours}小时${diff.inMinutes % 60}分后重置';
  return '${diff.inMinutes}分钟后重置';
}

/// 订阅剩余天数;null 未登记,负数已到期。
int? subscriptionDaysLeft(DateTime? endsAt, DateTime now) =>
    endsAt?.difference(DateTime(now.year, now.month, now.day)).inDays;

/// 配额对比排序:启用优先,其次剩余多优先,未登记最后。
List<WorkAccount> accountsByQuota(Iterable<WorkAccount> accounts) {
  final list = accounts.toList()
    ..sort((a, b) {
      if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
      return (b.remaining ?? -1).compareTo(a.remaining ?? -1);
    });
  return List.unmodifiable(list);
}

/// 导入登录态登记(JSON 对象或数组);密钥只进安全存储,解析不落盘。
List<WorkAccount> parseWorkAccountsImport(String raw, DateTime now) {
  final decoded = jsonDecode(raw);
  final list = decoded is List ? decoded : [decoded];
  final ids = <String>{};
  final normalized = <Map<String, Object?>>[];
  for (var i = 0; i < list.length; i++) {
    final entry = list[i];
    if (entry is! Map<String, Object?>) throw const FormatException('账号格式不对');
    final id = entry['id']?.toString().trim();
    final key = id == null || id.isEmpty ? '${now.microsecondsSinceEpoch}-$i' : id;
    if (!ids.add(key)) throw const FormatException('账号 ID 重复');
    normalized.add({
      ...entry,
      'id': key,
      'apiKey': entry['apiKey'] ?? entry['access_token'] ?? entry['accessToken'] ?? entry['token'],
      // An imported file cannot opt a device into billable actions.
      'autoWakeup': false,
      'autoRefresh': false,
      'nextAutomationAt': null,
    });
  }
  final accounts = [for (final item in normalized) ?WorkAccount.fromJson(item)];
  if (accounts.isEmpty || accounts.length != list.length || accounts.any((a) => a.provider.isEmpty)) {
    throw const FormatException('需要平台和账号名');
  }
  return accounts;
}

bool loginNeedsRenewal(WorkAccount a, DateTime now) =>
    a.loginExpiresAt != null && a.loginExpiresAt!.difference(now).inDays < 3;

class WorkAccountsRepository {
  WorkAccountsRepository({Future<SharedPreferences> Function()? preferencesLoader, AppSecureStorage? secure})
    : _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance,
      _secure = secure ?? const AppSecureStorage();
  final Future<SharedPreferences> Function() _preferencesLoader;
  final AppSecureStorage _secure;
  Future<String> _readSecure(String k) async {
    try {
      return await _secure.read(key: k) ?? '';
    } catch (_) {
      throw StateError('无法读取本机安全存储');
    }
  }

  Future<void> _writeSecure(String k, String v) async {
    try {
      v.isEmpty ? await _secure.delete(key: k) : await _secure.write(key: k, value: v);
    } catch (_) {
      throw StateError('无法写入本机安全存储');
    }
  }

  Future<List<WorkAccount>> load() async {
    final preferences = await _preferencesLoader();
    final String? raw;
    try {
      raw = preferences.getString(kWorkAccountsPrefsKey);
    } catch (_) {
      return const <WorkAccount>[];
    }
    final decoded = decodeArchive(raw, archiveListEntries, WorkAccount.fromJson);
    if (decoded.corrupt) await quarantinePrefsArchive(preferences, kWorkAccountsPrefsKey, raw!);
    final out = <WorkAccount>[];
    for (final a in decoded.entries) {
      var key = await _readSecure('workbench.accountKey.${a.id}');
      if (key.isEmpty && a.apiKey.isNotEmpty) {
        key = a.apiKey;
        await _writeSecure('workbench.accountKey.${a.id}', key);
      }
      var refresh = await _readSecure('workbench.accountRefresh.${a.id}');
      if (refresh.isEmpty && a.refreshToken.isNotEmpty) {
        refresh = a.refreshToken;
        await _writeSecure('workbench.accountRefresh.${a.id}', refresh);
      }
      out.add(a.copyWith(apiKey: key, refreshToken: refresh));
    }
    return List.unmodifiable(out);
  }

  Future<void> save(List<WorkAccount> accounts, {List<WorkAccount> previous = const []}) async {
    final preferences = await _preferencesLoader();
    final invalidRaw = await guardPrefsArchiveSave(
      preferences,
      kWorkAccountsPrefsKey,
      archiveListEntries,
      WorkAccount.fromJson,
    );
    if (invalidRaw == null) throw StateError('账号库损坏，未覆盖原数据');
    final existing = {for (final a in previous) a.id: a};
    for (final a in accounts) {
      final old = existing[a.id];
      if (a.refreshToken != old?.refreshToken) await _writeSecure('workbench.accountRefresh.${a.id}', a.refreshToken);
      if (a.apiKey != old?.apiKey) await _writeSecure('workbench.accountKey.${a.id}', a.apiKey);
    }
    final saved = await preferences.setString(
      kWorkAccountsPrefsKey,
      jsonEncode(<Object?>[for (final a in accounts) a.toJson(), ...invalidRaw]),
    );
    if (!saved) throw StateError('账号信息未能保存');
  }

  Future<void> deleteSecrets(String id) async {
    await _writeSecure('workbench.accountKey.$id', '');
    await _writeSecure('workbench.accountRefresh.$id', '');
  }

  Future<WorkPoolConfig> loadPoolConfig() async {
    final raw = (await _preferencesLoader()).getString(kWorkPoolPrefsKey);
    if (raw == null || raw.isEmpty) return const WorkPoolConfig();
    try {
      return WorkPoolConfig.fromJson(jsonDecode(raw));
    } catch (_) {
      return const WorkPoolConfig();
    }
  }

  Future<void> savePoolConfig(WorkPoolConfig config) async =>
      (await _preferencesLoader()).setString(kWorkPoolPrefsKey, jsonEncode(config.toJson()));

  Future<String> loadGatewayKey() async {
    final v = await _readSecure(kWorkGatewayKeyPrefsKey);
    if (v.isNotEmpty) return v;
    final old = (await _preferencesLoader()).getString(kWorkGatewayKeyPrefsKey) ?? '';
    if (old.isNotEmpty) {
      await _writeSecure(kWorkGatewayKeyPrefsKey, old);
      await (await _preferencesLoader()).remove(kWorkGatewayKeyPrefsKey);
    }
    return old;
  }

  Future<void> saveGatewayKey(String key) => _writeSecure(kWorkGatewayKeyPrefsKey, key.trim());
}

final workAccountsRepositoryProvider = Provider<WorkAccountsRepository>((ref) => WorkAccountsRepository());
final workAccountsProvider = AsyncNotifierProvider<WorkAccountsNotifier, List<WorkAccount>>(WorkAccountsNotifier.new);

class WorkAccountsNotifier extends AsyncNotifier<List<WorkAccount>> {
  @override
  Future<List<WorkAccount>> build() => ref.read(workAccountsRepositoryProvider).load();

  Future<void> _writes = Future.value();

  Future<void> _commit(List<WorkAccount> accounts) async {
    final previous = state;
    final repo = ref.read(workAccountsRepositoryProvider);
    final next = AsyncData<List<WorkAccount>>(List.unmodifiable(accounts));
    state = next;
    final write = _writes.then((_) => repo.save(accounts, previous: previous.value ?? const []));
    _writes = write.catchError((Object _) {});
    try {
      await write;
    } catch (_) {
      if (ref.mounted && identical(state, next)) state = previous;
      rethrow;
    }
  }

  Future<void> add(WorkAccount account) async {
    final current = state.value ?? await future;
    await _commit([
      account,
      for (final a in current)
        if (a.id != account.id)
          account.isActive && account.switchTarget == a.switchTarget ? a.copyWith(isActive: false) : a,
    ]);
  }

  /// 切换:同一平台的每个实例分别启用一个账号。
  Future<void> activate(String id) async {
    final current = state.value ?? await future;
    final target = current.where((a) => a.id == id).firstOrNull;
    if (target == null) return;
    await _commit([
      for (final a in current) a.switchTarget == target.switchTarget ? a.copyWith(isActive: a.id == id) : a,
    ]);
  }

  Future<void> togglePool(String id, bool inPool) async {
    final current = state.value ?? await future;
    await _commit([for (final a in current) a.id == id ? a.copyWith(inApiPool: inPool) : a]);
  }

  Future<void> importAccounts(List<WorkAccount> imported) async {
    final current = state.value ?? await future;
    final ids = imported.map((a) => a.id).toSet();
    final active = <String>{};
    WorkAccount unique(WorkAccount a) => a.isActive && !active.add(a.switchTarget) ? a.copyWith(isActive: false) : a;
    await _commit([
      for (final a in imported) unique(a),
      for (final a in current)
        if (!ids.contains(a.id)) unique(a),
    ]);
  }

  Future<void> toggleAutomation(String id, {bool? wakeup, bool? refresh, bool? mfa}) async {
    final current = state.value ?? await future;
    await _commit([
      for (final a in current)
        a.id == id
            ? a.copyWith(
                autoWakeup: wakeup,
                autoRefresh: refresh,
                mfaEnabled: mfa,
                nextAutomationAt: wakeup == true || refresh == true ? DateTime.now().add(workAutomationInterval) : null,
              )
            : a,
    ]);
  }

  List<WorkAccount> get accounts => state.value ?? const [];

  WorkAccount? find(String id) => accounts.where((a) => a.id == id).firstOrNull;

  Future<void> scheduleNext(String id, DateTime time) async {
    await _commit([for (final a in accounts) a.id == id ? a.copyWith(nextAutomationAt: time) : a]);
  }

  // A network response can arrive after the user switched accounts, toggled
  // automation or removed the entry. Preserve these newer local choices.
  Future<void> replace(WorkAccount account, {WorkAccount? renewedFrom}) async {
    final current = find(account.id);
    if (current == null || (!current.sameLogin(account) && (renewedFrom == null || !current.sameLogin(renewedFrom)))) {
      throw StateError('账号已变更，已忽略旧请求结果');
    }
    await _commit([
      for (final a in accounts)
        a.id == account.id
            ? account.copyWith(
                isActive: a.isActive,
                inApiPool: a.inApiPool,
                autoWakeup: a.autoWakeup,
                autoRefresh: a.autoRefresh,
                nextAutomationAt: a.nextAutomationAt,
                mfaEnabled: a.mfaEnabled,
              )
            : a,
    ]);
  }

  Future<void> remove(String id) async {
    final current = state.value ?? await future;
    await _commit([
      for (final a in current)
        if (a.id != id) a,
    ]);
    await ref.read(workAccountsRepositoryProvider).deleteSecrets(id);
  }
}

final workGatewayKeyProvider = FutureProvider<String>(
  (ref) => ref.read(workAccountsRepositoryProvider).loadGatewayKey(),
);

/// 号池路由配置(cockpit pool 并入工作台):策略/配额下限/优先级,非敏感存 prefs,
/// 同步到 bridge 时用同一份;本机网关选号也用同一份,不另建第二套。
@immutable
class WorkPoolConfig {
  const WorkPoolConfig({this.routingStrategy = 'auto', this.quotaFloor = 0, this.priorityAccountIds = const []});
  final String routingStrategy;
  final double quotaFloor;
  final List<String> priorityAccountIds;
  WorkPoolConfig copyWith({String? routingStrategy, double? quotaFloor, List<String>? priorityAccountIds}) =>
      WorkPoolConfig(
        routingStrategy: routingStrategy ?? this.routingStrategy,
        quotaFloor: quotaFloor ?? this.quotaFloor,
        priorityAccountIds: priorityAccountIds ?? this.priorityAccountIds,
      );
  Map<String, Object?> toJson() => {
    'routingStrategy': routingStrategy,
    'quotaFloor': quotaFloor,
    'priorityAccountIds': priorityAccountIds,
  };
  static WorkPoolConfig fromJson(Object? raw) {
    if (raw is! Map) return const WorkPoolConfig();
    return WorkPoolConfig(
      routingStrategy: raw['routingStrategy'] is String ? raw['routingStrategy'] as String : 'auto',
      quotaFloor: raw['quotaFloor'] is num ? (raw['quotaFloor'] as num).toDouble().clamp(0, 100) : 0,
      priorityAccountIds: [
        for (final id in raw['priorityAccountIds'] is List ? raw['priorityAccountIds'] as List : const [])
          if (id is String) id,
      ],
    );
  }
}

const List<(String, String)> kWorkPoolStrategies = [
  ('auto', '额度高优先'),
  ('single_account', '单账号优先'),
  ('random', '随机'),
  ('round_robin', '轮询'),
];

final workPoolConfigProvider = AsyncNotifierProvider<WorkPoolConfigNotifier, WorkPoolConfig>(
  WorkPoolConfigNotifier.new,
);

class WorkPoolConfigNotifier extends AsyncNotifier<WorkPoolConfig> {
  @override
  Future<WorkPoolConfig> build() => ref.read(workAccountsRepositoryProvider).loadPoolConfig();
  Future<void> save(WorkPoolConfig config) async {
    state = AsyncData(config);
    await ref.read(workAccountsRepositoryProvider).savePoolConfig(config);
  }
}
