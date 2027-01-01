import '../l10n/l10n.dart';

/// Codes DSH (0.2.1-rc.4+) answers before sending anything when the model
/// itself can't be served: the official model listing says it needs a newer
/// DSH (`CLIENT_UPGRADE_REQUIRED`), or this DSH doesn't know it
/// (`MODEL_UNSUPPORTED`), or the chosen reasoning effort is unsupported.
/// Sending unchanged can't help; choose a supported effort/model or upgrade.
const modelRefusalCodes = {
  'CLIENT_UPGRADE_REQUIRED',
  'MODEL_UNSUPPORTED',
  'UNSUPPORTED_REASONING_EFFORT',
  // The session still names a model deleted from its provider's list.
  'UNKNOWN_MODEL',
};

/// The engine refused the model itself; resending unchanged cannot help,
/// the way out is switching models. UNKNOWN_MODEL also arrives wrapped as
/// PI_AI_ERROR with only the message naming it.
bool isModelRefusal(String? code, {String? message}) =>
    modelRefusalCodes.contains(code) || (message?.contains('has no configured model') ?? false);

/// The engine reports 401 and 403 alike as AUTH; only the message tells them apart.
/// A 403 is a key that may well be fine but isn't allowed this.
final _forbidden = RegExp(r'\b403\b|permission[_ ](denied|error)', caseSensitive: false);

/// Why a provider answered 403, as far as its own words say. Providers reuse
/// 403 for several unrelated refusals; naming the wrong one sends the person
/// to fix the wrong thing, so only a message that names its cause counts.
enum ForbiddenCause {
  /// The account or network region isn't served (`unsupported_country_region_territory`).
  region,

  /// Throttled, despite the 403 (`rate_limit_exceeded`, too many requests).
  rateLimit,

  /// Out of money or quota (`insufficient_quota`, insufficient balance).
  balance,

  /// The key/account may not use this model.
  modelAccess,

  /// The key's own permission scope doesn't cover this call.
  keyPermission,

  /// A plain 403 with nothing more to go on.
  unknown,
}

final _regionRefusal = RegExp(
  r'unsupported[_ ]country|country.{0,30}(not supported|unsupported)|not available in your (country|region)|'
  r'(country|region|territory).{0,20}not supported|地区不支持|不支持.{0,6}地区|地域.{0,6}不支持',
  caseSensitive: false,
);
final _rateRefusal = RegExp(r'rate[_ ]limit|too many requests|请求太频繁|限流|频率.{0,4}(过高|超限)', caseSensitive: false);
final _balanceRefusal = RegExp(
  r'insufficient[_ ](quota|balance|funds|credit)|quota exceeded|余额不足|额度不足|欠费',
  caseSensitive: false,
);
final _modelAccessRefusal = RegExp(
  r'(no|not have|doesn.t have|without) access to (the )?model|model.{0,30}(not available|no access|access denied)|'
  r'模型.{0,10}(无权限|没有权限|不可用|未开通)',
  caseSensitive: false,
);
final _keyPermissionRefusal = RegExp(
  r'insufficient[_ ]permissions?|permission[_ ]denied|not authorized for|scope.{0,20}(missing|required)|'
  r'权限不足|没有权限|无权限访问',
  caseSensitive: false,
);

/// Classifies a 403's message/body; [ForbiddenCause.unknown] when it names none.
ForbiddenCause classifyForbidden(String? text) {
  if (text == null || text.isEmpty) return ForbiddenCause.unknown;
  // Region first: its wording often also says "not supported"/"permission".
  if (_regionRefusal.hasMatch(text)) return ForbiddenCause.region;
  if (_rateRefusal.hasMatch(text)) return ForbiddenCause.rateLimit;
  if (_balanceRefusal.hasMatch(text)) return ForbiddenCause.balance;
  if (_modelAccessRefusal.hasMatch(text)) return ForbiddenCause.modelAccess;
  if (_keyPermissionRefusal.hasMatch(text)) return ForbiddenCause.keyPermission;
  return ForbiddenCause.unknown;
}

/// The short line for a 403, specific when [classifyForbidden] can tell.
String forbiddenFailureText(String? text) => switch (classifyForbidden(text)) {
  ForbiddenCause.region => appL10n.chatErrForbiddenRegion,
  ForbiddenCause.rateLimit => appL10n.chatErrRateLimit,
  ForbiddenCause.balance => appL10n.chatErrBalance,
  ForbiddenCause.modelAccess => appL10n.chatErrForbiddenModelAccess,
  ForbiddenCause.keyPermission => appL10n.chatErrForbiddenKeyPermission,
  ForbiddenCause.unknown => appL10n.chatErrForbidden,
};

/// The request was cut mid-flight (client closed / cancelled / timed
/// out): upstream 499s and their kin. Not her fault, not a quota problem,
/// and the raw code never reaches the screen.
bool isDisconnectedFailure(String? code, {String? message, int? status}) {
  if (status == 499) return true;
  if (const {'TIMEOUT', 'TRANSPORT', 'CANCELLED', 'CANCELED', 'ABORTED', 'CLIENT_CLOSED'}.contains(code)) {
    return true;
  }
  final text = '${code ?? ''} ${message ?? ''}';
  return RegExp(
    r'(?:^|[^0-9])499(?:[^0-9]|$)|client (?:closed|disconnected)|request (?:was )?cancelled|request (?:was )?canceled|connection (?:closed|reset|aborted)',
    caseSensitive: false,
  ).hasMatch(text);
}

/// 一轮出错时说明行上的短句,按错误码给;后端原文放在点开的详情里
/// (断线类不给详情:499 这种码不许上屏)。
String turnFailureText(String? code, {String? message, int? status}) {
  if (isDisconnectedFailure(code, message: message, status: status)) {
    return appL10n.chatErrDisconnected;
  }
  if (status == 403) return forbiddenFailureText(message);
  return switch (code) {
    'AUTH'
        when message != null &&
            (_forbidden.hasMatch(message) || classifyForbidden(message) != ForbiddenCause.unknown) =>
      forbiddenFailureText(message),
    'AUTH' || 'INVALID_CREDENTIAL' => appL10n.chatErrApiKey,
    'QUOTA' => appL10n.chatErrBalance,
    'ACCOUNT_QUOTA' => appL10n.chatErrAccountQuota,
    'SIWC_SIGN_IN_REQUIRED' => appL10n.chatSubscriptionExpired('OpenAI'),
    'subscription_sharing_usage_limit_exceeded' => appL10n.chatErrRateLimit,
    'RATE_LIMIT' => appL10n.chatErrRateLimit,
    'CONTEXT_WINDOW_EXCEEDED' => appL10n.chatErrContextLength,
    'SERVER' => appL10n.chatErrModelUnavailable,
    final value? when RegExp(r'^HTTP_5\d\d$').hasMatch(value) => appL10n.chatErrModelUnavailable,
    'EMPTY_RESPONSE' => appL10n.chatErrModelEmpty,
    // The engine is on the phone (updated with the app) or on the remote host.
    'CLIENT_UPGRADE_REQUIRED' => appL10n.chatErrEngineOutdated,
    'MODEL_UNSUPPORTED' || 'UNKNOWN_MODEL' => appL10n.chatErrModelUnsupported,
    _ when message?.contains('has no configured model') ?? false => appL10n.chatErrModelUnsupported,
    'UNSUPPORTED_REASONING_EFFORT' => appL10n.chatErrReasoningEffortUnsupported,
    _ => appL10n.chatErrTurn,
  };
}
