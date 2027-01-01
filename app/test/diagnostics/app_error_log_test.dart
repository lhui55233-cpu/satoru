import 'package:dsh_app/diagnostics/app_error_log.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('real stack retained', () {
    final log = AppErrorLog();
    try {
      throw StateError('example');
    } catch (e, stack) {
      log.record(AppErrorSource.session, e, stack);
    }
    expect(log.snapshot().single.stack, contains('app_error_log_test.dart'));
  });
  test('missing event stack prefers the original Error stack with bounded and redacted text', () {
    final log = AppErrorLog();
    try {
      throw StateError('example');
    } catch (e) {
      log.record(AppErrorSource.session, e, null);
    }
    expect(log.snapshot().single.locallyCaptured, isFalse);
    expect(log.snapshot().single.stack, contains('app_error_log_test.dart'));
    log.record(AppErrorSource.session, 'remote', StackTrace.empty);
    expect(log.snapshot().last.locallyCaptured, isTrue);
    final trace = StackTrace.fromString(
      '-----BEGIN PRIVATE KEY-----secret-----END PRIVATE KEY-----\n${'frame\n' * 2000}',
    );
    log.record(AppErrorSource.session, 'remote', trace);
    expect(log.snapshot().last.stack, isNot(contains('secret')));
    expect(log.snapshot().last.stack.length, lessThanOrEqualTo(AppErrorLog.maxStackLength));
  });

  test('an exception delivered without stack still has diagnostic context', () {
    final old = FlutterError.onError;
    FlutterError.onError = (d) {};
    final log = AppErrorLog();
    final capture = AppErrorCapture(log);
    try {
      capture.install();
      FlutterError.reportError(FlutterErrorDetails(exception: StateError('example')));
      expect(log.snapshot().single.stack, startsWith('[local capture'));
    } finally {
      capture.uninstall();
      FlutterError.onError = old;
    }
  });
}
