import 'dart:convert';
import 'dart:io' show InternetAddress;

import 'carrier.dart';
import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

typedef CockpitWindow = ({int? remainingPercent, int? resetAt});
typedef CockpitQuota = ({String? planType, CockpitWindow? primaryWindow, CockpitWindow? secondaryWindow});
typedef CockpitAccount = ({String id, String health, CockpitQuota? quota});
typedef CockpitAccountsSnapshot = ({int revision, List<CockpitAccount> accounts, JsonMap currentByTarget});
typedef CockpitTokens = ({String accessToken, String refreshToken, DateTime? expiresAt});

class CockpitWakeupState {
  const CockpitWakeupState({required this.enabled, required this.revision, required this.tasks});
  final bool enabled;
  final int revision;
  final List<JsonMap> tasks;

  factory CockpitWakeupState.fromJson(JsonMap body) {
    final tasks = asList(body['tasks']);
    if (tasks == null || body['enabled'] is! bool) throw _invalid;
    return CockpitWakeupState(
      enabled: body['enabled'] == true,
      revision: asInt(body['revision']) ?? (throw _invalid),
      tasks: [for (final task in tasks) asMap(task) ?? (throw _invalid)],
    );
  }
}

const _invalid = DshProtocolException('Invalid cockpit response');

String _segment(String id) {
  if (id.isEmpty || id == '.' || id == '..') throw const DshProtocolException('Invalid cockpit identifier');
  return Uri.encodeComponent(id);
}

CockpitWindow? _window(Object? raw) {
  final window = asMap(raw);
  final remaining = asInt(window?['remainingPercent']);
  if (window == null) return null;
  if (remaining != null && (remaining < 0 || remaining > 100)) throw _invalid;
  return (remainingPercent: remaining, resetAt: asInt(window['resetAt']));
}

CockpitAccount _account(JsonMap account) {
  final quota = asMap(account['quota']);
  final rate = asMap(quota?['rateLimit']);
  return (
    id: asString(account['id']) ?? (throw _invalid),
    health: asString(account['health']) ?? '',
    quota: quota == null
        ? null
        : (
            planType: asString(quota['planType']),
            primaryWindow: _window(rate?['primaryWindow']),
            secondaryWindow: _window(rate?['secondaryWindow']),
          ),
  );
}

CockpitAccountsSnapshot _snapshot(JsonMap body) => (
  accounts: [for (final row in asListOrEmpty(body['accounts'])) _account(asMap(row) ?? (throw _invalid))],
  revision: asInt(body['revision']) ?? (throw _invalid),
  currentByTarget: asMapOrEmpty(body['currentByTarget']),
);

extension CockpitApi on DshClient {
  // Credentials only travel in the body of the specific operation. Never
  // follow redirects or include the response text in an exception.
  Future<JsonMap> _cockpit(String path, [JsonMap? body]) async {
    final transport = carrier;
    if (transport is! DshHttpCarrier) {
      throw const DshRemoteException('cockpit/unavailable', 'Cockpit requires HTTP');
    }
    final host = transport.connection.baseUri.host;
    if (host != 'localhost' && InternetAddress.tryParse(host)?.isLoopback != true) {
      throw const DshProtocolException('Cockpit needs a local bridge');
    }
    final uri = '/dsh-go/v1/cockpit/$path';
    final response = body == null
        ? await transport.connection.get(uri, followRedirects: false)
        : await transport.connection.postBytes(
            uri,
            utf8.encode(jsonEncode(body)),
            contentType: 'application/json',
            followRedirects: false,
            timeout: const Duration(seconds: 60),
          );
    final data = response.contentType == 'application/json' ? asMap(tryDecodeJson(response.text)) : null;
    if (response.statusCode != 200) {
      final code = asString(asMap(data?['error'])?['code']) ?? 'http-${response.statusCode}';
      throw DshRemoteException('cockpit/$code', 'Cockpit HTTP ${response.statusCode}');
    }
    return data ?? (throw _invalid);
  }

  Future<CockpitAccountsSnapshot> cockpitAccounts() async => _snapshot(await _cockpit('accounts'));

  Future<CockpitAccountsSnapshot> snapshotCockpitAccounts(List<JsonMap> accounts) async =>
      _snapshot(await _cockpit('accounts/snapshot', {'accounts': accounts}));

  Future<void> switchCockpitAccount({
    required String accountId,
    required String target,
    required int expectedRevision,
  }) async {
    final response = _snapshot(
      await _cockpit('accounts/switch', {
        'accountId': accountId,
        'target': target,
        'expectedRevision': expectedRevision,
      }),
    );
    if (response.currentByTarget[target] != accountId) throw _invalid;
  }

  Future<CockpitAccount> refreshCodexQuota({
    required String accountId,
    required String accessToken,
    required String chatgptAccountId,
  }) async {
    final body = await _cockpit('accounts/${_segment(accountId)}/quota', {
      'accessToken': accessToken,
      if (chatgptAccountId.isNotEmpty) 'accountId': chatgptAccountId,
    });
    final account = asMap(body['account']);
    if (account == null || account['id'] != accountId) throw _invalid;
    return _account(account);
  }

  Future<CockpitTokens> refreshCodexTokens({required String accountId, required String refreshToken}) async {
    final body = await _cockpit('accounts/${_segment(accountId)}/token/refresh', {'refreshToken': refreshToken});
    final tokens = asMap(body['tokens']);
    final access = asString(tokens?['accessToken']);
    final refresh = asString(tokens?['refreshToken']);
    if (access == null || access.isEmpty || refresh == null || refresh.isEmpty) throw _invalid;
    return (accessToken: access, refreshToken: refresh, expiresAt: asEpochMs(tokens?['expiresAt']));
  }

  Future<void> saveCockpitPool({
    required String id,
    required List<String> accountIds,
    required List<String> priorityAccountIds,
    required String routingStrategy,
    required num quotaFloor,
  }) async {
    final result = await _cockpit('pools/${_segment(id)}', {
      'accountIds': accountIds,
      'priorityAccountIds': priorityAccountIds,
      'routingStrategy': routingStrategy,
      'quotaFloor': quotaFloor,
    });
    if (asMap(result['pool'])?['id'] != id) throw _invalid;
  }

  Future<String> routeCockpitGateway(String poolId) async =>
      asString((await _cockpit('gateway/route', {'poolId': poolId}))['accountId']) ?? (throw _invalid);

  Future<CockpitWakeupState> cockpitWakeupState() async => CockpitWakeupState.fromJson(await _cockpit('wakeup/state'));

  Future<CockpitWakeupState> saveCockpitWakeupState(CockpitWakeupState state) async => CockpitWakeupState.fromJson(
    await _cockpit('wakeup/state', {'enabled': state.enabled, 'revision': state.revision, 'tasks': state.tasks}),
  );

  Future<JsonMap> runCockpitWakeupTask(String id, {required JsonMap credential}) =>
      _cockpit('wakeup/tasks/${_segment(id)}/run', credential);

  Future<void> cancelCockpitWakeupTask(String id) async {
    final task = await _cockpit('wakeup/tasks/${_segment(id)}/cancel', {});
    if (task['id'] != id || (task['status'] != 'cancelled' && task['cancelRequested'] != true)) throw _invalid;
  }
}
