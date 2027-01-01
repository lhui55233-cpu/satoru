import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_budget.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_document.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

class _Delegate extends PlatformNavigationDelegate {
  _Delegate(super.params) : super.implementation();
  PageEventCallback? finish;
  WebResourceErrorCallback? error;
  @override
  Future<void> setOnPageFinished(PageEventCallback cb) async => finish = cb;
  @override
  Future<void> setOnPageStarted(PageEventCallback cb) async {}
  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback cb) async {}
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback cb) async => error = cb;
}

class _Controller extends PlatformWebViewController {
  _Controller(super.params, this.reject) : super.implementation();
  final bool reject;
  @override
  Future<void> setOnPlatformPermissionRequest(void Function(PlatformWebViewPermissionRequest) cb) async {}
  @override
  Future<void> setPlatformNavigationDelegate(PlatformNavigationDelegate d) async {}
  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    if (reject) throw StateError('injected document failure');
  }
}

class _Platform extends WebViewPlatform {
  late _Delegate delegate;
  bool reject = false;
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(PlatformNavigationDelegateCreationParams p) =>
      delegate = _Delegate(p);
  @override
  PlatformWebViewController createPlatformWebViewController(PlatformWebViewControllerCreationParams p) =>
      _Controller(p, reject);
}

void main() {
  for (final mode in ['ok', 'image', 'document', 'reject', 'timeout']) {
    testWidgets('shared space and chat document $mode', (tester) async {
      final platform = _Platform()..reject = mode == 'reject';
      WebViewPlatform.instance = platform;
      final budget = DshAppBudget();
      final session = DshAppSession(
        source: '<p>test</p>',
        title: 'test',
        ticket: budget.request(onEvict: () {})!,
        look: const DshAppLook(dark: false, vars: {}),
      );
      addTearDown(() async {
        session.release();
        await Future<void>.value();
        budget.dispose();
      });
      session.start();
      await tester.pump();
      final old = platform.delegate;
      if (mode == 'document' || mode == 'image') {
        old.error?.call(WebResourceError(errorCode: -1, description: 'test', isForMainFrame: mode == 'document'));
      }
      if (mode != 'timeout' && mode != 'reject') old.finish?.call(session.origin.toString());
      await tester.pump(const Duration(seconds: 9));
      if (mode == 'image' || mode == 'ok') {
        expect(session.phase, DshAppPhase.ready);
      } else {
        expect(session.phase, DshAppPhase.gone);
        platform.reject = false;
        session.reload();
        await tester.pump();
        old.finish?.call(session.origin.toString());
        await tester.pump(const Duration(seconds: 1));
        expect(session.phase, DshAppPhase.loading);
        platform.delegate.finish!(session.origin.toString());
        await tester.pump(const Duration(seconds: 1));
        expect(session.phase, DshAppPhase.ready);
      }
    });
  }
}
