import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../l10n/l10n.dart';
import '../../remote/ssh/desktop_address.dart';
import '../../remote/ssh/ssh_host_config.dart';
import '../theme/app_icons.dart';
import '../web/browser_accounts.dart' show WebProfileChannel;
import '../web/web_view_guard.dart';

Future<void> openCloudDesktop(BuildContext context, SshHostConfig host, Uri uri) async {
  if (desktopAddress(host.host, host.screenUrl) != uri) return;
  await Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _Desktop(name: host.name, uri: uri),
    ),
  );
}

String _t(String zh, String en) => AppLocale.isChinese ? zh : en;

class _Desktop extends StatefulWidget {
  const _Desktop({required this.name, required this.uri});
  final String name;
  final Uri uri;

  @override
  State<_Desktop> createState() => _DesktopState();
}

class _DesktopState extends State<_Desktop> {
  WebViewController? _web;
  WebViewGuard? _guard;
  Timer? _deadline;
  bool _fit = true;
  bool _bar = true;
  bool _loading = true;
  bool _authenticating = false;
  String? _error;
  Uri? _document;
  late final AppLifecycleListener _lifecycle;
  // Keep any login cookies out of the browser/agent profile where supported.
  final _profile = 'satoru-desktop-${DateTime.now().microsecondsSinceEpoch}';
  bool _isolated = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: () => _guard?.pause(), onShow: () => _guard?.resume());
    unawaited(_open());
  }

  void _release() {
    _deadline?.cancel();
    _guard?.dispose();
    _guard = null;
    WebViewGuard.release(_web);
    _web = null;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _release();
    if (_isolated) {
      WidgetsBinding.instance.addPostFrameCallback((_) => WebProfileChannel.deleteProfileWithRetry(_profile));
    }
    super.dispose();
  }

  void _fail([String? message]) {
    if (!mounted || _error != null) return;
    _release();
    setState(() {
      _bar = true;
      _loading = false;
      _error = message ?? _t('桌面加载失败。请检查网络、地址和主机状态。', 'Desktop unavailable. Check your network, address and host.');
    });
  }

  void _startLoading(Uri document) {
    _document = document;
    _deadline?.cancel();
    _deadline = Timer(const Duration(seconds: 45), _fail);
    setState(() => _loading = true);
  }

  Future<void> _open() async {
    _release();
    _error = null;
    _startLoading(widget.uri);
    WebViewController? opening;
    try {
      final web = WebViewController(onPermissionRequest: (request) => unawaited(request.deny()));
      opening = _web = web;
      bool current() => mounted && _web == web;
      bool allows(String url) => desktopAllowsNavigation(widget.uri, url);
      final blocked = _t('已阻止跳转到其他站点。', 'Navigation to a different site was blocked.');
      final id = WebViewGuard.identifierOf(web);
      if (id != null) {
        final isolated = await WebProfileChannel.setProfile(id, _profile);
        if (!mounted && isolated) unawaited(WebProfileChannel.deleteProfileWithRetry(_profile));
        if (!current()) return;
        _isolated = isolated;
      }
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.enableZoom(true);
      await web.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (!current()) return NavigationDecision.prevent;
            if (allows(request.url)) return NavigationDecision.navigate;
            if (request.isMainFrame) _fail(blocked);
            return NavigationDecision.prevent;
          },
          onPageStarted: (url) {
            // Android can skip the navigation delegate for POSTs.
            if (!current()) return;
            if (!allows(url)) return _fail(blocked);
            _startLoading(Uri.parse(url));
          },
          onPageFinished: (url) {
            if (!current()) return;
            if (!allows(url)) return _fail(blocked);
            _deadline?.cancel();
            setState(() => _loading = false);
            unawaited(_scale());
          },
          onWebResourceError: (error) {
            if (current() && error.isForMainFrame != false) _fail();
          },
          onHttpError: (error) {
            final uri = error.request?.uri ?? error.response?.uri;
            if (!current() || uri == null || uri.removeFragment() != _document?.removeFragment()) return;
            if (!_authenticating && (error.response?.statusCode ?? 0) >= 400) _fail();
          },
          onSslAuthError: (error) {
            unawaited(error.cancel());
            if (current()) _fail(_t('证书验证失败，已停止连接。', 'Certificate verification failed.'));
          },
          onHttpAuthRequest: (request) {
            if (!current() ||
                !_loading ||
                _authenticating ||
                request.host.toLowerCase() != widget.uri.host ||
                widget.uri.scheme != 'https') {
              request.onCancel();
              return;
            }
            unawaited(_login(web, request));
          },
        ),
      );
      final platform = web.platform;
      if (platform is AndroidWebViewController) {
        await platform.setAllowFileAccess(false);
        await platform.setAllowContentAccess(false);
        await platform.setMixedContentMode(MixedContentMode.neverAllow);
        await platform.setGeolocationEnabled(false);
        final cookies = WebViewCookieManager().platform as AndroidWebViewCookieManager;
        await cookies.setAcceptThirdPartyCookies(platform, false);
      }
      if (!current()) return;
      final guard = _guard = WebViewGuard(
        onGone: (_) {
          if (current()) _fail();
        },
      );
      await guard.attach(web, dark: false, textZoom: 100);
      if (!current()) return;
      setState(() {});
      await web.loadRequest(widget.uri);
    } catch (_) {
      if (_web == opening) _fail();
    }
  }

  Future<void> _login(WebViewController web, HttpAuthRequest request) async {
    _authenticating = true;
    _deadline?.cancel();
    final credential = await showDialog<WebViewCredential>(
      context: context,
      builder: (_) => _DesktopLogin(origin: widget.uri.origin),
    );
    _authenticating = false;
    if (!mounted || _web != web || credential == null) {
      request.onCancel();
      if (mounted && _web == web) _fail(_t('已取消桌面登录。', 'Sign-in cancelled.'));
      return;
    }
    _startLoading(_document ?? widget.uri);
    request.onProceed(credential);
  }

  // Execute only local, fixed UI helpers in the saved origin. No JS channel,
  // browser history, page extraction, login injection or clipboard bridge.
  Future<void> _script(String body) async {
    final web = _web;
    if (web == null || _loading) return;
    try {
      await web.runJavaScript('(() => { if (location.origin !== ${jsonEncode(widget.uri.origin)}) return; $body })()');
    } catch (_) {
      if (!mounted || _web != web) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_t('请使用网页内的控件。', 'Use the controls on the page.'))));
    }
  }

  Future<void> _scale() => _script('''
    const fit = $_fit;
    // noVNC must update its own pointer transform along with the bitmap.
    const resize = document.getElementById('noVNC_setting_resize');
    if (resize && resize.tagName === 'SELECT') {
      const mode = fit ? 'scale' : 'off';
      if (resize.value !== mode && Array.from(resize.options).some(o => o.value === mode)) {
        resize.value = mode;
        resize.dispatchEvent(new Event('change', {bubbles:true}));
      }
      return;
    }
    let meta = document.querySelector('meta[name="viewport"]');
    if (!meta) {
      meta = document.createElement('meta');
      meta.name = 'viewport';
      document.head.appendChild(meta);
    }
    meta.content = fit ? 'width=device-width, maximum-scale=5, user-scalable=yes'
                       : 'width=device-width, initial-scale=1, maximum-scale=5, user-scalable=yes';
    let style = document.getElementById('satoru-desktop-fit');
    if (!style) {
      style = document.createElement('style');
      style.id = 'satoru-desktop-fit';
      document.head.appendChild(style);
    }
    style.textContent = fit
      ? 'canvas,video {max-width:100vw!important;max-height:100dvh!important;object-fit:contain}'
      : 'canvas,video {width:auto!important;height:auto!important;max-width:none!important;max-height:none!important} html,body {overflow:auto!important}';
  ''');

  Future<void> _keyboard() async {
    final hide = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (!hide) {
      await _script('''
        const active = document.activeElement;
        if (!active?.matches('input, textarea, [contenteditable=true]')) {
          document.getElementById('noVNC_keyboardinput')?.focus({preventScroll:true});
        }
      ''');
    }
    if (!mounted || _web == null) return;
    await SystemChannels.textInput.invokeMethod<void>(hide ? 'TextInput.hide' : 'TextInput.show');
  }

  Widget _toolbar() {
    final uri = widget.uri;
    final secure = uri.scheme == 'https';
    final pc = desktopAddress(uri.host, null) != null;
    final hint = pc
        ? _t(
            '打开 Screen，点 Take over 接管，用完点 Hand back 交还。',
            'Open Screen, choose Take over, then Hand back when finished.',
          )
        : _t('在网页中登录，双指缩放。', 'Sign in on the page. Pinch to zoom.');
    return SizedBox(
      height: 48,
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: Row(
          children: [
            IconButton(
              tooltip: _t('关闭', 'Close'),
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(AppIcons.close),
            ),
            Expanded(
              child: GestureDetector(
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (dialog) => AlertDialog(
                    title: Text(widget.name),
                    content: Text(
                      '${uri.origin}\n\n$hint${_isolated ? '' : _t('\n\n此设备使用共享的网页登录环境。', '\n\nThis device shares web sign-ins.')}',
                    ),
                    actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text(_t('知道了', 'OK')))],
                  ),
                ),
                child: Text(
                  secure ? uri.authority : uri.origin,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: secure ? Colors.white : Colors.orangeAccent),
                ),
              ),
            ),
            _ToolButton(
              label: _fit ? _t('原比例', '1:1') : _t('适应屏幕', 'Fit'),
              onTap: _loading || _web == null
                  ? null
                  : () {
                      setState(() => _fit = !_fit);
                      unawaited(_scale());
                    },
            ),
            _ToolButton(label: _t('键盘', 'Keys'), onTap: _loading || _web == null ? null : _keyboard),
            IconButton(
              tooltip: _t('刷新并重连', 'Refresh and reconnect'),
              onPressed: _open,
              icon: const Icon(AppIcons.refresh),
            ),
            IconButton(
              tooltip: _t('收起工具栏', 'Hide toolbar'),
              onPressed: () => setState(() => _bar = false),
              icon: const Icon(AppIcons.collapse),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final web = _web;
    final error = _error;
    return Scaffold(
      backgroundColor: const Color(0xff111318),
      body: SafeArea(
        child: IconButtonTheme(
          data: IconButtonThemeData(
            style: IconButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size.square(40)),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Column(
                children: [
                  SizedBox(height: _bar ? 48 : 0, child: _bar ? _toolbar() : null),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (web != null && error == null) WebViewWidget(key: ObjectKey(web), controller: web),
                        if (_loading)
                          const Align(alignment: Alignment.topCenter, child: LinearProgressIndicator(minHeight: 2)),
                        if (error != null)
                          Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    error,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                  const SizedBox(height: 16),
                                  FilledButton.icon(
                                    onPressed: _open,
                                    icon: const Icon(AppIcons.retry),
                                    label: Text(_t('重新连接', 'Reconnect')),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (!_bar)
                Positioned(
                  right: 4,
                  top: 4,
                  child: IconButton.filled(
                    tooltip: _t('展开工具栏', 'Show toolbar'),
                    style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                    onPressed: () => setState(() => _bar = true),
                    icon: const Icon(AppIcons.expand),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: Colors.white,
      disabledForegroundColor: Colors.white38,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      minimumSize: const Size(40, 40),
    ),
    onPressed: onTap,
    child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1)),
  );
}

class _DesktopLogin extends StatefulWidget {
  const _DesktopLogin({required this.origin});
  final String origin;
  @override
  State<_DesktopLogin> createState() => _DesktopLoginState();
}

class _DesktopLoginState extends State<_DesktopLogin> {
  final _user = TextEditingController();
  final _secret = TextEditingController();

  @override
  void dispose() {
    _user.dispose();
    _secret.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_t('桌面登录', 'Desktop sign-in')),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.origin),
        TextField(
          controller: _user,
          autofocus: true,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(labelText: _t('用户名', 'Username')),
        ),
        TextField(
          controller: _secret,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          autofillHints: null,
          enableIMEPersonalizedLearning: false,
          decoration: InputDecoration(labelText: _t('密码', 'Password')),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_t('取消', 'Cancel'))),
      FilledButton(
        onPressed: () => Navigator.pop(context, WebViewCredential(user: _user.text, password: _secret.text)),
        child: Text(_t('登录', 'Sign in')),
      ),
    ],
  );
}
