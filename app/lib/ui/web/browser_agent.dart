// AI 后台操作内置浏览器:一个带她登录态的 WebView 在后台跑,不切走聊天页。
//
// 不无声:聊天页上方常显状态标记(正在操作哪个站),点开看同一页的进度,
// 随时叫停;叫停后后续动作一律拒绝,直到她重新授权打开。展开看的和后台
// 跑的是同一个 WebView,收起不中断。环境=浏览器账号(profile 隔离登录态),
// AI 指定环境只是借那个 profile 打开,不改她手动浏览器的当前账号。
// 不读 cookie/token/storage;读页走 browser_current 的可见文本提取(表单
// 字段不进文字),结果再过密钥打码;密码框拒绝代填。

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../diagnostics/secret_mask.dart' show maskSecrets;
import '../../state/browser_agent_state.dart';
import '../theme/app_icons.dart';
import 'browser_accounts.dart';
import 'browser_current.dart';
import 'browser_fingerprint.dart';
import 'web_view_guard.dart';

/// AI 读页的正文上限:够判断页面,又不把整站塞进上下文;结果里明说。
const browserAgentReadMaxChars = 30000;

abstract final class BrowserAgent {
  static final _store = BrowserAccountStore();
  static WebViewController? _controller;
  static WebViewGuard? _guard;
  static BrowserAccount? _account;
  static Uri _current = Uri();
  static String _title = '';
  static bool _stopped = false;
  static int _generation = 0;
  static Completer<void>? _loadWaiter;
  static bool _loadStarted = false;
  static Timer? _idleTimer;

  static WebViewController? get controllerForLayer => _controller;
  static int get generation => _generation;

  /// App 启动时登记执行器与叫停/展开入口;不打开任何页面。
  static void install() {
    registerBrowserAgentExecutor(execute);
    browserAgentStop = stop;
    browserAgentToggleExpanded = () {
      final status = browserAgentStatus.value;
      if (status != null) {
        browserAgentStatus.value = status.copyWith(expanded: !status.expanded);
      }
    };
  }

  static void _setStatus(String label, {bool busy = false}) {
    final expanded = browserAgentStatus.value?.expanded ?? false;
    browserAgentStatus.value = BrowserAgentStatus(
      host: _current.host,
      label: label,
      busy: busy,
      expanded: expanded,
      stopped: _stopped,
    );
  }

  static void _touchIdle() {
    _idleTimer?.cancel();
    // 半小时没动作就收掉后台页和会话放行,标记不一直挂着。
    _idleTimer = Timer(const Duration(minutes: 30), () => unawaited(_closeSession()));
  }

  static Future<String> execute(String action, Map<String, Object?> args, {required bool confirmed}) async {
    _touchIdle();
    switch (action) {
      case 'browser_open':
        return _open(args);
      case 'browser_list_environments':
        return _listEnvironments();
      case 'browser_close':
        await _closeSession();
        return '后台浏览器页已关掉';
      case 'browser_read':
        return _read();
      case 'browser_click':
        return _click(args, confirmed);
      case 'browser_fill':
        return _fill(args, confirmed);
      default:
        throw StateError('不认识的浏览器动作 $action');
    }
  }

  /// 她点叫停:停加载、撤会话放行,后续动作拒绝,直到重新授权打开。
  static void stop() {
    if (_controller == null) return;
    _stopped = true;
    BrowserSessionGrant.revoke();
    unawaited(_controller!.runJavaScript('window.stop()').catchError((_) {}));
    _setStatus('已叫停 · ${_current.host}');
  }

  /// 删环境/清登录数据前调用:后台页正用这个环境就先收掉,
  /// 不然它的 WebView 占着 profile,原生侧拒绝删除。
  static Future<void> closeIfUsing(String accountId) async {
    if (_account?.id == accountId) await _closeSession();
  }

  static Future<void> _closeSession() async {
    _idleTimer?.cancel();
    _generation++;
    _guard?.dispose();
    WebViewGuard.release(_controller);
    _controller = null;
    _guard = null;
    _account = null;
    _current = Uri();
    _title = '';
    _stopped = false;
    BrowserSessionGrant.revoke();
    browserAgentStatus.value = null;
  }

  static String _accountLabel(BrowserAccount account) {
    final parts = [
      if (account.platform.trim().isNotEmpty) account.platform.trim(),
      account.name.trim().isEmpty ? '默认' : account.name.trim(),
    ];
    return parts.join(' · ');
  }

  static Future<String> _listEnvironments() async {
    final accounts = await _store.load();
    final lines = [
      for (final account in accounts.accounts)
        '- ${_accountLabel(account)}${account.id == accounts.activeId ? '（当前环境）' : ''}${account.encrypted ? '（无痕）' : ''}',
    ];
    return '内置浏览器环境共 ${accounts.accounts.length} 个:\n${lines.join('\n')}\n'
        '切环境用 browser_open 带 environment（环境名或平台名）,在那个环境的登录态里打开。';
  }

  static Future<BrowserAccount> _resolveAccount(String? environment) async {
    final accounts = await _store.load();
    if (environment == null || environment.trim().isEmpty) {
      return _account ?? accounts.active;
    }
    final want = environment.trim();
    for (final account in accounts.accounts) {
      if (account.id == want || account.name.trim() == want || account.platform.trim() == want) {
        return account;
      }
    }
    final names = accounts.accounts.map(_accountLabel).join('、');
    throw StateError('没有叫「$want」的浏览器环境;现有环境:$names');
  }

  static Future<void> _ensureController(BrowserAccount account) async {
    if (_controller != null && _account?.id == account.id) return;
    // 切环境换 WebView 不算新会话:她刚同意的放行保留,不重复弹卡。
    final wasGranted = BrowserSessionGrant.active;
    await _closeSession();
    if (wasGranted) BrowserSessionGrant.grant();
    final generation = ++_generation;
    final controller = WebViewController(onPermissionRequest: (r) => unawaited(r.deny()));
    _controller = controller;
    _account = account;
    final guard = WebViewGuard(
      onGone: (_) {
        if (generation == _generation) {
          _setStatus('后台页已关闭 · ${_current.host}');
        }
      },
    );
    _guard = guard;
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted).catchError((_) {});
    // 后台页与手动页同一环境同一指纹,别让 AI 操作时露真实设备。
    final fingerprint = BrowserFingerprint.forAccount(account);
    if (fingerprint != null) {
      await controller.setUserAgent(fingerprint.userAgent).catchError((_) {});
    }
    final id = WebViewGuard.identifierOf(controller);
    if (id != null) await WebProfileChannel.setProfile(id, account.profileName);
    await controller
        .setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              final target = Uri.tryParse(request.url);
              // 后台操作只走 http/https;tel:/intent:/file: 等一律拦下,不跳出 App。
              return target != null && (target.scheme == 'http' || target.scheme == 'https')
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            },
            onPageStarted: (url) {
              if (generation != _generation) return;
              if (fingerprint != null) {
                unawaited(controller.runJavaScript(fingerprint.script).catchError((_) {}));
              }
              _loadStarted = true;
              final uri = Uri.tryParse(url);
              if (uri != null) _current = uri;
              if (!_stopped) _setStatus('正在打开 ${_current.host}', busy: true);
            },
            onPageFinished: (url) {
              if (generation != _generation) return;
              final uri = Uri.tryParse(url);
              if (uri != null) _current = uri;
              unawaited(controller.getTitle().then((title) => _title = title ?? '').catchError((_) => ''));
              final waiter = _loadWaiter;
              if (waiter != null && !waiter.isCompleted) waiter.complete();
            },
            onWebResourceError: (error) {
              if (generation != _generation) return;
              if (error.isForMainFrame ?? true) {
                final waiter = _loadWaiter;
                if (waiter != null && !waiter.isCompleted) {
                  waiter.completeError(StateError('页面没打开（${error.description}）'));
                }
              }
            },
          ),
        )
        .catchError((_) {});
    final dark = WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
    await guard.attach(controller, dark: dark, textZoom: 100);
  }

  /// 等这次导航加载完;超时明说,不无限等。
  static Future<void> _waitLoad(Duration timeout) async {
    final waiter = _loadWaiter = Completer<void>();
    _loadStarted = false;
    try {
      await waiter.future.timeout(timeout);
    } on TimeoutException {
      throw StateError('页面 ${_current.host} 没在 ${timeout.inSeconds} 秒内加载完;可以 browser_read 看已加载的部分,或换个地址重试');
    } finally {
      if (identical(_loadWaiter, waiter)) _loadWaiter = null;
    }
    // 脚本后渲染的内容等一小会再读/点。
    await Future<void>.delayed(const Duration(milliseconds: 700));
  }

  static Future<String> _open(Map<String, Object?> args) async {
    final raw = args['url'];
    if (raw is! String || raw.trim().isEmpty) throw StateError('browser_open 缺 url');
    final uri = Uri.tryParse(raw.contains('://') ? raw.trim() : 'https://${raw.trim()}');
    if (uri == null || uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw StateError('browser_open 只打开 http/https 地址:$raw');
    }
    if (uri.userInfo.isNotEmpty) throw StateError('browser_open 的地址不许带账号密码');
    final environment = args['environment'] is String ? args['environment'] as String : null;
    final account = await _resolveAccount(environment);
    await _ensureController(account);
    _stopped = false;
    _current = uri;
    _setStatus('正在打开 ${uri.host}', busy: true);
    final waiting = _waitLoad(const Duration(seconds: 25));
    await _controller!.loadRequest(uri).catchError((_) {});
    await waiting;
    final crossSite = _current.host != uri.host ? '（已跳转到 ${_current.host}）' : '';
    _setStatus('在 ${_current.host} 操作');
    return '已在后台打开 ${_current}$crossSite，环境「${_accountLabel(account)}」'
        '${_title.isEmpty ? '' : '，标题「$_title」'}。聊天页有状态标记，她可点开看、可叫停。'
        '用 browser_read 读正文。';
  }

  static WebViewController _requirePage() {
    final controller = _controller;
    if (controller == null) {
      throw StateError('后台浏览器页还没打开;先 browser_open 打开一个地址');
    }
    if (_stopped) {
      throw StateError('她已叫停后台浏览器操作;要继续先重新 browser_open 并经她授权');
    }
    return controller;
  }

  static Future<Object?> _runScript(String script) async {
    final controller = _requirePage();
    final raw = await controller.runJavaScriptReturningResult(script).timeout(const Duration(seconds: 15));
    Object? decoded = raw;
    for (var i = 0; i < 2 && decoded is String; i++) {
      try {
        decoded = jsonDecode(decoded);
      } on FormatException {
        break;
      }
    }
    return decoded;
  }

  static Future<String> _read() async {
    _setStatus('正在读 ${_current.host}', busy: true);
    final decoded = await _runScript(browserExtractScript);
    final page = decodeBrowserExtraction(decoded);
    if (page == null) throw StateError('页面文字没取到;页面可能还没加载完,稍等再 browser_read');
    var text = page.text;
    var truncated = page.truncated;
    if (text.length > browserAgentReadMaxChars) {
      text = text.substring(0, browserAgentReadMaxChars);
      truncated = true;
    }
    // 页面里疑似密钥打码后再给 AI;表单字段本就不进提取文字。
    text = maskSecrets(text, mark: '•');
    _setStatus('在 ${_current.host} 操作');
    final head = [
      if (page.title.isNotEmpty) '标题:${page.title}',
      '地址:${page.url}',
      if (_account != null) '浏览器环境:${_accountLabel(_account!)}',
    ].join('\n');
    final body = text.trim().isEmpty ? '(页面上没有可读文字;可能要登录,或内容是图片/脚本渲染)' : text;
    final tail = truncated ? '\n(正文太长,只取了前面 $browserAgentReadMaxChars 字)' : '';
    return '$head\n\n$body$tail';
  }

  static Future<String> _click(Map<String, Object?> args, bool confirmed) async {
    final text = args['text'] is String ? (args['text'] as String).trim() : null;
    final selector = args['selector'] is String ? (args['selector'] as String).trim() : null;
    if ((text == null || text.isEmpty) == (selector == null || selector.isEmpty)) {
      throw StateError('browser_click 需要 text 或 selector,二选一');
    }
    _setStatus('正在点「${text ?? selector}」· ${_current.host}', busy: true);
    // 先备好导航等待:点了跳页就等新页加载完,没跳就短等脚本反应。
    final waiting = _waitLoad(const Duration(seconds: 12));
    final decoded = await _runScript(_clickScript(confirmed: confirmed, text: text, selector: selector));
    if (decoded is! Map) {
      unawaited(waiting.catchError((_) {}));
      throw StateError('点击没执行成;页面可能还没加载完,稍等再试');
    }
    if (decoded['ok'] != true) {
      unawaited(waiting.catchError((_) {}));
      _setStatus('在 ${_current.host} 操作');
      if (decoded['confirm'] == true) throw const BrowserConfirmationRequired();
      final candidates = decoded['candidates'];
      final hint = candidates is List && candidates.isNotEmpty ? ';页面上可点的有:${candidates.take(10).join('、')}' : '';
      throw StateError('没找到要点的「${text ?? selector}」,没瞎点$hint');
    }
    final label = decoded['label'] is String ? decoded['label'] as String : (text ?? selector!);
    // 跳页的 onPageStarted 可能比点击脚本返回晚一拍,先短等再判。
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (_loadStarted) {
      await waiting;
    } else {
      unawaited(waiting.catchError((_) {}));
    }
    _setStatus('已点「$label」· ${_current.host}');
    return '已点「$label」，现在在 $_current${_title.isEmpty ? '' : '（$_title）'}。用 browser_read 看结果。';
  }

  static Future<String> _fill(Map<String, Object?> args, bool confirmed) async {
    final field = args['field'] is String ? (args['field'] as String).trim() : null;
    final value = args['value'];
    if (field == null || field.isEmpty || value is! String) {
      throw StateError('browser_fill 需要 field 和 value');
    }
    _setStatus('正在填「$field」· ${_current.host}', busy: true);
    final decoded = await _runScript(_fillScript(confirmed: confirmed, field: field, value: value));
    if (decoded is! Map) throw StateError('填写没执行成;页面可能还没加载完,稍等再试');
    if (decoded['ok'] != true) {
      _setStatus('在 ${_current.host} 操作');
      if (decoded['confirm'] == true) throw const BrowserConfirmationRequired();
      throw StateError('${decoded['error'] ?? '没找到输入框「$field」,没填'}');
    }
    final label = decoded['label'] is String ? decoded['label'] as String : field;
    _setStatus('已填「$label」· ${_current.host}');
    // 回执不回显填入的值,只报长度。
    return '已把「$label」填好（${value.length} 字）。还没提交;要提交再 browser_click 点提交按钮。';
  }

  static String _clickScript({required bool confirmed, String? text, String? selector}) =>
      '''
(() => {
  const wantText = ${jsonEncode(text)};
  const wantSelector = ${jsonEncode(selector)};
  const visible = (el) => {
    const r = el.getBoundingClientRect();
    const s = getComputedStyle(el);
    return r.width > 0 && r.height > 0 && s.display !== 'none' && s.visibility !== 'hidden';
  };
  const labelOf = (el) => (el.getAttribute('aria-label') || el.innerText
    || (['button', 'submit'].includes(el.type) && el.value) || el.title || '')
    .replace(/\\s+/g, ' ').trim();
  let target = null;
  if (wantSelector) {
    try { target = document.querySelector(wantSelector); } catch (e) {
      return JSON.stringify({ ok: false, candidates: [] });
    }
    if (target && !visible(target)) target = null;
  } else {
    const els = [...document.querySelectorAll('a, button, [role="button"], input[type="submit"], input[type="button"], summary')]
      .filter(visible);
    target = els.find((el) => labelOf(el) === wantText)
      || els.find((el) => labelOf(el).includes(wantText));
    if (!target) {
      const candidates = [...new Set(els.map(labelOf).filter(Boolean))].slice(0, 10);
      return JSON.stringify({ ok: false, candidates });
    }
  }
  if (!target) return JSON.stringify({ ok: false, candidates: [] });
  const control = target.closest('button, input, [role="button"], label, a') || target;
  const label = labelOf(control) || wantSelector || '';
  const submit = control.form || control.closest('form') || ['submit', 'image'].includes(control.type)
    || control.control?.form || control.hasAttribute('formaction')
    || new RegExp(${jsonEncode(browserSubmitPattern.pattern)}, 'i').test([label, control.innerText, control.title].join(' '));
  if (!$confirmed && submit) return JSON.stringify({ ok: false, confirm: true });
  target.scrollIntoView({ block: 'center' });
  target.click();
  return JSON.stringify({ ok: true, label });
})()
''';

  static String _fillScript({required bool confirmed, required String field, required String value}) =>
      '''
(() => {
  const want = ${jsonEncode(field)};
  const value = ${jsonEncode(value)};
  const visible = (el) => {
    const r = el.getBoundingClientRect();
    const s = getComputedStyle(el);
    return r.width > 0 && r.height > 0 && s.display !== 'none' && s.visibility !== 'hidden';
  };
  const labelOf = (el) => {
    const byFor = el.id && document.querySelector('label[for="' + CSS.escape(el.id) + '"]');
    const wrap = el.closest('label');
    return [el.getAttribute('aria-label'), el.placeholder, el.name, el.id,
      byFor && byFor.innerText, wrap && wrap.innerText]
      .filter(Boolean).join(' ').replace(/\\s+/g, ' ').trim();
  };
  let target = null;
  try { target = document.querySelector(want); } catch (e) { target = null; }
  if (!target || !/^(INPUT|TEXTAREA|SELECT)\$/.test(target.tagName)) {
    const els = [...document.querySelectorAll('input, textarea, select')].filter(visible);
    target = els.find((el) => labelOf(el) === want)
      || els.find((el) => labelOf(el).includes(want));
  }
  if (!target) return JSON.stringify({ ok: false, error: '没找到输入框「' + want + '」,没填;先 browser_read 看页面,或换 field 写法' });
  const type = (target.getAttribute('type') || '').toLowerCase();
  if (type === 'password') {
    return JSON.stringify({ ok: false, error: '「' + want + '」是密码框,不许 AI 代填;请她点开状态标记自己填' });
  }
  if (['hidden', 'file', 'checkbox', 'radio', 'submit', 'button', 'image'].includes(type)) {
    return JSON.stringify({ ok: false, error: '「' + want + '」不是可填文字的输入框(type=' + type + '),没填' });
  }
  const label = labelOf(target) || want;
  if (!$confirmed && new RegExp(${jsonEncode(browserSensitivePattern.pattern)}, 'i').test(label + ' ' + target.autocomplete)) {
    return JSON.stringify({ ok: false, confirm: true });
  }
  target.scrollIntoView({ block: 'center' });
  target.focus();
  if (target.tagName === 'SELECT') {
    const opt = [...target.options].find((o) => o.value === value || o.text.trim() === value);
    if (!opt) return JSON.stringify({ ok: false, error: '下拉框「' + label + '」没有这个选项,没填' });
    target.value = opt.value;
  } else {
    const proto = target.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
    setter.call(target, value);
  }
  target.dispatchEvent(new Event('input', { bubbles: true }));
  target.dispatchEvent(new Event('change', { bubbles: true }));
  return JSON.stringify({ ok: true, label });
})()
''';
}

/// 状态标记 + 展开层:挂在 App 根部,聊天页上方常显,不无声。
/// 后台时 WebView 缩到角落 2×2 继续跑;点标记展开看同一页,收起不中断;
/// 标记上的停止键随时叫停,叫停后变关闭键收掉会话。
class BrowserAgentLayer extends StatelessWidget {
  const BrowserAgentLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BrowserAgentStatus?>(
      valueListenable: browserAgentStatus,
      builder: (context, status, _) {
        final controller = BrowserAgent.controllerForLayer;
        if (status == null || controller == null) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        final expanded = status.expanded;
        return Stack(
          children: [
            if (expanded)
              Positioned.fill(
                child: Material(
                  color: scheme.surface,
                  child: SafeArea(
                    child: Column(
                      children: [
                        Row(
                          children: [
                            const SizedBox(width: 12),
                            Icon(AppIcons.browser, size: 18, color: scheme.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'AI 正在后台操作 · ${status.label}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ),
                            if (!status.stopped)
                              IconButton(tooltip: '叫停', icon: const Icon(AppIcons.stop), onPressed: browserAgentStop),
                            IconButton(
                              tooltip: '收起，继续后台',
                              icon: const Icon(AppIcons.expand),
                              onPressed: browserAgentToggleExpanded,
                            ),
                          ],
                        ),
                        Expanded(
                          child: WebViewWidget(
                            key: ValueKey('browser-agent-${BrowserAgent.generation}'),
                            controller: controller,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              Positioned(
                left: 0,
                bottom: 0,
                width: 2,
                height: 2,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: 0.01,
                    child: WebViewWidget(
                      key: ValueKey('browser-agent-${BrowserAgent.generation}'),
                      controller: controller,
                    ),
                  ),
                ),
              ),
            if (!expanded)
              Positioned(
                left: 0,
                right: 0,
                bottom: MediaQuery.paddingOf(context).bottom + 92,
                child: Center(
                  child: Material(
                    elevation: 3,
                    borderRadius: BorderRadius.circular(999),
                    color: scheme.surfaceContainerHighest,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: browserAgentToggleExpanded,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (status.busy)
                              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                            else
                              Icon(AppIcons.browser, size: 16, color: scheme.primary),
                            const SizedBox(width: 8),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 220),
                              child: Text(
                                'AI 后台浏览器 · ${status.label}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            IconButton(
                              tooltip: status.stopped ? '关掉' : '叫停',
                              visualDensity: VisualDensity.compact,
                              icon: Icon(status.stopped ? AppIcons.close : AppIcons.stop, size: 18),
                              onPressed: status.stopped
                                  ? () =>
                                        unawaited(executeBrowserAction('browser_close', const {}).catchError((_) => ''))
                                  : browserAgentStop,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
