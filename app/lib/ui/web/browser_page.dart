// The built-in browser page: links from chat open here, inside the shell,
// instead of jumping to the system browser. One account (browser_accounts
// .dart) is one WebView profile; switching accounts builds a fresh WebView
// in the other account's profile and reloads the current address there, so
// each account keeps its own sign-in state.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../l10n/l10n.dart';
import '../theme/app_icons.dart';
import 'browser_accounts.dart';
import 'browser_agent.dart';
import 'browser_current.dart';
import 'browser_fingerprint.dart';
import 'browser_start_page.dart';
import 'web_view_guard.dart';

/// Opens [url] in the built-in browser page. http/https only; anything else
/// is the caller's to hand to the system.
Future<void> openBrowserPage(BuildContext context, Uri url) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BrowserPage(url: url)));

class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key, this.url, this.accountId});

  /// Null from the account list: reopen the last address, or stand on the
  /// address field when there is none yet.
  final Uri? url;

  /// The account whose window this is; null keeps the stored active one.
  final String? accountId;

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  final _store = BrowserAccountStore();
  final _address = TextEditingController();
  BrowserAccounts? _accounts;
  WebViewController? _controller;
  WebViewGuard? _guard;
  Uri _current = Uri();
  String _title = '';
  int _progress = 0;
  bool _loading = true;
  bool _canBack = false;
  bool _canForward = false;
  bool _gone = false;

  /// The current WebView really runs in its account's profile. False where
  /// the device has no MULTI_PROFILE (or setting it failed): every account
  /// then shares the default profile, and the page says so instead of
  /// silently mixing sign-ins. True until known, so no warning flashes.
  bool _isolated = true;

  /// An external-app confirmation is already up; further tel:/mailto:/sms:
  /// requests do not stack dialogs.
  bool _confirmingExternal = false;
  bool _fullscreen = false;

  /// Each account switch (and renderer reopen) is a new WebView.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _current = widget.url ?? Uri();
    _address.text = widget.url?.toString() ?? '';
    unawaited(_start());
  }

  @override
  void dispose() {
    if (_fullscreen) unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    _address.dispose();
    _addressFocus.dispose();
    BrowserCurrent.unregister(_controller);
    _guard?.dispose();
    WebViewGuard.release(_controller);
    super.dispose();
  }

  Future<void> _start() async {
    var accounts = await _store.load();
    if (widget.accountId case final id?) accounts = accounts.select(id);
    accounts = accounts.touch(accounts.activeId);
    await _store.save(accounts);
    final target = widget.url ?? await _store.loadLastUrl(accounts.active);
    if (!mounted) return;
    setState(() => _accounts = accounts);
    if (target == null) {
      setState(() => _loading = false);
      return;
    }
    _current = target;
    _address.text = target.toString();
    await _open(accounts.active, target);
  }

  /// A fresh WebView in [account]'s profile, loading [url]. The profile is
  /// set before the first load; where the device has no MULTI_PROFILE the
  /// WebView keeps the shared default profile, the page still opens, and a
  /// standing notice says the accounts are not isolated there.
  Future<void> _open(BrowserAccount account, Uri url) async {
    final generation = ++_generation;
    // The previous account's WebView leaves the tree with this setState;
    // destroy it after the frame so its profile is free to delete.
    BrowserCurrent.unregister(_controller);
    _guard?.dispose();
    WebViewGuard.release(_controller);
    final controller = WebViewController(onPermissionRequest: (r) => unawaited(r.deny()));
    BrowserCurrent.register(controller, account, url, '');
    final guard = WebViewGuard(
      onGone: (_) {
        BrowserCurrent.unregister(_controller);
        if (mounted && generation == _generation) setState(() => _gone = true);
      },
    );
    setState(() {
      _controller = controller;
      _guard = guard;
      _gone = false;
      _isolated = true;
      _loading = true;
      _progress = 0;
      _canBack = false;
      _canForward = false;
    });
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted).catchError((_) {});
    // 指纹隔离:命名环境用稳定 persona(UA 原生设置,余项页面注入),
    // 默认环境保持真实。见 browser_fingerprint.dart 的能力边界说明。
    final fingerprint = BrowserFingerprint.forAccount(account);
    if (fingerprint != null) {
      await controller.setUserAgent(fingerprint.userAgent).catchError((_) {});
    }
    final id = WebViewGuard.identifierOf(controller);
    final isolated = id != null && await WebProfileChannel.setProfile(id, account.profileName);
    if (!mounted || generation != _generation) return;
    if (!isolated) setState(() => _isolated = false);
    await controller
        .setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              final target = Uri.tryParse(request.url);
              if (target != null && (target.scheme == 'http' || target.scheme == 'https')) {
                return NavigationDecision.navigate;
              }
              // Only tel:/mailto:/sms: may leave, and only after the person
              // confirms; intent:/file:/content:/javascript: and every
              // other scheme are refused outright, never handed out.
              if (target != null &&
                  request.isMainFrame &&
                  (target.scheme == 'tel' || target.scheme == 'mailto' || target.scheme == 'sms')) {
                unawaited(_confirmExternal(target));
              }
              return NavigationDecision.prevent;
            },
            onPageStarted: (url) => _pageChanged(controller, generation, account, url),
            onPageFinished: (url) => _pageChanged(controller, generation, account, url, finished: true),
            onProgress: (p) {
              if (mounted && generation == _generation) setState(() => _progress = p);
            },
            onWebResourceError: (error) {
              if (mounted && generation == _generation && (error.isForMainFrame ?? true)) {
                setState(() => _loading = false);
              }
            },
          ),
        )
        .catchError((_) {});
    if (!mounted || generation != _generation) return;
    final dark = Theme.of(context).brightness == Brightness.dark;
    await guard.attach(controller, dark: dark, textZoom: 100);
    if (!mounted || generation != _generation) return;
    await controller.loadRequest(url).catchError((_) {});
  }

  /// A page asked to open [target] (tel:/mailto:/sms:) outside: the person
  /// sees where it goes and decides; nothing leaves on the page's say-so.
  Future<void> _confirmExternal(Uri target) async {
    if (!mounted || _confirmingExternal) return;
    _confirmingExternal = true;
    try {
      final l10n = context.l10n;
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l10n.webBrowserOpenExternal),
          content: Text(target.toString()),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonOpen)),
          ],
        ),
      );
      if (ok == true) {
        await launchUrl(target, mode: LaunchMode.externalApplication).catchError((_) => false);
      }
    } finally {
      _confirmingExternal = false;
    }
  }

  void _pageChanged(
    WebViewController controller,
    int generation,
    BrowserAccount account,
    String url, {
    bool finished = false,
  }) {
    if (!mounted || generation != _generation) return;
    final uri = Uri.tryParse(url);
    setState(() {
      _loading = !finished;
      if (uri != null) _current = uri;
      if (finished) _progress = 100;
    });
    if (finished && uri != null) {
      unawaited(_store.saveLastUrl(account, uri));
      unawaited(_store.recordHistory(account, uri));
      // A page loaded in this account: its profile now holds her sign-in.
      final accounts = _accounts;
      if (accounts != null && !accounts.active.signedIn) {
        final next = accounts.touch(accounts.activeId, signedIn: true);
        setState(() => _accounts = next);
        unawaited(_store.save(next));
      }
    }
    final fingerprint = BrowserFingerprint.forAccount(account);
    if (fingerprint != null) {
      unawaited(controller.runJavaScript(fingerprint.script).catchError((_) {}));
    }
    if (!_addressFocus.hasFocus) _address.text = url;
    BrowserCurrent.update(controller, _current, _title);
    unawaited(_syncHistory(controller, generation));
  }

  final _addressFocus = FocusNode();

  Future<void> _syncHistory(WebViewController controller, int generation) async {
    final back = await controller.canGoBack().catchError((_) => false);
    final forward = await controller.canGoForward().catchError((_) => false);
    final title = await controller.getTitle().catchError((_) => null);
    if (!mounted || generation != _generation) return;
    setState(() {
      _canBack = back;
      _canForward = forward;
      _title = title ?? '';
    });
    BrowserCurrent.update(controller, _current, _title);
  }

  Future<void> _switchTo(BrowserAccounts accounts) async {
    setState(() => _accounts = accounts);
    await _store.save(accounts);
    // 切账号不把当前页带过去:开它自己的上次地址,没有就停起始页。
    final target = await _store.loadLastUrl(accounts.active);
    if (!mounted) return;
    if (target == null) {
      _generation++;
      BrowserCurrent.unregister(_controller);
      _guard?.dispose();
      WebViewGuard.release(_controller);
      setState(() {
        _controller = null;
        _current = Uri();
        _address.text = '';
        _title = '';
        _loading = false;
      });
    } else {
      _current = target;
      _address.text = target.toString();
      await _open(accounts.active, target);
    }
  }

  void _submitAddress(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final uri = Uri.tryParse(trimmed.contains('://') ? trimmed : 'https://$trimmed');
    if (uri == null || uri.host.isEmpty) return;
    _addressFocus.unfocus();
    _current = uri;
    final active = _accounts?.active;
    if (active != null) unawaited(_store.saveLastUrl(active, uri));
    final controller = _controller;
    if (controller == null) {
      final accounts = _accounts;
      if (accounts != null) unawaited(_open(accounts.active, uri));
    } else {
      unawaited(controller.loadRequest(uri).catchError((_) {}));
    }
  }

  String _accountLabel(BrowserAccount account) =>
      account.name.trim().isEmpty ? context.l10n.commonDefault : account.name.trim();

  void _toggleFullscreen() {
    setState(() => _fullscreen = !_fullscreen);
    unawaited(
      SystemChrome.setEnabledSystemUIMode(_fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge),
    );
  }

  Future<void> _showWindows() async {
    final accounts = _accounts;
    if (accounts == null) return;
    final l10n = context.l10n;
    final action = await showModalBottomSheet<(String, String?)>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) {
        final theme = Theme.of(sheet);
        final scheme = theme.colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(l10n.browserWindows, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(width: 10),
                    Chip(label: Text('${accounts.accounts.length}'), visualDensity: VisualDensity.compact),
                    const Spacer(),
                    IconButton(icon: const Icon(AppIcons.close), onPressed: () => Navigator.pop(sheet)),
                  ],
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.9,
                    children: [
                      for (final account in accounts.accounts)
                        Material(
                          color: scheme.surface,
                          borderRadius: BorderRadius.circular(22),
                          child: InkWell(
                            key: ValueKey('browser-window-${account.id}'),
                            borderRadius: BorderRadius.circular(22),
                            onTap: () => Navigator.pop(sheet, ('open', account.id)),
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(
                                  color: account.id == accounts.activeId ? scheme.primary : scheme.outlineVariant,
                                  width: account.id == accounts.activeId ? 2 : 0.6,
                                ),
                              ),
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: scheme.surfaceContainerLow,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Center(
                                        child: Icon(AppIcons.browser, size: 36, color: scheme.onSurfaceVariant),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      if (account.id == accounts.activeId)
                                        Icon(AppIcons.selected, size: 18, color: scheme.primary),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(_accountLabel(account), maxLines: 1, overflow: TextOverflow.ellipsis),
                                            Text(
                                              account.id == accounts.activeId && _current.hasScheme
                                                  ? _current.host
                                                  : l10n.browserStartPage,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.bodySmall?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        key: ValueKey('browser-window-close-${account.id}'),
                                        icon: const Icon(AppIcons.close, size: 18),
                                        tooltip: l10n.commonClose,
                                        onPressed: () => Navigator.pop(sheet, ('close', account.id)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  key: const ValueKey('browser-new-window'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: () => Navigator.pop(sheet, ('new', null)),
                  icon: const Icon(AppIcons.add),
                  label: Text(l10n.browserNewWindow),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (action == null || !mounted) return;
    final (kind, id) = action;
    if (kind == 'open' && id != null && id != accounts.activeId) {
      await _switchTo(accounts.select(id).touch(id));
    } else if (kind == 'close' && id != null) {
      final last = accounts.accounts.length == 1;
      final next = accounts.remove(id, fallbackId: BrowserAccountStore.newId());
      setState(() => _accounts = next);
      await _store.save(next);
      // 先切走/收掉占着 profile 的 WebView(自己的和 AI 后台页),
      // 不然原生侧拒绝删除使用中的 profile,登录数据清不掉。
      await BrowserAgent.closeIfUsing(id);
      if (next.activeId != accounts.activeId) await _switchTo(next);
      await _store.purgeAccount(id);
      final result = await WebProfileChannel.deleteProfileWithRetry(
        'satoru-browser-$id',
        clearSharedIfUnsupported: last,
      );
      if (result != ProfileDeleteResult.deleted && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(switch (result) {
              ProfileDeleteResult.unsupported => '环境已删除。这台设备不支持环境隔离，登录数据和其它环境共用，没法单独清',
              ProfileDeleteResult.inUse => '还有页面在用这个环境，登录数据没清掉。关掉相关页面后再试一次',
              _ => '登录数据没清掉，再试一次',
            }),
          ),
        );
      }
    } else if (kind == 'new') {
      BrowserCurrent.unregister(_controller);
      final fresh = BrowserAccount(id: BrowserAccountStore.newId(), name: '');
      final next = accounts.add(fresh);
      setState(() {
        _accounts = next;
        _controller = null;
        _current = Uri();
        _address.text = '';
        _title = '';
        _loading = false;
      });
      await _store.save(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final accounts = _accounts;
    final controller = _controller;
    return PopScope(
      canPop: !_canBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_controller?.goBack().catchError((_) {}));
      },
      child: Scaffold(
        appBar: _fullscreen
            ? null
            : AppBar(
                leading: IconButton(
                  icon: const Icon(AppIcons.close),
                  tooltip: l10n.commonClose,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                titleSpacing: 0,
                title: TextField(
                  controller: _address,
                  focusNode: _addressFocus,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: Theme.of(context).textTheme.bodyMedium,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: scheme.surfaceContainerHighest,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    hintText: l10n.webBrowserAddress,
                  ),
                  onSubmitted: _submitAddress,
                ),
                actions: [
                  IconButton(
                    icon: const Icon(AppIcons.refresh),
                    tooltip: l10n.webRefresh,
                    onPressed: controller == null
                        ? null
                        : () => unawaited(
                            _loading
                                ? controller.runJavaScript('window.stop()').catchError((_) {})
                                : controller.reload().catchError((_) {}),
                          ),
                  ),
                  IconButton(
                    icon: const Icon(AppIcons.fullscreen),
                    tooltip: l10n.webBrowserFullscreen,
                    onPressed: _toggleFullscreen,
                  ),
                ],
                bottom: _loading
                    ? PreferredSize(
                        preferredSize: const Size.fromHeight(2),
                        child: LinearProgressIndicator(value: _progress > 0 ? _progress / 100 : null, minHeight: 2),
                      )
                    : null,
              ),
        body: Column(
          children: [
            if (!_isolated)
              Container(
                width: double.infinity,
                color: scheme.errorContainer,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Icon(AppIcons.warning, size: 18, color: scheme.onErrorContainer),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.webBrowserNotIsolated,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onErrorContainer),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: _gone
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(l10n.webPageClosed),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: accounts == null ? null : () => unawaited(_open(accounts.active, _current)),
                            child: Text(l10n.webReopen),
                          ),
                        ],
                      ),
                    )
                  : controller == null
                  ? accounts == null
                        ? const Center(child: CircularProgressIndicator())
                        : BrowserStartPage(
                            account: accounts.active,
                            label: _accountLabel(accounts.active),
                            onOpen: (uri) {
                              _current = uri;
                              _address.text = uri.toString();
                              unawaited(_open(accounts.active, uri));
                            },
                          )
                  : WebViewWidget(key: ValueKey(_generation), controller: controller),
            ),
          ],
        ),
        floatingActionButton: _fullscreen
            ? FloatingActionButton.small(
                tooltip: l10n.webBrowserExitFullscreen,
                onPressed: _toggleFullscreen,
                child: const Icon(AppIcons.fullscreen),
              )
            : null,
        bottomNavigationBar: _fullscreen
            ? null
            : SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (accounts != null && accounts.accounts.length > 1)
                      SizedBox(
                        height: 48,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          children: [
                            for (final account in accounts.accounts)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  key: ValueKey('browser-switch-${account.id}'),
                                  label: Text(_accountLabel(account)),
                                  selected: account.id == accounts.activeId,
                                  onSelected: account.id == accounts.activeId
                                      ? null
                                      : (_) => unawaited(_switchTo(accounts.select(account.id).touch(account.id))),
                                ),
                              ),
                          ],
                        ),
                      ),
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(AppIcons.back),
                          tooltip: l10n.commonBack,
                          onPressed: _canBack ? () => unawaited(controller?.goBack().catchError((_) {})) : null,
                        ),
                        IconButton(
                          icon: const Icon(AppIcons.forward),
                          tooltip: l10n.webBrowserForward,
                          onPressed: _canForward ? () => unawaited(controller?.goForward().catchError((_) {})) : null,
                        ),
                        Expanded(
                          child: Text(
                            _title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('browser-windows'),
                          icon: const Icon(AppIcons.allFeatures),
                          tooltip: l10n.browserWindows,
                          onPressed: accounts == null ? null : () => unawaited(_showWindows()),
                        ),
                        IconButton(
                          icon: const Icon(AppIcons.openExternal),
                          tooltip: l10n.webOpenInBrowser,
                          onPressed: _current.hasScheme
                              ? () => unawaited(
                                  launchUrl(_current, mode: LaunchMode.externalApplication).catchError((_) => false),
                                )
                              : null,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
