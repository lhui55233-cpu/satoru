import 'dart:async';

import 'package:dsh_client/dsh_client.dart';

import '../l10n/l10n.dart';
import 'turn_failure_text.dart' show ForbiddenCause, classifyForbidden, forbiddenFailureText;

/// The link to the engine broke, or never came up.
bool engineUnreachable(Object error) =>
    error is DshTransportException ||
    error is DshCarrierLostException ||
    error is DshClosedException ||
    error is TimeoutException;

/// The reasons every page words the same way: the link, the sign-in, a
/// conversation that is gone, and recognized gateway failures. Null for anything else;
/// each page then says it its own way, or says nothing.
String? engineErrorReason(Object error) => switch (error) {
  _ when engineUnreachable(error) => appL10n.commonEngineUnreachable,
  DshCarrierRefusedException() || DshHttpException(statusCode: 401) => appL10n.stateEngineAuthFailed,
  // A 403 whose body names a provider-side cause (region, throttling, model
  // access) says so; a bare engine 403 is still the engine's own refusal.
  DshHttpException(statusCode: 403, :final body, :final message)
      when classifyForbidden('$message $body') != ForbiddenCause.unknown =>
    forbiddenFailureText('$message $body'),
  DshHttpException(statusCode: 403) => appL10n.stateEngineAuthFailed,
  DshRemoteException(code: 'session/not-found') => appL10n.stateChatMissing,
  DshRemoteException(code: 'session/format-unsupported') => appL10n.stateChatFormatUnsupported,
  DshRemoteException(
    code: 'gateway/service-unavailable' || 'gateway/context-unavailable' || 'gateway/lookup-unavailable',
  ) =>
    appL10n.stateEngineServiceUnavailable,
  DshRemoteException(
    code: 'gateway/definition-unavailable' || 'gateway/invocation-unavailable' || 'gateway/method-unavailable',
  ) =>
    appL10n.stateEngineOperationUnavailable,
  DshRemoteException(code: 'gateway/cancelled') => appL10n.commonCancelled,
  DshRemoteException(code: 'gateway/peer-disposed') => appL10n.commonEngineUnreachable,
  DshRemoteException(code: 'gateway/method-not-found' || 'gateway/not-found') => appL10n.stateEngineUnsupported,
  _ => null,
};
