// 内置浏览器当前页(read_web):浏览器页开着时登记它的 WebView,AI 经
// 逐次授权后壳才提取文字;页面已关时按当前账号的上次地址在该账号
// profile 里重开一遍再提取,登录态还是她的。没授权不提取、不缓存文字。

import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../state/read_web_state.dart' show registerReadWebExtractor;
import 'browser_accounts.dart';
import 'web_view_guard.dart';

/// 一次提取的上限:评论页够用,又不把整站塞进上下文。
const readWebMaxChars = 120000;

class BrowserPageText {
  const BrowserPageText({
    required this.url,
    required this.title,
    required this.account,
    required this.text,
    required this.truncated,
  });

  final String url;
  final String title;

  /// 浏览器账号名/平台(给 AI 分清是哪个登录态);空表示默认账号。
  final String account;
  final String text;
  final bool truncated;

  Map<String, Object?> toJson(String callId) => {
    'callId': callId,
    'url': url,
    'title': title,
    'account': account,
    'text': text,
    'truncated': truncated,
  };
}

class _LivePage {
  _LivePage({required this.controller, required this.account, required this.url, required this.title});

  final WebViewController controller;
  final BrowserAccount account;
  Uri url;
  String title;
}

/// 浏览器页开着时登记当前 WebView;只登记引用,不读文字。
abstract final class BrowserCurrent {
  static _LivePage? _live;

  /// App 启动时登记提取函数;没授权不提取、不缓存文字。
  static void install() {
    registerReadWebExtractor((callId) async => (await extract()).toJson(callId));
  }

  static void register(WebViewController controller, BrowserAccount account, Uri url, String title) {
    _live = _LivePage(controller: controller, account: account, url: url, title: title);
  }

  static void update(WebViewController controller, Uri url, String title) {
    final live = _live;
    if (live == null || !identical(live.controller, controller)) return;
    live.url = url;
    if (title.isNotEmpty) live.title = title;
  }

  static void unregister(WebViewController? controller) {
    if (controller != null && identical(_live?.controller, controller)) _live = null;
  }

  /// 已授权后调用:提取当前页文字。开着就读活页,关了就按上次地址重开。
  static Future<BrowserPageText> extract() async {
    final live = _live;
    if (live != null) {
      try {
        return await _extractFrom(live.controller, live.account);
      } catch (_) {
        // 活页已死(渲染进程没了等):落到重开上次地址,不直接失败。
        unregister(live.controller);
      }
    }
    return _extractByReopening();
  }

  static Future<BrowserPageText> _extractByReopening() async {
    final store = BrowserAccountStore();
    final accounts = await store.load();
    final account = accounts.active;
    final url = await store.loadLastUrl(account);
    if (url == null) {
      throw StateError('内置浏览器还没打开过页面,先在浏览器里打开要读的页面');
    }
    final controller = WebViewController(onPermissionRequest: (r) => unawaited(r.deny()));
    final finished = Completer<void>();
    final guard = WebViewGuard(
      onGone: (_) {
        if (!finished.isCompleted) finished.completeError(StateError('网页已关闭'));
      },
    );
    try {
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      final id = WebViewGuard.identifierOf(controller);
      if (id != null) await WebProfileChannel.setProfile(id, account.profileName);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final target = Uri.tryParse(request.url);
            return target != null && (target.scheme == 'http' || target.scheme == 'https')
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageFinished: (_) {
            if (!finished.isCompleted) finished.complete();
          },
          onWebResourceError: (error) {
            if ((error.isForMainFrame ?? true) && !finished.isCompleted) {
              finished.completeError(StateError('页面没打开'));
            }
          },
        ),
      );
      final dark = PlatformDispatcher.instance.platformBrightness == Brightness.dark;
      await guard.attach(controller, dark: dark, textZoom: 100);
      await controller.loadRequest(url);
      await finished.future.timeout(const Duration(seconds: 25));
      // 评论/信息流多是脚本后渲染的,等一小会再取。
      await Future<void>.delayed(const Duration(milliseconds: 900));
      return await _extractFrom(controller, account);
    } finally {
      guard.dispose();
      WebViewGuard.release(controller);
    }
  }

  static Future<BrowserPageText> _extractFrom(WebViewController controller, BrowserAccount account) async {
    final raw = await controller.runJavaScriptReturningResult(browserExtractScript).timeout(const Duration(seconds: 15));
    final page = decodeBrowserExtraction(raw);
    if (page == null) throw StateError('页面文字没取到');
    final label = [
      if (account.platform.trim().isNotEmpty) account.platform.trim(),
      if (account.name.trim().isNotEmpty) account.name.trim(),
    ].join(' · ');
    return BrowserPageText(
      url: page.url,
      title: page.title,
      account: label,
      text: page.text,
      truncated: page.truncated,
    );
  }
}

/// 提取脚本:走可见文本节点,跳过脚本/样式和表单字段(密码、验证码、
// 输入框草稿不进文字),块级元素之间断行,到上限截断并标明。
const browserExtractScript = r'''
(() => {
  const skip = new Set(['SCRIPT','STYLE','NOSCRIPT','TEXTAREA','INPUT','SELECT','OPTION','IFRAME','SVG','CANVAS']);
  const block = new Set(['P','DIV','LI','TR','H1','H2','H3','H4','H5','H6','ARTICLE','SECTION','HEADER','FOOTER','BLOCKQUOTE','PRE','TD','TH','DT','DD','FIGCAPTION']);
  const max = 120000;
  let out = '';
  let truncated = false;
  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  let node;
  let seen = 0;
  while ((node = walker.nextNode()) && seen++ < 60000) {
    let el = node.parentElement;
    let hidden = false;
    let isBlock = false;
    while (el && el !== document.body) {
      if (skip.has(el.tagName)) { hidden = true; break; }
      if (block.has(el.tagName)) isBlock = true;
      const style = getComputedStyle(el);
      if (style.display === 'none' || style.visibility === 'hidden') { hidden = true; break; }
      el = el.parentElement;
    }
    if (hidden) continue;
    const text = node.nodeValue.replace(/\s+/g, ' ').trim();
    if (!text) continue;
    out += (out && !out.endsWith('\n') ? (isBlock ? '\n' : ' ') : '') + text;
    if (out.length >= max) { truncated = true; break; }
  }
  return JSON.stringify({
    url: location.href,
    title: document.title || '',
    text: out.slice(0, max),
    truncated,
  });
})()
''';

/// 解提取脚本的返回值(WebView 可能再包一层 JSON 字符串);形态不对返回 null。
BrowserPageText? decodeBrowserExtraction(Object? raw) {
  Object? decoded = raw;
  for (var i = 0; i < 2 && decoded is String; i++) {
    try {
      decoded = jsonDecode(decoded);
    } on FormatException {
      return null;
    }
  }
  if (decoded is! Map) return null;
  final text = decoded['text'];
  if (text is! String) return null;
  final cleaned = text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  final capped = cleaned.length > readWebMaxChars;
  return BrowserPageText(
    url: decoded['url'] is String ? decoded['url'] as String : '',
    title: decoded['title'] is String ? decoded['title'] as String : '',
    account: '',
    text: capped ? cleaned.substring(0, readWebMaxChars) : cleaned,
    truncated: decoded['truncated'] == true || capped,
  );
}
