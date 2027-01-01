// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Layout after DSH Web's ApprovalPanel (warning hairline, warning strip, title,
// monospace command, right-aligned buttons).

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/host_text.dart';
import '../../../l10n/l10n.dart';
import '../../../state/approval_policy.dart';
import '../../../state/main_session_state.dart' show mainSessionProvider;
import '../../../state/side_chat_state.dart' show SideChatStatus, sideChatLinksProvider;
import '../../common/fluid_bits.dart';
import '../../common/risk_notice.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../tool_view.dart';
import 'chat_card.dart';

/// 答复审批,返回是否成功送达(批量授权只在成功后落账)。
typedef ApprovalResponder = Future<bool> Function(ApprovalRequest request, ApprovalDecision decision);

/// "本对话都允许":允许这一次,并让本对话之后的审批都自动放行。
typedef ApprovalAllowAll = Future<void> Function(ApprovalRequest request);

/// 外部 Agent 的"本对话全部放行":切到 bypass/full-access 并返回失败原因(成功为 null)。
typedef ApprovalAllowForSession = Future<String?> Function(ApprovalRequest request);

/// dsh_control 授权卡的「一段时间内同类免问」:记授权、执行这次并答复。
typedef ApprovalGrantDshControl = Future<void> Function(ApprovalRequest request, Duration duration);

final _allowAlwaysPrefix = RegExp(
  r'^(?:always\s+allow|allow\s+always|always|总是允许|始终允许)[\s:：·\-]*',
  caseSensitive: false,
);

/// Formats a backend `allow-always` option label honestly: strips redundant
/// generic prefixes and surfaces the narrow rule scope (`允许此类 · git status`),
/// falling back to concise `允许此类` when the backend sent only a generic label.
String formatAllowAlwaysLabel(L10n l10n, String? rawLabel) {
  final trimmed = rawLabel?.trim() ?? '';
  if (trimmed.isEmpty) return l10n.chatAllowSimilar;
  final scope = trimmed.replaceFirst(_allowAlwaysPrefix, '').trim();
  if (scope.isEmpty) return l10n.chatAllowSimilar;
  return l10n.chatAllowSimilarRule(scope);
}

/// 审批卡:**屏幕上最显眼的东西,但不靠大红色**。
///
/// 本机没有 bash 沙箱,审批是最后一道闸。外壳与标题行是 [ChatCard] 的
/// 「警示」语气:警示色盾牌 + 1px 警示细线,标题直接问「允许运行这条命令？」。
///
/// ```
/// ┌──────────────────────────────────┐
/// │ ⛉ 允许运行这条命令？             │
/// │   运行登录相关测试               │  说明(次级)
/// │ ┌──────────────────────────────┐ │
/// │ │ $ flutter test test/auth     │ │  命令井
/// │ └──────────────────────────────┘ │
/// │   沙箱外运行:需要联网            │  理由(三级)
/// │ [    拒绝    ]  [   允许本次   ] │  等宽两键,主色只给"允许本次"
/// │           本对话都允许           │  更宽的授权降为文字按钮,避免误触
/// └──────────────────────────────────┘
/// ```
class ApprovalCard extends ConsumerStatefulWidget {
  const ApprovalCard({
    super.key,
    required this.request,
    required this.onRespond,
    this.onAllowAll,
    this.onAllowAlways,
    this.onAllowForSession,
    this.onGrantDshControl,
    this.view,
    this.onRiskRouteChanged,
  });

  final ApprovalRequest request;
  final ApprovalResponder onRespond;

  /// DSH 原生对话的"本对话都允许";null 时不显示。
  final ApprovalAllowAll? onAllowAll;

  /// 外部 Agent 后端提供的窄范围"允许此类";仅在 `request.offersAllowAlways` 为真时显示。
  final ApprovalAllowAll? onAllowAlways;

  /// 外部 Agent 的"本对话全部放行";触发风险确认后切至放行模式。
  final ApprovalAllowForSession? onAllowForSession;

  /// dsh_control 非危险操作才显示免问时长选项;null 时不显示。
  final ApprovalGrantDshControl? onGrantDshControl;
  final ValueChanged<ModalRoute<Object?>>? onRiskRouteChanged;

  /// 对应的工具调用(有的话用它的命令 / 路径做正文)。
  final ToolView? view;

  @override
  ConsumerState<ApprovalCard> createState() => _ApprovalCardState();
}

enum _ApprovalBusy { reject, allowOnce, allowAlways, allowForSession, grant }

class _ApprovalCardState extends ConsumerState<ApprovalCard> {
  _ApprovalBusy? _busy;

  Future<void> _respond(ApprovalDecision decision) async {
    if (_busy != null) return;
    Feel.tap();
    setState(() => _busy = decision == ApprovalDecision.reject ? _ApprovalBusy.reject : _ApprovalBusy.allowOnce);
    await widget.onRespond(widget.request, decision);
    // 成功时卡片会随 HostRequestCancelled 消失;失败时恢复可点。
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _allowAll() async {
    final allowAll = widget.onAllowAll;
    if (_busy != null || allowAll == null) return;
    Feel.tap();
    // The whole conversation stops asking: said once, then trusted.
    if (!await confirmRisk(context, RiskNotices.allowForChat, onRouteChanged: widget.onRiskRouteChanged) || !mounted) {
      return;
    }
    setState(() => _busy = _ApprovalBusy.allowOnce);
    await allowAll(widget.request);
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _allowAlways() async {
    final allowAlways = widget.onAllowAlways;
    if (_busy != null || allowAlways == null || !widget.request.offersAllowAlways) return;
    Feel.tap();
    setState(() => _busy = _ApprovalBusy.allowAlways);
    await allowAlways(widget.request);
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _allowForSession() async {
    final allowForSession = widget.onAllowForSession;
    if (_busy != null || allowForSession == null) return;
    Feel.tap();
    if (!await confirmRisk(context, RiskNotices.allowForChat, onRouteChanged: widget.onRiskRouteChanged) || !mounted) {
      return;
    }
    setState(() => _busy = _ApprovalBusy.allowForSession);
    final error = await allowForSession(widget.request);
    if (!mounted) return;
    setState(() => _busy = null);
    if (error != null && error.trim().isNotEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(error.trim())));
    }
  }

  bool get _singleUse => _isDshControl || widget.request.raw['singleUse'] == true;

  bool get _isDshControl => widget.request.toolName == 'dsh_control';

  ApprovalClass get _cls => classifyApproval(widget.view?.name ?? widget.request.toolName, widget.view?.args);

  /// 本任务批量授权:同目录/同类步骤当天免问,这一次照常放行。
  Future<void> _allowTask() async {
    if (_busy != null) return;
    Feel.tap();
    setState(() => _busy = _ApprovalBusy.allowOnce);
    // 先答复本次,成功后才落批量授权;答复失败不留授权。
    final ok = await widget.onRespond(widget.request, ApprovalDecision.allowOnce);
    if (ok) ApprovalGrants.instance.grant(widget.request.sessionId, _cls);
    if (mounted) setState(() => _busy = null);
  }

  /// 删对话、关引擎永远逐次;装插件、整任务、改名、切对话逐次弹卡,
  /// 不给时长免问,换任务重新弹卡。动作读不到时也不给。
  bool get _grantable {
    if (!_isDshControl || widget.onGrantDshControl == null) return false;
    final action = widget.view?.arg('action');
    // 浏览器动作不给时长免问:放行只覆盖同一次浏览器会话,卡上已写清。
    return action != null &&
        !action.startsWith('browser_') &&
        !const {
          'delete_session',
          'stop_engine',
          'fill_api_key',
          'create_session',
          'install_plugin',
          'task',
          'rename_session',
          'switch_session',
          'set_engine_setting',
          'set_plugin_config',
          'set_shell_setting',
        }.contains(action);
  }

  Future<void> _grant(Duration duration) async {
    final grant = widget.onGrantDshControl;
    if (_busy != null || grant == null) return;
    Feel.tap();
    setState(() => _busy = _ApprovalBusy.grant);
    await grant(widget.request, duration);
    if (mounted) setState(() => _busy = null);
  }

  /// 只问一句话:允许打开抖音?允许写入这个文件?不露工具名和代码。
  String get _title {
    final name = widget.view?.name ?? widget.request.toolName;
    return switch (name) {
      'dsh_control' => appL10n.chatDshControlTitle,
      'read_web' => appL10n.chatReadWebTitle,
      'bash' || 'pwsh' => appL10n.chatApproveCommand,
      'write' => appL10n.chatApproveWrite,
      'edit' || 'str_replace_editor' => appL10n.chatApproveEdit,
      'web_fetch' => appL10n.chatApproveWebpage,
      'web_search' => appL10n.chatApproveSearch,
      _ => '允许${_cls.summary}？',
    };
  }

  String? _reason(String locale) =>
      localizedHostText(widget.request.displayReason, locale: locale, fallback: widget.request.reason);

  /// 开旁聊防重复:同主对话下已有同名 running 旁聊,卡上标注,她批准才再开。
  String? get _duplicateSideChatNote {
    if (!_isDshControl || widget.view?.arg('action') != 'create_session') return null;
    final title = widget.view?.arg('title');
    if (title == null || title.isEmpty) return null;
    final parents = {widget.request.sessionId, ref.watch(mainSessionProvider)};
    final dup = ref
        .watch(sideChatLinksProvider)
        .values
        .any((l) => l.title == title && l.status == SideChatStatus.running && parents.contains(l.parentId));
    return dup ? '已有同名旁聊「$title」在跑，批准会再开一个。' : null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    // 授权页只留标题和按钮:不滚代码、不贴说明和理由。
    // dsh_control 的 reason 是「改什么、改成什么」,read_web 的是读哪一页,那一句保留。
    final reason = _isDshControl || widget.request.toolName == 'read_web' ? _reason(l10n.localeName) : null;
    const button = Size(0, 44);

    return ChatCard(
      icon: AppIcons.approval,
      title: _title,
      tone: ChatCardTone.attention,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(ChatCard.inset, 0, ChatCard.inset, ChatCard.inset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 不盲批:摘要和目标路径露在卡上,完整命令仍不滚。
              if (!_isDshControl && widget.request.toolName != 'read_web') ...[
                Text(
                  _cls.scope == null ? _cls.summary : '${_cls.summary} · ${_cls.scope}',
                  key: const ValueKey('approval-summary'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: _cls.risk == ApprovalRisk.danger ? dsh.warning : colors.onSurfaceVariant,
                    fontWeight: _cls.risk == ApprovalRisk.danger ? FontWeight.w700 : null,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              if (reason != null && reason.trim().isNotEmpty) ...[
                Text(reason.trim(), style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
                const SizedBox(height: 4),
              ],
              if (_duplicateSideChatNote case final note?) ...[
                Text(
                  note,
                  key: const ValueKey('approval-duplicate-side-chat'),
                  style: theme.textTheme.bodyMedium?.copyWith(color: dsh.warning, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy == null ? () => _respond(ApprovalDecision.reject) : null,
                      style: OutlinedButton.styleFrom(
                        minimumSize: button,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        side: BorderSide(color: colors.outline.withValues(alpha: 0.5)),
                      ),
                      child: _BusySwap(busy: _busy == _ApprovalBusy.reject, child: Text(l10n.chatDecline)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy == null ? () => _respond(ApprovalDecision.allowOnce) : null,
                      style: FilledButton.styleFrom(
                        minimumSize: button,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: _BusySwap(
                        busy: _busy == _ApprovalBusy.allowOnce,
                        color: colors.onPrimary,
                        child: Text(l10n.chatAllow),
                      ),
                    ),
                  ),
                ],
              ),
              if (_cls.grantable && !_singleUse) ...[
                const SizedBox(height: 8),
                FilledButton.tonal(
                  key: const ValueKey('approval-allow-task'),
                  onPressed: _busy == null ? _allowTask : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 40),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(l10n.chatAllowTask),
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.chatAllowTaskHint(
                    _cls.scope ?? '',
                    _cls.category == 'extract' ? l10n.chatGrantCategoryExtract : l10n.chatGrantCategoryWrite,
                  ),
                  key: const ValueKey('approval-allow-task-hint'),
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
              if (!_singleUse && widget.onAllowAlways != null && widget.request.offersAllowAlways) ...[
                const SizedBox(height: 8),
                Tooltip(
                  message: widget.request.allowAlwaysLabel ?? '',
                  child: FilledButton.tonal(
                    key: const ValueKey('approval-allow-always'),
                    onPressed: _busy == null ? _allowAlways : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(double.infinity, 40),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    child: _BusySwap(
                      busy: _busy == _ApprovalBusy.allowAlways,
                      color: colors.onSecondaryContainer,
                      child: Text(
                        formatAllowAlwaysLabel(l10n, widget.request.allowAlwaysLabel),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ],
              if (_grantable)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TextButton(
                        key: const ValueKey('approval-dsh-control-grant-hour'),
                        onPressed: _busy == null ? () => _grant(const Duration(hours: 1)) : null,
                        child: Text(l10n.chatDshControlGrantHour),
                      ),
                      TextButton(
                        key: const ValueKey('approval-dsh-control-grant-day'),
                        onPressed: _busy == null ? () => _grant(const Duration(hours: 24)) : null,
                        child: Text(l10n.chatDshControlGrantDay),
                      ),
                    ],
                  ),
                )
              else if (!_singleUse && widget.onAllowForSession != null && _cls.risk != ApprovalRisk.danger)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Center(
                    child: TextButton(
                      key: const ValueKey('approval-allow-session'),
                      onPressed: _busy == null ? _allowForSession : null,
                      style: TextButton.styleFrom(
                        foregroundColor: dsh.warning,
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        textStyle: theme.textTheme.labelMedium?.copyWith(fontSize: 13),
                      ),
                      child: _BusySwap(
                        busy: _busy == _ApprovalBusy.allowForSession,
                        color: dsh.warning,
                        child: Text(l10n.chatAllowSessionBypass),
                      ),
                    ),
                  ),
                )
              else if (widget.onAllowAll != null && !_singleUse && _cls.risk != ApprovalRisk.danger)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Center(
                    child: TextButton(
                      onPressed: _busy == null ? _allowAll : null,
                      style: TextButton.styleFrom(
                        foregroundColor: colors.onSurfaceVariant,
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        textStyle: theme.textTheme.labelMedium?.copyWith(fontSize: 13),
                      ),
                      child: Text(l10n.chatAllowForChat),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 按钮文字与小环交叉淡变(按钮宽度不跟着跳)。
class _BusySwap extends StatelessWidget {
  const _BusySwap({required this.busy, required this.child, this.color});

  final bool busy;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.quick),
      child: busy
          ? AppMotion.fluid(context)
                ? QuietArc(key: const ValueKey('busy'), size: 16, color: color ?? Theme.of(context).colorScheme.primary)
                : SizedBox.square(
                    key: const ValueKey('busy'),
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: color),
                  )
          : KeyedSubtree(key: const ValueKey('idle'), child: child),
    );
  }
}
