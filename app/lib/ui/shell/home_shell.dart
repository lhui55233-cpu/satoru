// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../l10n/l10n.dart';
import '../../desktop/ui/desktop_frame.dart';
import '../../links/app_links.dart';
import '../../pets/overlay_channel.dart' show petOverlayChannelProvider;
import '../../pets/pet_overlay_bridge.dart';
import '../../state/adaptive_layout_state.dart';
import '../../state/android_features.dart';
import '../../state/drawer_view_state.dart' show drawerSelectionProvider;
import '../../runtime/runtime_state.dart' show localRuntimeProvider;
import '../../state/agent_backend_state.dart';
import '../../state/engine_control.dart' show EngineControl;
import '../../state/hosts_state.dart' show activeHostProvider;
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../common/fluid_bits.dart' show FluidFadeIn;
import '../chat/agent_chat_screen.dart';
import '../chat/chat_screen.dart';
import '../chat/composer_toast.dart' show composerToastGap;
import '../engine/engine_screen.dart';
import '../engine/reset_outcome.dart';
import '../notify/background_net_host.dart';
import '../notify/background_pause_host.dart';
import '../notify/chat_alert_host.dart';
import '../notify/voice_model_host.dart';
import '../plugins/plugins_screen.dart';
import '../pets/pet_settings_page.dart';
import '../phone/phone_stop_watcher.dart';
import '../phone/system_actions_host.dart';
import '../remote/host_switcher.dart' show showHostSheet;
import '../remote/remote_screen.dart';
import '../safe_mode/safe_mode_notice_listener.dart';
import '../session/agent_conversation_panel.dart' show AgentDetailPanel;
import '../session/session_detail_page.dart';
import '../settings/search/settings_search_page.dart';
import '../settings/settings_screen.dart';
import '../share_code/share_code_host.dart';
import '../terminal/terminal_open.dart' show openTerminal;
import '../theme/theme.dart';
import '../wallpaper/wallpaper_backdrop.dart';
import '../web/browser_accounts_page.dart' show BrowserAccountsPage;
import '../web/dsh_web_launcher.dart';
import 'adaptive/adaptive_layout.dart';
import 'adaptive/adaptive_rail.dart';
import 'adaptive/adaptive_scaffold.dart';
import 'drawer_drag.dart';
import 'files_drawer.dart';
import 'muse_bottom_bar.dart';
import 'session_search_page.dart' show showSessionSearch;
import 'sessions_drawer.dart';
import 'clipboard_assist_host.dart';
import 'system_entry_host.dart';

/// Home: the chat screen, with the sessions drawer pulled over it from the left.
///
/// The drawer is driven by one [AnimationController] that a swipe moves
/// continuously (right to open, left to push back, same finger), so the drawer
/// follows the hand instead of playing a canned animation. Only the overlay
/// rebuilds per frame; the chat underneath never does.
///
/// From 840dp wide ([AdaptiveLayout]) the list stays on screen as a rail or a
/// sidebar and 对话详情 is a column beside the chat; ≡ then folds and unfolds
/// the list, and the drawer is only pulled over when the sidebar doesn't fit.
///
/// The right files drawer （只有文件， following the current chat) is pulled
/// in by a left swipe over the chat, mirrored to the sessions drawer; the
/// bottom bar is 对话 / 浏览器 / 终端 / 重启.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key, this.chatBuilder, this.initiallyOpen = false});

  /// Replaces [ChatScreen] (widget tests use a stand-in).
  @visibleForTesting
  final Widget Function(VoidCallback openDrawer)? chatBuilder;

  /// Starts with the drawer fully open (goldens).
  @visibleForTesting
  final bool initiallyOpen;

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> with TickerProviderStateMixin {
  late final AnimationController _drawer = AnimationController(
    vsync: this,
    duration: AppMotion.emphasized,
    value: widget.initiallyOpen ? 1 : 0,
  );

  /// Mirrors "drawer at all open" so only PopScope / ExcludeSemantics update on
  /// the 0 ↔ >0 edge without rebuilding ChatScreen, WallpaperBackdrop or drawers.
  late final _drawerOpen = ValueNotifier<bool>(widget.initiallyOpen);

  /// The right files drawer （只有文件）: same slide/scrim/back as the left
  /// one, mirrored. Pulled in by a left swipe over the chat.
  late final AnimationController _filesDrawer = AnimationController(vsync: this, duration: AppMotion.emphasized);
  late final _filesOpen = ValueNotifier<bool>(false);

  /// The pulled-over drawer's identity bar height: its notices stand above it.
  final _identityBar = ValueNotifier<double>(0);

  /// 「宠物设置」 from the floating pet's menu (every tap, not deduplicated).
  StreamSubscription<void>? _petSettings;

  @override
  void initState() {
    super.initState();
    _drawer.addListener(() => _drawerOpen.value = _drawer.value > 0);
    _filesDrawer.addListener(() => _filesOpen.value = _filesDrawer.value > 0);
    _petSettings = ref.read(petOverlayChannelProvider).settingsRequests.listen((_) {
      if (mounted) unawaited(PetSettingsPage.open(context));
    });
  }

  @override
  void dispose() {
    unawaited(_petSettings?.cancel());
    _drawer.dispose();
    _drawerOpen.dispose();
    _filesDrawer.dispose();
    _filesOpen.dispose();
    _identityBar.dispose();
    super.dispose();
  }

  /// 320 of list, plus the cutout or navigation bar it covers on a phone on
  /// its side (the drawer's content keeps clear of it), like the sidebar.
  double _drawerWidth(BuildContext context) => math.min(
    AdaptiveMetrics.sidebarWidth + MediaQuery.paddingOf(context).left,
    MediaQuery.sizeOf(context).width - 56,
  );

  void _slideOpen(AnimationController side) {
    FocusManager.instance.primaryFocus?.unfocus();
    side.animateTo(1, curve: AppMotion.glide, duration: AppMotion.of(context, AppMotion.emphasized));
  }

  void _slideClosed(AnimationController side) {
    FocusManager.instance.primaryFocus?.unfocus();
    side.animateBack(0, curve: AppMotion.glide, duration: AppMotion.of(context, AppMotion.standard));
  }

  void _openDrawer() => _slideOpen(_drawer);

  void _closeDrawer() => _slideClosed(_drawer);

  void _closeFiles() => _slideClosed(_filesDrawer);

  void _revealChat(bool animate) {
    if (_drawer.value == 0 && _filesDrawer.value == 0) return;
    if (animate) {
      _slideClosed(_drawer);
      _slideClosed(_filesDrawer);
    } else {
      _drawer.value = 0;
      _filesDrawer.value = 0;
    }
  }

  /// The columns as last built; what ≡ does depends on them.
  AdaptiveLayout _layout = const AdaptiveLayout.compact();

  /// ≡ (the header's, or the rail's): pull the drawer over, or fold / unfold
  /// the sidebar of a wide window.
  void _onMenu() {
    final prefs = ref.read(layoutPrefsProvider.notifier);
    switch (_layout.menuAction) {
      case MenuAction.overlay:
        _openDrawer();
      case MenuAction.expand:
        prefs.setSidebarOpen(true);
      case MenuAction.collapse:
        prefs.setSidebarOpen(false);
    }
  }

  Future<void> _search() async {
    final sessionId = await showSessionSearch(context);
    if (sessionId == null || !mounted) return;
    ref.read(currentSessionProvider.notifier).select(sessionId);
  }

  void _onDragStart(AnimationController side) {
    side.stop();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// [opening]: pixels towards fully open.
  void _onDragDelta(AnimationController side, double width, double opening) {
    if (width <= 0) return;
    side.value = (side.value + opening / width).clamp(0.0, 1.0);
  }

  /// [velocity]: pixels a second towards fully open.
  void _onDragEnd(AnimationController side, double width, double velocity) {
    if (velocity.abs() >= kMinFlingVelocity && width > 0) {
      final target = velocity > 0 ? 1.0 : 0.0;
      if (AppMotion.reduced(context)) {
        side.value = target;
        return;
      }
      // Not `fling`, which refuses a spring with any bounce. The controller's
      // bounds clip it: the bounce shapes the arrival, nothing goes past the edge.
      final spring = AppMotion.settle(AppMotion.flingSpring, side.value, target, velocity / width, landing: false);
      if (velocity > 0) {
        side.animateWith(spring);
      } else {
        side.animateBackWith(spring);
      }
      return;
    }
    if (side.value >= 0.5) {
      _slideOpen(side);
    } else {
      _slideClosed(side);
    }
  }

  void _openDestination(DrawerDestination destination) {
    final page = switch (destination) {
      // The active host's DSH Web, as every other 网页版 entry opens it.
      DrawerDestination.web => null,
      DrawerDestination.remote => const RemoteScreen(),
      DrawerDestination.plugins => const PluginsScreen(),
      DrawerDestination.engine => const EngineScreen(),
      DrawerDestination.settings => const SettingsScreen(),
      DrawerDestination.settingsSearch => const SettingsSearchPage(),
    };
    if (page == null) {
      openDshWeb(context, ref);
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    }
    // Close once the new page covers us, so "back" lands on the chat.
    Future<void>.delayed(AppMotion.slow, () {
      if (!mounted) return;
      _drawer.value = 0;
      _filesDrawer.value = 0;
    });
  }

  /// The bottom bar's 浏览器: the built-in multi-account browser, reopening
  /// the last address (or the address field + account list when there is
  /// none yet). Account switching lives inside the page.
  void _openBrowser() {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BrowserAccountsPage()));
    Future<void>.delayed(AppMotion.slow, () {
      if (!mounted) return;
      _drawer.value = 0;
    });
  }

  /// The drawer's swipe (right to open, left to push back).
  Map<Type, GestureRecognizerFactory> get _drawerGestures {
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    return {
      DrawerDragRecognizer: GestureRecognizerFactoryWithHandlers<DrawerDragRecognizer>(
        () => DrawerDragRecognizer(
          isOpen: () => _drawer.value > 0,
          onStart: () => _onDragStart(_drawer),
          onDelta: (dx) => _onDragDelta(_drawer, _drawerWidth(context), dx),
          onEnd: (velocity) => _onDragEnd(_drawer, _drawerWidth(context), velocity),
          debugOwner: this,
        ),
        (recognizer) => recognizer.gestureSettings = settings,
      ),
    };
  }

  /// The files drawer's swipe: left to pull it in over the chat, right to
  /// push it back. Closed, it only claims a leftward swipe past the touch
  /// slop, so the chat's horizontal scrollers (code blocks, tables) win
  /// first — that is [RightSideDragRecognizer]'s own rule.
  Map<Type, GestureRecognizerFactory> get _filesGestures {
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    return {
      RightSideDragRecognizer: GestureRecognizerFactoryWithHandlers<RightSideDragRecognizer>(
        () => RightSideDragRecognizer(
          isOpen: () => _filesDrawer.value > 0,
          onStart: () => _onDragStart(_filesDrawer),
          onDelta: (dx) => _onDragDelta(_filesDrawer, _drawerWidth(context), -dx),
          onEnd: (velocity) => _onDragEnd(_filesDrawer, _drawerWidth(context), -velocity),
          debugOwner: this,
        ),
        (recognizer) => recognizer.gestureSettings = settings,
      ),
    };
  }

  List<Widget> _backgroundHosts() => [
    // Notifications: routes taps, raises the in-app banner (draws nothing here).
    ChatAlertHost(onReveal: _revealChat),
    // Background running cut off by the phone, or on HarmonyOS suspended with the app:
    // one line under the header (draws nothing here).
    if (ref.watch(androidSystemFeaturesProvider))
      const BackgroundNetHost()
    else ...[
      const BackgroundPauseHost(),
      if (ref.watch(operatingSystemProvider) == 'ohos') ...[
        // 系统操作: its session and a handoff's prompt (draws nothing here).
        const SystemActionsHost(),
        // How a reset asked for before the app reopened came out (draws nothing).
        const ResetReceiptHost(),
      ],
    ],
    // The voice model chosen during setup: download, resume, ready / failed notices (draws nothing).
    const VoiceModelHost(),
    // App links / shared files: routes them to their feature (draws nothing).
    const LinkHost(),
    // Share codes (分享码): registers its links and files with the router.
    const ShareCodeHost(),
    // Share sheet, launcher shortcuts, the tile: into the chat (draws nothing).
    SystemEntryHost(onReveal: _revealChat),
    // 剪贴板助手:开关打开后前台检测,悬浮提示(关着时不读、不画)。
    const ClipboardAssistHost(),
  ];

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktop;
    final sessionId = ref.watch(currentSessionProvider);
    // An external agent engine (Claude Code, Codex…) has its own chat, and the
    // panels show its conversation, new or not, instead of the DSH one behind it;
    // opening a DSH conversation from the drawer goes back to DSH.
    final engine = ref.watch(activeAgentBackendProvider);
    final external = engine != null;
    ref.listen(currentSessionProvider, (previous, next) {
      if (next != null && next != previous && ref.read(activeAgentBackendProvider) != null) {
        unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
      }
    });
    // Another engine is another page: an agent's eases in rather than
    // swapping under the finger that picked it.
    final chat =
        widget.chatBuilder?.call(_onMenu) ??
        KeyedSubtree(
          key: ValueKey(engine ?? ''),
          child: external
              ? FluidFadeIn(child: AgentChatScreen(onOpenDrawer: _onMenu))
              : ChatScreen(onOpenDrawer: _onMenu, backdrop: false),
        );
    // The floating pet outside the app hears every pet state.
    ref.listen<void>(petOverlayBridgeProvider, (_, _) {});

    // A computer has its own window frame (no drawer to pull):
    // skip mobile-only MediaQuery / adaptive-layout / drawer watches so resizing
    // the desktop window never rebuilds HomeShell or its chat subtree.
    if (desktop) {
      return SafeModeNoticeListener(
        child: PhoneStopWatcher(
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: dshSystemOverlay(Theme.of(context).brightness),
            child: WallpaperBackdrop(
              child: Scaffold(
                backgroundColor: Colors.transparent,
                // The chat screen handles the keyboard itself.
                resizeToAvoidBottomInset: false,
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    ..._backgroundHosts(),
                    DesktopFrame(
                      chat: chat,
                      panel: external
                          ? const AgentDetailPanel(key: ValueKey('agent-detail-panel'))
                          : sessionId == null
                          ? null
                          : SessionDetailPage.panel(key: ValueKey(sessionId), sessionId: sessionId),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final width = _drawerWidth(context);
    final prefs = ref.watch(layoutPrefsProvider);
    // Multi-select in a list on screen (the open drawer, or the sidebar):
    // back ends it before anything else.
    final selecting = ref.watch(drawerSelectionProvider.select((s) => s != null));
    final layout = _layout = AdaptiveLayout.resolve(
      window: MediaQuery.sizeOf(context),
      padding: MediaQuery.paddingOf(context),
      hasSession: sessionId != null || external,
      sidebarOpen: prefs.sidebarOpen,
      panelOpen: prefs.panelOpen,
    );
    final sidebar = layout.left == LeftPane.sidebar;
    return SafeModeNoticeListener(
      child: PhoneStopWatcher(
        child: ListenableBuilder(
          listenable: _drawerOpen,
          builder: (context, child) => ValueListenableBuilder<bool>(
            valueListenable: _filesOpen,
            builder: (context, filesOpen, child) => PopScope(
              canPop: !_drawerOpen.value && !filesOpen && !(selecting && sidebar),
              onPopInvokedWithResult: (didPop, _) {
                if (didPop) return;
                final selection = ref.read(drawerSelectionProvider.notifier);
                if (filesOpen) {
                  _closeFiles();
                } else if (selection.active) {
                  selection.end();
                } else {
                  _closeDrawer();
                }
              },
              child: child!,
            ),
            child: child,
          ),
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: dshSystemOverlay(Theme.of(context).brightness),
            // 首页 / 对话 and the drawer: the custom wallpaper when one is in use.
            child: WallpaperBackdrop(
              child: _DrawerNoticeTheme(
                drawer: _drawer,
                identityBar: _identityBar,
                width: width,
                // The panel stands full height over the bottom bar, so its
                // identity bar sits a bottom-bar height below the body's
                // bottom edge a notice is measured from.
                bottomGap: sidebar ? 0 : -MuseBottomBar.height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Scaffold(
                      backgroundColor: Colors.transparent,
                      // The chat screen handles the keyboard itself.
                      resizeToAvoidBottomInset: false,
                      // 底栏（GPT 骨架、暖色，手机布局）：对话 / 浏览器 / 终端 /
                      // 重启四个纯图标，选中带浅色胶囊。终端打开当前对话的
                      // 终端（外接 Agent 的对话没有 DSH 会话，走主机终端）；
                      // 文件靠左滑拉出右边栏，不占底栏。重启是动作、无选中态，
                      // 与原个人页同一门控
                      // （本机/已装/不忙/非 root 维护，忙时转圈，无确认）。
                      // 底栏选中态恒为对话不串。
                      // The bar hides while the keyboard is up: the chat puts
                      // its composer on the keyboard, and a bar left standing
                      // would leave a bar-high gap between the two. Only this
                      // slot watches the inset, so the chat does not rebuild.
                      bottomNavigationBar: sidebar
                          ? null
                          : Consumer(
                              builder: (context, ref, _) {
                                if (MediaQuery.viewInsetsOf(context).bottom > 0) {
                                  return const SizedBox.shrink();
                                }
                                final runtime = ref.watch(localRuntimeProvider);
                                final isLocal = ref.watch(activeHostProvider).isLocal;
                                return MuseBottomBar(
                                  selectedIndex: 0,
                                  onSelected: (i) => switch (i) {
                                    0 => _revealChat(true),
                                    1 => _openBrowser(),
                                    2 => unawaited(
                                      openTerminal(
                                        context,
                                        ref,
                                        sessionId: ref.read(activeAgentBackendProvider) != null
                                            ? null
                                            : ref.read(currentSessionProvider),
                                      ),
                                    ),
                                    _ => unawaited(
                                      EngineControl.restart(ProviderScope.containerOf(context, listen: false)),
                                    ),
                                  },
                                  items: museBottomBarItems(
                                    chat: context.l10n.hubSettingsChat,
                                    browser: context.l10n.agentCmdBrowser,
                                    terminal: context.l10n.hubTerminal,
                                    restart: context.l10n.commonRestart,
                                    restartEnabled: EngineControl.canRestart(isLocalHost: isLocal, runtime: runtime),
                                    restartBusy: isLocal && EngineControl.restartBusy(runtime.status.phase),
                                  ),
                                );
                              },
                            ),
                      body: Stack(
                        fit: StackFit.expand,
                        children: [
                          ..._backgroundHosts(),
                          ListenableBuilder(
                            listenable: _drawerOpen,
                            builder: (context, child) => ExcludeSemantics(excluding: _drawerOpen.value, child: child!),
                            child: _SideParallax(
                              drawer: _drawer,
                              drawerWidth: width,
                              child: AdaptiveScaffold(
                                layout: layout,
                                // Stored choices arriving at launch snap into place.
                                animate: prefs.loaded,
                                body: RawGestureDetector(
                                  // translucent: join the hit chain without swallowing taps
                                  // meant for the chat; wraps the whole chat column so empty
                                  // areas still drag. Right swipe pulls the sessions
                                  // drawer, left swipe the files drawer; each recognizer
                                  // rejects the other's direction, and an open drawer's
                                  // overlay covers the chat, so the two never open
                                  // together. Not 对话详情 beside it: its tabs swipe.
                                  // No drawer to pull while the sidebar shows.
                                  behavior: HitTestBehavior.translucent,
                                  gestures: {if (!sidebar) ..._drawerGestures, if (!sidebar) ..._filesGestures},
                                  child: chat,
                                ),
                                sidebar: SessionsDrawer(
                                  key: const ValueKey('persistent-sidebar'),
                                  // It stays: picking a conversation just shows it.
                                  onClose: () {},
                                  onOpen: _openDestination,
                                ),
                                rail: AdaptiveRail(
                                  onMenu: _onMenu,
                                  menuTooltip: AdaptiveChrome.menuTooltipFor(layout),
                                  onSearch: _search,
                                  onHost: () => showHostSheet(
                                    context,
                                    onManage: () => _openDestination(DrawerDestination.remote),
                                  ),
                                  onWeb: () => _openDestination(DrawerDestination.web),
                                  onSettings: () => _openDestination(DrawerDestination.settings),
                                ),
                                panel: !layout.panelAvailable
                                    ? null
                                    : external
                                    ? const AgentDetailPanel(key: ValueKey('agent-detail-panel'))
                                    : sessionId == null
                                    ? null
                                    : SessionDetailPage.panel(key: ValueKey(sessionId), sessionId: sessionId),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // The drawer and its scrim stand over the whole shell,
                    // bottom bar included, full height like Muse's sidebar:
                    // inside the body alone the panel was cut off above the
                    // bar. Closed, nothing here is hit.
                    Positioned.fill(
                      child: RawGestureDetector(
                        behavior: HitTestBehavior.deferToChild,
                        gestures: _drawerGestures,
                        child: _DrawerOverlay(
                          animation: _drawer,
                          width: width,
                          drawer: SessionsDrawer(
                            onClose: _closeDrawer,
                            onOpen: _openDestination,
                            identityBarHeight: _identityBar,
                            drawerMotion: _drawer,
                          ),
                          onClose: _closeDrawer,
                        ),
                      ),
                    ),
                    // The right files drawer, mirrored: only files inside.
                    Positioned.fill(
                      child: RawGestureDetector(
                        behavior: HitTestBehavior.deferToChild,
                        gestures: _filesGestures,
                        child: _DrawerOverlay(
                          animation: _filesDrawer,
                          width: width,
                          right: true,
                          drawer: const FilesDrawer(),
                          onClose: _closeFiles,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// While the drawer is pulled over, notices (floating SnackBars without a
/// margin of their own) stand inside it: [SessionsDrawer.contentEdge] in from
/// either side of its content and [composerToastGap] above its identity bar,
/// clear of every key. Closed, the theme's placement is untouched; in
/// between they follow the drawer. Only SnackBars depend on this, so the
/// chat underneath still never rebuilds while the drawer moves.
class _DrawerNoticeTheme extends StatelessWidget {
  const _DrawerNoticeTheme({
    required this.drawer,
    required this.identityBar,
    required this.width,
    required this.bottomGap,
    required this.child,
  });

  final Animation<double> drawer;
  final ValueListenable<double> identityBar;

  /// The drawer's width, its content starting after the left inset.
  final double width;

  /// Air between the panel's bottom edge and the bottom bar under it (0
  /// where there is no bottom bar): the identity bar stands that much
  /// higher than the body's bottom edge a notice is measured from.
  final double bottomGap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final base = SnackBarTheme.of(context);
    final closed = base.insetPadding;
    final screen = MediaQuery.sizeOf(context).width;
    final padding = MediaQuery.paddingOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge([drawer, identityBar]),
      child: child,
      builder: (context, child) {
        final progress = drawer.value;
        var data = base;
        if (closed != null && progress > 0 && identityBar.value > 0) {
          // A floating SnackBar's margin lies inside the side insets (its
          // SafeArea) and stands on the bottom one, as the drawer's content does.
          final open = EdgeInsets.fromLTRB(
            SessionsDrawer.contentEdge,
            closed.top,
            math.max(0.0, screen - padding.right - width + SessionsDrawer.contentEdge),
            identityBar.value + bottomGap + composerToastGap,
          );
          data = base.copyWith(insetPadding: EdgeInsets.lerp(closed, open, progress));
        }
        return SnackBarTheme(data: data, child: child!);
      },
    );
  }
}

/// Scrim + drawer panel; the only part that rebuilds while the drawer moves. The
/// panel keeps its state when closed, while Visibility suppresses painting,
/// semantics and tickers until the first drag frame reveals it.
/// The fluid tier: as a side panel slides over, the page below drifts a little the
/// same way. Only a translation: scaling would make its glass re-sample at a new size.
class _SideParallax extends StatelessWidget {
  const _SideParallax({required this.drawer, required this.drawerWidth, required this.child});

  final Animation<double> drawer;
  final double drawerWidth;
  final Widget child;

  static const _share = 0.14;
  static const _still = AlwaysStoppedAnimation<double>(0);

  @override
  Widget build(BuildContext context) {
    final fluid = AppMotion.fluid(context);
    return AnimatedBuilder(
      animation: fluid ? drawer : _still,
      child: child,
      builder: (context, child) => Transform.translate(
        offset: fluid ? Offset(_share * drawer.value * drawerWidth, 0) : Offset.zero,
        child: child,
      ),
    );
  }
}

class _DrawerOverlay extends StatelessWidget {
  const _DrawerOverlay({
    required this.animation,
    required this.width,
    required this.drawer,
    required this.onClose,
    this.right = false,
  });

  final Animation<double> animation;
  final double width;
  final Widget drawer;
  final VoidCallback onClose;

  /// The files drawer: panel on the right edge, sliding in leftwards.
  final bool right;

  @override
  Widget build(BuildContext context) {
    final scrim = DshSurfaces.of(context).scrim;
    return AnimatedBuilder(
      animation: animation,
      child: RepaintBoundary(child: drawer),
      builder: (context, drawer) {
        final progress = animation.value;
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                ignoring: progress == 0,
                child: GestureDetector(
                  onTap: onClose,
                  child: ColoredBox(color: scrim.withValues(alpha: scrim.a * progress)),
                ),
              ),
            ),
            // 面板位置用 Transform 走(paint-only):每帧改 Positioned.left 会让
            // Stack 和整块抽屉重新布局,拖动时白白多一层成本。
            Positioned(
              left: right ? null : 0,
              right: right ? 0 : null,
              top: 0,
              bottom: 0,
              width: width,
              child: Visibility(
                visible: progress > 0,
                maintainState: true,
                child: Transform.translate(
                  offset: Offset((right ? 1 - progress : progress - 1) * (width + 24), 0),
                  child: drawer!,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
