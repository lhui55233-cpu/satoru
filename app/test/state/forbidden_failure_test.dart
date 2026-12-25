import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/engine_error_text.dart';
import 'package:dsh_app/state/providers_state.dart' show describeProviderError;
import 'package:dsh_app/state/turn_failure_text.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('classifyForbidden', () {
    test('地区不支持', () {
      expect(classifyForbidden('403 {"error":{"code":"unsupported_country_region_territory"}}'), ForbiddenCause.region);
      expect(classifyForbidden('Country, region, or territory not supported'), ForbiddenCause.region);
      expect(classifyForbidden('该服务在当前地区不支持'), ForbiddenCause.region);
    });

    test('403 包装的限流与余额', () {
      expect(classifyForbidden('403 rate_limit_exceeded'), ForbiddenCause.rateLimit);
      expect(classifyForbidden('Too many requests'), ForbiddenCause.rateLimit);
      expect(classifyForbidden('insufficient_quota'), ForbiddenCause.balance);
      expect(classifyForbidden('余额不足'), ForbiddenCause.balance);
    });

    test('模型权限与 Key 权限分开', () {
      expect(classifyForbidden('You do not have access to model gpt-x'), ForbiddenCause.modelAccess);
      expect(classifyForbidden('insufficient_permissions'), ForbiddenCause.keyPermission);
      expect(classifyForbidden('permission_denied'), ForbiddenCause.keyPermission);
    });

    test('说不清的不乱猜', () {
      expect(classifyForbidden('403 Forbidden'), ForbiddenCause.unknown);
      expect(classifyForbidden(null), ForbiddenCause.unknown);
      expect(classifyForbidden(''), ForbiddenCause.unknown);
    });
  });

  group('turnFailureText 403', () {
    test('AUTH + 地区文案给地区提示,不再是泛权限', () {
      expect(
        turnFailureText('AUTH', message: 'HTTP 403 unsupported_country_region_territory'),
        appL10n.chatErrForbiddenRegion,
      );
    });

    test('status 直达 403 按文案分类', () {
      expect(turnFailureText(null, message: 'rate limit exceeded', status: 403), appL10n.chatErrRateLimit);
      expect(turnFailureText(null, message: 'nope', status: 403), appL10n.chatErrForbidden);
    });

    test('401 仍是 Key 无效', () {
      expect(turnFailureText('AUTH', message: '401 invalid api key'), appL10n.chatErrApiKey);
    });
  });

  test('describeProviderError:403 具体,401 仍 Key 被拒', () {
    expect(
      describeProviderError(
        const DshRemoteException('x', 'endpoint answered 403: unsupported_country_region_territory'),
      ),
      appL10n.chatErrForbiddenRegion,
    );
    expect(
      describeProviderError(const DshRemoteException('x', 'endpoint answered 401')),
      appL10n.stateProviderKeyRejected,
    );
  });

  test('engineErrorReason:403 带服务商原因说具体,裸 403 仍引擎验证失败', () {
    expect(
      engineErrorReason(const DshHttpException(403, 'refused', body: 'insufficient_quota')),
      appL10n.chatErrBalance,
    );
    expect(engineErrorReason(const DshHttpException(403, 'origin fence')), appL10n.stateEngineAuthFailed);
    expect(engineErrorReason(const DshHttpException(401, 'no cookie')), appL10n.stateEngineAuthFailed);
  });
}
