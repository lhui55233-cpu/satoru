import 'dart:convert';

import 'carrier.dart';
import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

const _root = '/dsh-go/v1/cockpit';

class CockpitWindow {
  CockpitWindow(JsonMap json) : remainingPercent = asInt(json['remainingPercent']), resetAt = asInt(json['resetAt']);
  final int? remainingPercent;
  final int? resetAt;
}

class CockpitQuota {
  CockpitQuota(JsonMap json)
    : planType = asString(json['planType']),
      primaryWindow = _window(json, 'primaryWindow'),
      secondaryWindow = _window(json, 'secondaryWindow');

  static CockpitWindow? _window(JsonMap json, String key) {
    final window = asMap(asMap(json['rateLimit'])?[key]);
    return window == null ? null : CockpitWindow(window);
  }

  final String? planType;
  final CockpitWindow? primaryWindow;
  final CockpitWindow? secondaryWindow;
}

class CockpitAccount {
  CockpitAccount(JsonMap json)
    : id = asString(json['id']) ?? '',
      health = asString(json['health']) ?? '',
      quota = switch (asMap(json['quota'])) {
        final data? => CockpitQuota(data),
        null => null,
      };
  final String id;
  final String health;
  final CockpitQuota? quota;
}

int _revision(JsonMap json) =>
    asInt(json['revision']) ?? (throw const DshProtocolException('missing cockpit revision'));

class CockpitAccountsSnapshot {
  CockpitAccountsSnapshot(JsonMap json)
    : revision = _revision(json),
      accounts = asListOrEmpty(json['accounts']).whereType<JsonMap>().map(CockpitAccount.new).toList(),
      currentByTarget = asMapOrEmpty(json['currentByTarget']);
  final int revision;
  final List<CockpitAccount> accounts;
  final JsonMap currentByTarget;
}

class CockpitPool {
  const CockpitPool({
    required this.id,
    required this.label,
    required this.accountIds,
    required this.priorityAccountIds,
    required this.routingStrategy,
    required this.quotaFloor,
  });
  final String id;
  final String label;
  final List<String> accountIds;
  final List<String> priorityAccountIds;
  final String routingStrategy;
  final double quotaFloor;
}

class CockpitWakeupState {
  const CockpitWakeupState({required this.enabled, required this.revision, required this.tasks});
  factory CockpitWakeupState.fromJson(JsonMap json) => CockpitWakeupState(
    enabled: json['enabled'] == true,
    revision: _revision(json),
    tasks: (asList(json['tasks']) ?? (throw const DshProtocolException('missing wakeup tasks')))
        .whereType<JsonMap>()
        .toList(),
  );
  final bool enabled;
  final int revision;
  final List<JsonMap> tasks;
}

// Credentials travel in the request body only. Never follow a redirect or
// echo a server response containing login data into diagnostics.
Future<JsonMap> _bridge(DshClient client, String path, [JsonMap? body]) async {
  final carrier = client.carrier;
  if (carrier is! DshHttpCarrier) throw const DshProtocolException('HTTP bridge required');
  const timeout = Duration(seconds: 30);
  final response = body == null
      ? await carrier.connection.get(path, followRedirects: false, timeout: timeout)
      : await carrier.connection.postBytes(
          path,
          utf8.encode(jsonEncode(body)),
          contentType: 'application/json',
          followRedirects: false,
          timeout: timeout,
        );
  final json = asMap(tryDecodeJson(response.text));
  if (response.statusCode != 200) {
    final code = asString(asMap(json?['error'])?['code']) ?? 'http-${response.statusCode}';
    final area = path.startsWith(_root) ? 'cockpit' : 'deleted-messages';
    throw DshRemoteException('$area/$code', 'Bridge request failed (HTTP ${response.statusCode})');
  }
  if (json == null) throw const DshProtocolException('invalid bridge response');
  return json;
}

extension CockpitApi on DshClient {
  Future<CockpitAccountsSnapshot> cockpitAccounts() async =>
      CockpitAccountsSnapshot(await _bridge(this, '$_root/accounts'));
  Future<CockpitAccountsSnapshot> snapshotCockpitAccounts(List<JsonMap> accounts) async =>
      CockpitAccountsSnapshot(await _bridge(this, '$_root/accounts/snapshot', {'accounts': accounts}));

  Future<CockpitAccount> refreshCodexQuota({
    required String accountId,
    required String accessToken,
    required String chatgptAccountId,
  }) async {
    final result = await _bridge(this, '$_root/accounts/${Uri.encodeComponent(accountId)}/quota', {
      'accessToken': accessToken,
      if (chatgptAccountId.isNotEmpty) 'accountId': chatgptAccountId,
    });
    final account = asMap(result['account']);
    if (account == null || account['id'] != accountId) throw const DshProtocolException('invalid quota account');
    return CockpitAccount(account);
  }

  Future<Map<String, String>> refreshCodexTokens({required String accountId, required String refreshToken}) async {
    final result = await _bridge(this, '$_root/accounts/${Uri.encodeComponent(accountId)}/token/refresh', {
      'refreshToken': refreshToken,
    });
    final tokens = asMap(result['tokens']);
    final access = asString(tokens?['accessToken']);
    if (access == null || access.isEmpty) throw const DshProtocolException('missing access token');
    return {'accessToken': access, 'refreshToken': asString(tokens?['refreshToken']) ?? refreshToken};
  }

  Future<void> switchCockpitAccount({
    required String accountId,
    required String target,
    required int expectedRevision,
  }) async {
    await _bridge(this, '$_root/accounts/switch', {
      'accountId': accountId,
      'target': target,
      'expectedRevision': expectedRevision,
    });
  }

  Future<void> saveCockpitPool(CockpitPool pool) async {
    await _bridge(this, '$_root/pools/${Uri.encodeComponent(pool.id)}', {
      'label': pool.label,
      'accountIds': pool.accountIds,
      'priorityAccountIds': pool.priorityAccountIds,
      'routingStrategy': pool.routingStrategy,
      'quotaFloor': pool.quotaFloor,
    });
  }

  Future<JsonMap> routeCockpitGateway(String poolId) => _bridge(this, '$_root/gateway/route', {'poolId': poolId});
  Future<CockpitWakeupState> cockpitWakeupState() async =>
      CockpitWakeupState.fromJson(await _bridge(this, '$_root/wakeup/state'));
  Future<CockpitWakeupState> saveCockpitWakeupState(CockpitWakeupState state) async => CockpitWakeupState.fromJson(
    await _bridge(this, '$_root/wakeup/state', {
      'enabled': state.enabled,
      'revision': state.revision,
      'tasks': state.tasks,
    }),
  );
  Future<JsonMap> runCockpitWakeupTask(String id, {required JsonMap credential}) =>
      _bridge(this, '$_root/wakeup/tasks/${Uri.encodeComponent(id)}/run', credential);
  Future<void> cancelCockpitWakeupTask(String id) async {
    await _bridge(this, '$_root/wakeup/tasks/${Uri.encodeComponent(id)}/cancel', {});
  }
}

extension DeletedMessageApi on DshClient {
  Future<void> registerDeletedMessage(String sessionId, String text, {bool remove = false}) async {
    final result = await _bridge(this, '/dsh-go/v1/deleted-messages', {
      'sessionId': sessionId,
      'text': text,
      'remove': remove,
    });
    if (result['ok'] != true) throw const DshProtocolException('message update not acknowledged');
  }
}
