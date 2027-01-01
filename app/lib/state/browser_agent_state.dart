// AI 操作内置浏览器(browser_* 动作):后台模式,不切走聊天页。
//
// 分级(桥 dsh-control.js 有同一份判定,两边都拦):
// - browser_read / browser_list_environments / browser_close 只读免卡:
//   读的是 AI 自己经授权打开的后台页,不是她手动开的页;列的只有环境名。
// - browser_open / browser_click / browser_fill 默认允许;关掉时同意后同一次
//   浏览器会话(30 分钟无操作失效)内不再逐个弹,回执和状态标记照常有。
// - 选择器点击、提交类点击、敏感字段填写永远逐次;密码框拒绝代填(执行层拦)。
// 状态标记在聊天页上方常显:正在操作哪个站、点开看进度、随时叫停,不无声。

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';

import '../diagnostics/secret_mask.dart' show findSecrets;
import 'control_permissions_state.dart' show browserAgentEnabledInPrefs;

const browserActions = {
  'browser_open',
  'browser_read',
  'browser_click',
  'browser_fill',
  'browser_list_environments',
  'browser_close',
};

const browserReadonlyActions = {'browser_read', 'browser_list_environments', 'browser_close'};

bool isBrowserAction(String action) => browserActions.contains(action);

final browserSubmitPattern = RegExp(
  r'(提交|发送|发布|发表|确认支付|立即支付|付款|购买|下单|删除|注销|退出登录|保存|submit|send|publish|post|pay|buy|checkout|delete|confirm)',
  caseSensitive: false,
);
final browserSensitivePattern = RegExp(
  r'(密码|口令|验证码|校验码|身份证|银行卡|卡号|密钥|秘钥|私钥|令牌|api[-_ ]?key|private[-_ ]?key|access[-_ ]?key|credential|authorization|auth\b|cookie|one-time-code|password|passwd|otp|cvv|secret|token)',
  caseSensitive: false,
);

// 与桥的敏感值检测一致，短凭据也须逐次确认，不等凑满显示遮挡阈值。
final _sensitiveValue = RegExp(
  r'\b(?:(?:sk|msk)-|ghp_|github_pat_|AIza|glpat-|npm_|hf_|AKIA|ASIA|xoxb-|sk_live_)[A-Za-z0-9_-]{8,}|\bbearer\s+\S+|(?:api[-_ ]?key|password|token|secret)\s*[:=]',
  caseSensitive: false,
);

/// 选择器点击 / 提交类点击 / 敏感字段填写 / 填入疑似密钥:逐次确认,会话放行不覆盖。
bool browserActionDangerous(String action, Map<String, Object?> args) {
  if (action == 'browser_click') {
    final text = args['text'];
    return args['selector'] != null || (text is String && browserSubmitPattern.hasMatch(text));
  }
  if (action == 'browser_fill') {
    final field = args['field'];
    if (field is String && browserSensitivePattern.hasMatch(field)) return true;
    final value = args['value'];
    return value is String && (_sensitiveValue.hasMatch(value) || findSecrets(value).isNotEmpty);
  }
  return false;
}

/// 同一次浏览器会话的放行:她同意过一次打开/点击/填写后置位,30 分钟
/// 无浏览器动作失效;叫停、关页立即撤销。只覆盖非危险的打开/点击/填写。
abstract final class BrowserSessionGrant {
  static DateTime? _until;

  static bool get active => _until != null && _until!.isAfter(DateTime.now());

  static void grant() => _until = DateTime.now().add(const Duration(minutes: 30));

  static void revoke() => _until = null;

  /// 这次动作能不能免卡执行:只读永远能;打开/点击/填写要会话放行且不危险。
  static bool covers(String action, Map<String, Object?> args) {
    if (browserReadonlyActions.contains(action)) return true;
    if (!isBrowserAction(action) || browserActionDangerous(action, args)) return false;
    return active;
  }
}

/// 聊天页状态标记的数据:后台页在哪个站、正在干什么、是否展开看。
class BrowserAgentStatus {
  const BrowserAgentStatus({
    required this.host,
    required this.label,
    required this.busy,
    required this.expanded,
    required this.stopped,
  });

  /// 当前站域名;还没打开时为空。
  final String host;

  /// 人话进度:「正在打开 github.com」「已点「登录」」「已叫停」。
  final String label;
  final bool busy;
  final bool expanded;
  final bool stopped;

  BrowserAgentStatus copyWith({String? host, String? label, bool? busy, bool? expanded, bool? stopped}) =>
      BrowserAgentStatus(
        host: host ?? this.host,
        label: label ?? this.label,
        busy: busy ?? this.busy,
        expanded: expanded ?? this.expanded,
        stopped: stopped ?? this.stopped,
      );
}

/// 状态标记与展开层共用的状态;null 表示没有后台浏览器会话,标记不显示。
final browserAgentStatus = ValueNotifier<BrowserAgentStatus?>(null);

/// WebView 解析真实控件后发现需要单独授权。继续保留原请求，不能答成执行失败。
class BrowserConfirmationRequired implements Exception {
  const BrowserConfirmationRequired();
  @override
  String toString() => '此操作涉及提交或敏感字段，请单独确认';
}

/// 执行一个 browser_* 动作并返回给 AI 的结果文字;失败抛 StateError(人话原因)。
typedef BrowserAgentExecutor = Future<String> Function(String action, Map<String, Object?> args, {required bool confirmed});

BrowserAgentExecutor? _executor;

/// ui 层(ui/web/browser_agent.dart)启动时登记执行器;state 不反向 import ui。
void registerBrowserAgentExecutor(BrowserAgentExecutor executor) => _executor = executor;

Future<String> executeBrowserAction(String action, Map<String, Object?> args, {bool confirmed = false}) async {
  if (!confirmed && browserActionDangerous(action, args)) throw const BrowserConfirmationRequired();
  // 操控权限 › 后台浏览器操作 off: nothing runs, except closing the page
  // that is already open. The approval grading above is untouched.
  if (action != 'browser_close' && !await browserAgentEnabledInPrefs()) {
    throw StateError('后台浏览器操作已在「设置 › 权限 › 操控权限」里关闭');
  }
  final executor = _executor;
  if (executor == null) throw StateError('内置浏览器还没准备好,没法后台操作');
  return executor(action, args, confirmed: confirmed);
}

/// 叫停/展开的入口由 ui 层登记,标记层只调,不持有 WebView。
VoidCallback? browserAgentStop;
VoidCallback? browserAgentToggleExpanded;

/// 把 browser_* 结果交回桥(成功 text / 失败 error),再答审批。
/// 交不成交都不抛:审批答复照常走,桥那边等不到结果会明说没拿到。
Future<void> deliverBrowserResult(DshClient client, ApprovalRequest request, {String? text, String? error}) async {
  final callId = request.callId;
  if (callId == null || callId.isEmpty || !client.canReachDshGo) return;
  try {
    await client.connection.postJson('/dsh-go/v1/control-result', {
      'callId': callId,
      if (text != null) 'text': text,
      if (error != null) 'error': error,
    }, timeout: const Duration(seconds: 30));
  } catch (_) {
    // 桥等不到结果会明说失败,不在这里吞掉审批答复。
  }
}
