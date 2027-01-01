import 'dart:io';

import 'dsh_go_api.dart';
import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

typedef CockpitQuotaWindow = ({int? remainingPercent, int? resetAt});
typedef CockpitQuota = ({String? planType, CockpitQuotaWindow? primaryWindow, CockpitQuotaWindow? secondaryWindow});
typedef CockpitAccount = ({String id, String health, CockpitQuota? quota});
typedef CockpitAccountsSnapshot = ({int revision, List<CockpitAccount> accounts});

CockpitAccount _account(JsonMap account) {
  final quota = asMap(account['quota']);
  final limit = asMap(quota?['rateLimit']);
  CockpitQuotaWindow? window(String name) {
    final w = asMap(limit?[name]);
    return w == null ? null : (remainingPercent: asInt(w['remainingPercent']), resetAt: asInt(w['resetAt']));
  }

  return (
    id: account['id'] as String,
    health: account['health'] as String,
    quota: quota == null
        ? null
        : (
            planType: asString(quota['planType']),
            primaryWindow: window('primaryWindow'),
            secondaryWindow: window('secondaryWindow'),
          ),
  );
}

CockpitAccountsSnapshot _snapshot(JsonMap body) =>
    (revision: body['revision'] as int, accounts: (body['accounts'] as List).cast<JsonMap>().map(_account).toList());

class CockpitPool {
  const CockpitPool({
    required this.id,
    required this.label,
    required this.accountIds,
    required this.priorityAccountIds,
    required this.routingStrategy,
    required this.quotaFloor,
  });

  final String id, label, routingStrategy;
  final List<String> accountIds, priorityAccountIds;
  final double quotaFloor;
}

class CockpitWakeupState {
  const CockpitWakeupState({required this.enabled, required this.revision, required this.tasks});

  factory CockpitWakeupState.fromJson(JsonMap body) => CockpitWakeupState(
    enabled: body['enabled'] as bool,
    revision: body['revision'] as int,
    tasks: (body['tasks'] as List).cast<JsonMap>(),
  );

  final bool enabled;
  final int revision;
  final List<JsonMap> tasks;
}

extension CockpitApi on DshClient {
  Future<JsonMap> _cockpit(String path, [JsonMap? body]) async {
    if (!canReachDshGo) throw const DshProtocolException('Cockpit needs an HTTP bridge');
    // Account credentials are device-local. Never forward them to a remote Host.
    final host = connection.baseUri.host;
    if (host != 'localhost' && InternetAddress.tryParse(host)?.isLoopback != true) {
      throw const DshProtocolException('Cockpit needs a local bridge');
    }
    final route = '/dsh-go/v1/cockpit/$path';
    final response = body == null
        ? await connection.get(route, followRedirects: false)
        : await connection.postJson(route, body);
    final data = asMap(tryDecodeJson(response.text));
    if (response.statusCode != 200) {
      final error = asMap(data?['error']);
      final code = asString(error?['code']) ?? 'http-${response.statusCode}';
      throw DshRemoteException('cockpit/$code', asString(error?['message']) ?? 'Cockpit HTTP ${response.statusCode}');
    }
    if (data == null) throw const DshProtocolException('Invalid cockpit response');
    return data;
  }

  Future<CockpitAccountsSnapshot> cockpitAccounts() async => _snapshot(await _cockpit('accounts'));

  Future<CockpitAccountsSnapshot> snapshotCockpitAccounts(List<JsonMap> accounts) async =>
      _snapshot(await _cockpit('accounts/snapshot', {'accounts': accounts}));

  Future<void> switchCockpitAccount({
    required String accountId,
    required String target,
    required int expectedRevision,
  }) async {
    await _cockpit('accounts/switch', {'accountId': accountId, 'target': target, 'expectedRevision': expectedRevision});
  }

  Future<CockpitAccount> refreshCodexQuota({
    required String accountId,
    required String accessToken,
    required String chatgptAccountId,
  }) async {
    final body = await _cockpit('accounts/${Uri.encodeComponent(accountId)}/quota', {
      'accessToken': accessToken,
      if (chatgptAccountId.isNotEmpty) 'accountId': chatgptAccountId,
    });
    return _account(body['account'] as JsonMap);
  }

  Future<Map<String, String>> refreshCodexTokens({required String accountId, required String refreshToken}) async {
    final body = await _cockpit('accounts/${Uri.encodeComponent(accountId)}/token/refresh', {
      'refreshToken': refreshToken,
    });
    final tokens = body['tokens'] as JsonMap;
    return {'accessToken': tokens['accessToken'] as String, 'refreshToken': tokens['refreshToken'] as String};
  }

  Future<void> saveCockpitPool(CockpitPool pool) async {
    await _cockpit('pools/${Uri.encodeComponent(pool.id)}', {
      'label': pool.label,
      'accountIds': pool.accountIds,
      'priorityAccountIds': pool.priorityAccountIds,
      'routingStrategy': pool.routingStrategy,
      'quotaFloor': pool.quotaFloor,
    });
  }

  Future<JsonMap> routeCockpitGateway(String poolId) => _cockpit('gateway/route', {'poolId': poolId});

  Future<CockpitWakeupState> cockpitWakeupState() async => CockpitWakeupState.fromJson(await _cockpit('wakeup/state'));

  Future<CockpitWakeupState> saveCockpitWakeupState(CockpitWakeupState state) async => CockpitWakeupState.fromJson(
    await _cockpit('wakeup/state', {'enabled': state.enabled, 'revision': state.revision, 'tasks': state.tasks}),
  );

  Future<JsonMap> runCockpitWakeupTask(String id, {required JsonMap credential}) =>
      _cockpit('wakeup/tasks/${Uri.encodeComponent(id)}/run', credential);

  Future<void> cancelCockpitWakeupTask(String id) async {
    await _cockpit('wakeup/tasks/${Uri.encodeComponent(id)}/cancel', {});
  }
}
