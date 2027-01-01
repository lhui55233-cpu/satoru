import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../plugins/native/native_state.dart';
import '../../state/agent_backend_state.dart';
import '../../state/app_notes.dart';
import '../../state/attachments.dart' show splitUploadedFiles;
import '../../state/chat_state.dart' show CommandNotice, PendingPrompt, SendMode;
import '../../state/hidden_messages_state.dart';
import '../../state/hosts_state.dart' show activeHostProvider;
import '../../state/settings_state.dart';
import '../common/app_dialog.dart';
import '../common/bleed.dart';
import '../features/feature_format.dart' show formatWhen;
import '../plugins/native/native_message_scope.dart';
import '../theme/theme.dart';
import 'agent/agent_cards.dart';
import 'agent/agent_images.dart';
import 'chat_list.dart' show ChatRowList, StatusBarTop, replyStampOf;
import 'chat_rows.dart';
import 'widgets/approval_card.dart';
import 'widgets/assistant_message.dart';
import 'widgets/attachments.dart' show HeldPicture, SentAttachments;
import 'widgets/change_card.dart';
import 'widgets/command_row.dart';
import 'widgets/message_forward.dart';
import 'widgets/message_stamp.dart';
import 'widgets/notice_row.dart';
import 'widgets/peer_message.dart';
import 'widgets/question_card.dart';
import 'widgets/tool_row.dart';
import 'widgets/turn_footnote.dart';
import 'widgets/user_bubble.dart';

/// An external agent's conversation drawn, scrolled and animated like a DSH
/// one: the same rows ([deriveRows]: tool groups, folded turns, footnotes,
/// change cards) in [ChatList]'s own list ([ChatRowList]), so a reply streams,
/// tool calls open and fold, the list follows the bottom and offers the way
/// back to it exactly as there.
class AgentChatList extends ConsumerStatefulWidget {
  const AgentChatList({
    super.key,
    required this.items,
    required this.turns,
    required this.running,
    this.transcript,
    this.approvals = const [],
    this.questions = const [],
    this.pending,
    this.onRespond,
    this.onAllowAlways,
    this.onAllowForSession,
    this.onAnswer,
    this.onDismissQuestion,
    this.onOpenSubagent,
    this.onQuote,
    this.onEditResend,
    this.onSecondLook,
    this.onOpenTurn,
    this.toTop,
    this.readOnly = false,
    this.scrollable = true,
    this.topPadding = 0,
    this.bottomPadding = 0,
    this.scrolledUnder,
    this.sessionId,
    this.backend = 'dsh',
  });

  final List<ChatItem> items;
  final List<TurnTrace> turns;
  final bool running;

  /// Compactions, command output and images come from here.
  final AgentTranscript? transcript;
  final List<ApprovalRequest> approvals;
  final List<UserQuestionRequest> questions;
  final PendingPrompt? pending;
  final ApprovalResponder? onRespond;
  final ApprovalAllowAll? onAllowAlways;
  final ApprovalAllowForSession? onAllowForSession;
  final QuestionResponder? onAnswer;
  final Future<void> Function(UserQuestionRequest request)? onDismissQuestion;
  final SubagentOpener? onOpenSubagent;

  /// 「引用」 on a message: the passage above the composer, as DSH's.
  final ValueChanged<String>? onQuote;

  /// 「编辑后重发」:把改好的文字作为新消息发进这个 Agent 对话(旧段
  /// 本地藏掉,同 DSH 主对话);null = 不给编辑(只读子代理通道)。
  final Future<bool> Function(String text)? onEditResend;

  /// 「叫别的 Agent 看看」, for the last reply.
  final VoidCallback? onSecondLook;

  /// A turn's footnote tapped: where the turn's steps are (DSH opens its
  /// trajectory there).
  final VoidCallback? onOpenTurn;

  /// As [ChatList.toTop].
  final StatusBarTop? toTop;

  /// A subagent's lane: nothing to answer from here.
  final bool readOnly;

  /// False: a plain column for a page that scrolls itself.
  final bool scrollable;

  /// Scrolling: the header's height, which the list runs on under (as
  /// [ChatList.topInset]); the first row starts 8 below it. Otherwise: the
  /// space above the rows.
  final double topPadding;

  /// Scrolling: how far the list reaches below the composer's top edge (as
  /// [ChatList.bottomInset], `ChatLayout.overlap` on a chat page). The list
  /// keeps its last line 20 above the composer and clear of a pet standing on
  /// it, and floats the jump-to-bottom button 12 above it. Otherwise: the
  /// space below the rows.
  final double bottomPadding;

  /// Set to how far content has scrolled under the header (0..1), as
  /// [ChatList.scrolledUnder].
  final ValueNotifier<double>? scrolledUnder;

  /// Canonical `ext:<backend>:<sessionId>` scope for native message menus and fences.
  final String? sessionId;

  /// Active external agent backend id (`claude`, `codex`, `acp:agy`, …).
  final String backend;

  @override
  ConsumerState<AgentChatList> createState() => _AgentChatListState();
}

class _AgentChatListState extends ConsumerState<AgentChatList> {
  /// The rows, and what they were made of: the same list goes to the list
  /// while that is unchanged (an agent's status, usage or title moving on),
  /// so it is not taken for new content.
  List<ChatRow> _rows = const [];
  ({
    List<ChatItem> items,
    List<ApprovalRequest> approvals,
    List<UserQuestionRequest> questions,
    PendingPrompt? pending,
    bool running,
    bool fold,
    List<CommandNotice> commands,
    List<TurnTrace> turns,
    Set<int> hiddenSeqs,
    List<(int, int)> hiddenRanges,
  })?
  _made;

  /// 一次编辑重发在飞:防连点开两个弹窗、藏两段。
  bool _editing = false;

  Future<bool> _noRespond(ApprovalRequest _, ApprovalDecision _) async => false;

  /// The one message whose time line shows (a tap on it), as DSH's.
  final _stamp = ValueNotifier<String?>(null);

  void _toggleStamp(String id) => _stamp.value = _stamp.value == id ? null : id;

  @override
  void dispose() {
    _stamp.dispose();
    super.dispose();
  }

  List<CommandNotice> _commands() {
    final transcript = widget.transcript;
    if (transcript == null) return const [];
    return [
      for (final c in transcript.compactions)
        CommandNotice(
          id: 'compact-${c.seq}',
          name: 'compact',
          seq: c.seq,
          done: c.done,
          success: c.ok,
          text:
              c.error ??
              c.summary ??
              (c.preTokens != null && c.postTokens != null
                  ? context.l10n.agentCompactedTokens(c.preTokens!, c.postTokens!)
                  : null),
        ),
      for (final o in transcript.outputs)
        CommandNotice(
          id: 'out-${o.seq}',
          name: o.label.replaceFirst(RegExp(r'^/'), '').isEmpty ? '!' : o.label.replaceFirst(RegExp(r'^/'), ''),
          seq: o.seq,
          done: true,
          text: o.text,
        ),
    ];
  }

  /// What a DSH conversation would hold: a step that said nothing (only
  /// called tools) has no reply row, as DSH never makes one; neither has a
  /// reply that has not begun. On the fluid tier a reply that has not begun
  /// keeps its place, drawn as nothing (see [_row]), so its first words are
  /// revealed as they arrive instead of appearing in a lump.
  static List<ChatItem> _shown(List<ChatItem> items, {required bool fluid}) {
    bool empty(AssistantChatItem item) =>
        item.text.trim().isEmpty && item.reasoning.trim().isEmpty && !item.interrupted && !(fluid && item.streaming);
    if (!items.any((item) => item is AssistantChatItem && empty(item))) return items;
    return [
      for (final item in items)
        if (item is! AssistantChatItem || !empty(item)) item,
    ];
  }

  static bool _same<T>(List<T> a, List<T> b, [bool Function(T a, T b)? equal]) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!(equal?.call(a[i], b[i]) ?? identical(a[i], b[i]))) return false;
    }
    return true;
  }

  static bool _sameCommand(CommandNotice a, CommandNotice b) =>
      a.id == b.id &&
      a.name == b.name &&
      a.seq == b.seq &&
      a.done == b.done &&
      a.success == b.success &&
      a.text == b.text;

  static bool _sameTurn(TurnTrace a, TurnTrace b) =>
      identical(a, b) ||
      (a.turn == b.turn &&
          a.startSeq == b.startSeq &&
          a.endSeq == b.endSeq &&
          a.end == b.end &&
          identical(a.endReason, b.endReason) &&
          _same(a.spans, b.spans));

  List<ChatRow> _rowsFor({
    required bool fold,
    required bool fluid,
    required Set<int> hiddenSeqs,
    required List<(int, int)> hiddenRanges,
  }) {
    final made = (
      items: _shown(widget.items, fluid: fluid),
      approvals: widget.approvals,
      questions: widget.readOnly ? const <UserQuestionRequest>[] : widget.questions,
      pending: widget.pending,
      running: widget.running,
      fold: fold,
      commands: _commands(),
      turns: widget.turns,
      hiddenSeqs: hiddenSeqs,
      hiddenRanges: hiddenRanges,
    );
    final last = _made;
    if (last != null &&
        _same(last.items, made.items) &&
        _same(last.approvals, made.approvals) &&
        _same(last.questions, made.questions) &&
        identical(last.pending, made.pending) &&
        last.running == made.running &&
        last.fold == made.fold &&
        _same(last.commands, made.commands, _sameCommand) &&
        _same(last.turns, made.turns, _sameTurn) &&
        setEquals(last.hiddenSeqs, made.hiddenSeqs) &&
        listEquals(last.hiddenRanges, made.hiddenRanges)) {
      return _rows;
    }
    _made = made;
    return _rows = deriveRows(
      items: made.items,
      approvals: made.approvals,
      questions: made.questions,
      pending: [?made.pending],
      running: made.running,
      commands: made.commands,
      turns: made.turns,
      foldTurns: fold,
      hiddenSeqs: made.hiddenSeqs,
      hiddenRanges: made.hiddenRanges,
    );
  }

  @override
  Widget build(BuildContext context) {
    // 本地删掉/编辑藏掉的段:按 ext 会话键存,同 DSH 主对话的隐藏集。
    final sessionId = widget.sessionId;
    final host = ref.watch(activeHostProvider);
    final rows = _rowsFor(
      fold: ref.watch(settingsProvider.select((s) => s.foldCompletedTurns)),
      fluid: AppMotion.fluid(context),
      hiddenSeqs: sessionId == null
          ? const {}
          : ref.watch(
              hiddenMessagesProvider.select(
                (hidden) => hidden[HiddenMessagesController.keyFor(host, sessionId)] ?? const <int>{},
              ),
            ),
      hiddenRanges: sessionId == null
          ? const []
          : ref.watch(
              editedRangesProvider.select(
                (ranges) => ranges[HiddenMessagesController.keyFor(host, sessionId)] ?? const <(int, int)>[],
              ),
            ),
    );
    if (!widget.scrollable) {
      return Padding(
        padding: EdgeInsets.only(top: widget.topPadding, bottom: widget.bottomPadding),
        child: ChatRowList(rows: rows, buildRow: _row, turns: widget.turns, scrollable: false),
      );
    }
    return ChatRowList(
      rows: rows,
      buildRow: _row,
      turns: widget.turns,
      waiting: widget.readOnly ? 0 : widget.approvals.length + widget.questions.length,
      topInset: widget.topPadding,
      bottomInset: widget.bottomPadding,
      scrolledUnder: widget.scrolledUnder,
      toTop: widget.toTop,
    );
  }

  /// A sent message's pictures, right-aligned above its bubble as DSH's.
  Widget? _sentAttachments(String key, List<String> files) {
    final images = widget.transcript?.imagesOf(key) ?? const [];
    if (images.isEmpty && files.isEmpty) return null;
    final session = ref.read(agentChatProvider).session?.key ?? '';
    return SentAttachments.held(
      files: [for (final path in files) FileAttachment(name: path.split(RegExp(r'[\\/]')).last)],
      <HeldPicture>[
        for (final image in images)
          (
            tag: 'agent-img-$session-${image.id}',
            name: image.name,
            width: image.width,
            height: image.height,
            watch: (ref) => ref.watch(agentImageProvider((session, image.id))),
            read: (container) => container.read(agentImageProvider((session, image.id)).future),
          ),
      ],
    );
  }

  /// [child] with the pictures of row [key] under it, in the same column
  /// before they come as after: a call whose result brings pictures keeps
  /// its state (open, easing into place).
  Widget _withImages(Widget child, String key) {
    final images = widget.transcript?.imagesOf(key) ?? const [];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child,
        if (images.isNotEmpty) ...[const SizedBox(height: 8), AgentImageStrip(images: images)],
      ],
    );
  }

  /// 能不能改这个对话里的消息(删/编辑):只读通道与没落盘的会话不给。
  bool get _mutable => !widget.readOnly && widget.sessionId != null;

  /// 删除一条已落盘消息:本地隐藏落盘(重启不回来),给撤回。外部
  /// Agent 那边仍记得,确认文案已明说(deleteRemovesContext 为假)。
  void _deleteMessage(int seq) {
    final sessionId = widget.sessionId;
    if (sessionId == null) return;
    ref.read(hiddenMessagesProvider.notifier).hide(sessionId, seq);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: const Text('已删除这条消息'),
        action: SnackBarAction(
          label: '撤回',
          onPressed: () => ref.read(hiddenMessagesProvider.notifier).unhide(sessionId, seq),
        ),
      ),
    );
  }

  /// 「转发」到 DSH 对话:源是外部 Agent 对话,图片本体在 Agent 那边
  /// 取不回来,带图/带文件的明说转不了,不假转文字。
  void _forward({required bool fromAssistant, required String text, bool hasAttachments = false}) {
    final sessionId = widget.sessionId;
    if (sessionId == null) return;
    unawaited(
      showForwardSheet(
        context,
        ForwardPayload(
          sourceSessionId: sessionId,
          sourceTitle: '',
          fromAssistant: fromAssistant,
          text: text,
          unsupported: hasAttachments ? '带图片或文件的消息暂时转发不了：本体在对方 Agent 那边取不回来，只能转文字。' : null,
        ),
      ),
    );
  }

  /// 编辑旧消息原地重发(同 DSH 主对话定版):弹窗改完发回这个对话,
  /// 被编辑消息及其后当时已有的历史整段本地藏掉,不建分支。取消不动;
  /// 发送失败把藏段放回来。带图/带文件的不进这里(调用方不给入口),
  /// 免得重发丢附件。
  Future<void> _editPrompt(UserChatItem item, String shownText) async {
    final resend = widget.onEditResend;
    final sessionId = widget.sessionId;
    if (resend == null || sessionId == null || _editing) return;
    if (widget.running) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('正在生成，停下后再编辑重发。')));
      return;
    }
    _editing = true;
    try {
      var text = shownText;
      final edited = await showAppDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(context.l10n.chatEditAndResend),
          content: SingleChildScrollView(
            child: TextFormField(
              initialValue: text,
              onChanged: (value) => text = value,
              autofocus: true,
              minLines: 2,
              maxLines: 8,
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text(context.l10n.commonCancel)),
            TextButton(onPressed: () => Navigator.pop(dialog, text), child: Text(context.l10n.commonSend)),
          ],
        ),
      );
      if (edited == null || edited.trim().isEmpty || !mounted) return;
      if (widget.sessionId != sessionId || widget.running) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('对话已切换或正在生成，编辑没有发出去。')));
        return;
      }
      var through = item.seq;
      for (final it in widget.items) {
        final seq = switch (it) {
          UserChatItem(:final seq) => seq,
          AssistantChatItem(:final seq) => seq,
          ToolChatItem(:final seq) => seq ?? it.callSeq,
          NoticeChatItem(:final seq) => seq,
        };
        if (seq != null && seq > through) through = seq;
      }
      final ranges = ref.read(editedRangesProvider.notifier);
      ranges.hideRange(sessionId, item.seq, through);
      final body =
          '${appNote('用户编辑了上面一条消息并原地重发:被替换的原消息及其后的回复已作废,忽略那段,以这条编辑版为准继续。')}\n${edited.trim()}';
      final ok = await resend(body);
      if (!ok) {
        ranges.removeRange(sessionId, item.seq, through);
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('编辑没有发出去，原消息已恢复。')));
        }
      }
    } finally {
      _editing = false;
    }
  }

  Widget _reply(AssistantChatItem item, {required bool showActions, TurnTrace? footnote}) {
    final stamp = replyStampOf(item);
    return _AgentReplyScope(
      sessionId: widget.sessionId,
      messageId: item.id,
      backend: widget.backend,
      builder: (fenceKey) => AssistantMessage(
        key: fenceKey.isEmpty ? null : ValueKey('agent-reply|${item.id}|$fenceKey'),
        // A reply that has not begun ([_shown]): mounted with nothing to
        // show, so it reveals its first words, and no dots in between.
        item: item.streaming && item.text.trim().isEmpty && item.reasoning.trim().isEmpty
            ? AssistantChatItem(id: item.id, rowKey: item.rowKey, text: '', reasoning: '')
            : item,
        showActions: showActions,
        onQuote: widget.readOnly ? null : widget.onQuote,
        onForward: widget.sessionId == null
            ? null
            : (markdown) => _forward(fromAssistant: true, text: markdown),
        onDelete: !_mutable || item.seq == null ? null : () => _deleteMessage(item.seq!),
        deleteRemovesContext: false,
        onSecondLook:
            widget.readOnly ||
                widget.running ||
                !identical(widget.items.whereType<AssistantChatItem>().lastOrNull, item)
            ? null
            : widget.onSecondLook,
        footnote: footnote == null ? null : TurnFootnote(trace: footnote, onTap: widget.onOpenTurn),
        onTap: stamp == null ? null : () => _toggleStamp(item.key),
        stamp: stamp == null ? null : MessageStampLine(id: item.key, open: _stamp, label: stamp),
      ),
    );
  }

  /// The files sent with a message show as cards, not as the paths the agent reads.
  Widget _sent(UserChatItem item, String key, {bool steerWaiting = false}) {
    final peer = parsePeerDelivery(item.requestId, item.text);
    if (peer != null) {
      return PeerMessages(delivery: peer, items: widget.items, attachments: _sentAttachments('u${item.seq}', const []));
    }
    final (:text, :files) = splitUploadedFiles(item.text);
    final shown = withoutAppNotes(text);
    final hasImages = (widget.transcript?.imagesOf('u${item.seq}') ?? const []).isNotEmpty;
    final hasAttachments = hasImages || files.isNotEmpty;
    return NativeMessageScope(
      sessionId: widget.sessionId,
      messageId: item.requestId ?? 'u${item.seq}',
      backend: widget.backend,
      child: UserBubble(
        item: item,
        text: shown,
        attachments: _sentAttachments('u${item.seq}', files),
        statusLabel: steerWaiting ? context.l10n.chatSteerNextStep : null,
        // 带图/带文件的编辑重发带不走附件,不给编辑入口免得丢;
        // 复制/转发(明说转不了)/删除照常。
        onEdit: !_mutable || widget.onEditResend == null || hasAttachments
            ? null
            : () => unawaited(_editPrompt(item, shown)),
        onQuote: widget.readOnly ? null : widget.onQuote,
        onForward: widget.sessionId == null
            ? null
            : () => _forward(fromAssistant: false, text: shown, hasAttachments: hasAttachments),
        onDelete: _mutable ? () => _deleteMessage(item.seq) : null,
        deleteRemovesContext: false,
        onTap: () => _toggleStamp(key),
        stamp: MessageStampLine(id: key, open: _stamp, label: () => formatWhen(item.time), end: true),
      ),
    );
  }

  Widget _row(ChatRow row) {
    final respond = widget.readOnly ? _noRespond : (widget.onRespond ?? _noRespond);
    return switch (row) {
      BranchOriginRow() => const SizedBox.shrink(),
      UserRow(:final item, :final key, :final steerWaiting) => _sent(item, key, steerWaiting: steerWaiting),
      // The same bubble the agent echoes, its pictures from this phone until then.
      PendingRow(:final prompt) => UserBubble(
        text: prompt.text,
        attachments: prompt.attachments.isEmpty ? null : SentAttachments.pending(prompt.attachments),
        pendingLabel: switch (prompt.mode) {
          SendMode.steer => context.l10n.agentSendSteer,
          SendMode.queue => context.l10n.agentQueued,
          _ => context.l10n.chatSending,
        },
      ),
      AssistantRow(:final item, :final showActions, :final footnote) => _withImages(
        _reply(item, showActions: showActions, footnote: footnote),
        item.rowKey ?? item.id,
      ),
      TurnFootnoteRow(:final trace, :final count) => Bleed(
        horizontal: 8,
        child: Align(
          alignment: Alignment.centerLeft,
          child: TurnFootnote(trace: trace, count: count, onTap: widget.onOpenTurn),
        ),
      ),
      ToolCallRow(:final item, :final card) => _withImages(
        ToolRow(
          item: item,
          card: card,
          onRespond: respond,
          onAllowAlways: widget.readOnly || !(item.pendingApproval?.offersAllowAlways ?? false)
              ? null
              : widget.onAllowAlways,
          onAllowForSession: widget.readOnly ? null : widget.onAllowForSession,
          onOpenSubagent: widget.onOpenSubagent,
        ),
        item.key,
      ),
      ToolGroupRow(:final tools, :final live) => ToolGroup(
        tools: tools,
        live: live,
        onRespond: respond,
        onAllowAlways: widget.readOnly ? null : widget.onAllowAlways,
        onAllowForSession: widget.readOnly ? null : widget.onAllowForSession,
        onOpenSubagent: widget.onOpenSubagent,
      ),
      final PeerTalkRow row => PeerTalk(row: row, self: ref.read(agentChatProvider).session?.backendId ?? ''),
      // The list draws the fold itself, with this for the rows inside.
      TurnProcessRow() => const SizedBox.shrink(),
      NoticeRowData(:final item, :final grouped) => NoticeRow(item: item, grouped: grouped),
      ChangeCardRow(:final files) => ChangeCard(files: files, sessionId: widget.sessionId, backend: widget.backend),
      ArtifactCardRow() => const SizedBox.shrink(),
      CommandNoticeRow(:final notice) => CommandRow(notice: notice),
      ApprovalRow(:final request) => ApprovalCard(
        request: request,
        onRespond: respond,
        onAllowAlways: widget.readOnly || !request.offersAllowAlways ? null : widget.onAllowAlways,
        onAllowForSession: widget.readOnly ? null : widget.onAllowForSession,
      ),
      QuestionRow(:final request) => agentQuestionCard(
        request: request,
        onAnswer: widget.onAnswer ?? (_, _) async {},
        onDismiss: widget.onDismissQuestion ?? (_) async {},
      ),
    };
  }
}

/// Provides [NativeMessageScope] around an external-agent reply and refreshes
/// its markdown tree once `message.fences` contributions load or toggle.
class _AgentReplyScope extends ConsumerWidget {
  const _AgentReplyScope({
    required this.sessionId,
    required this.messageId,
    required this.backend,
    required this.builder,
  });

  final String? sessionId;
  final String messageId;
  final String backend;
  final Widget Function(String fenceKey) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fenceKey = ref.watch(nativeBridgeProvider) == null
        ? ''
        : ref.watch(
            nativeMessageFencesProvider(backend)
                .select((fences) => fences.map((f) => '${f.package}/${f.id}').join(',')),
          );
    return NativeMessageScope(sessionId: sessionId, messageId: messageId, backend: backend, child: builder(fenceKey));
  }
}
