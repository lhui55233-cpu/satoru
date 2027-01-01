// The row model between DSH ChatItems and the chat list.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../state/artifacts.dart';
import '../../state/chat_state.dart';
import '../../state/companion_lane.dart'
    show companionReplyPrefix, isCompanionInject, isCompanionInternalText, isCompanionPrompt, parseCompanionInject;
import '../../state/proactive_greetings.dart' show isBuiltInSetupMessage;
import '../../state/turn_failure_text.dart';
import 'tool_view.dart';
import 'turn_summary.dart';

/// 消息列表的一行。由 [deriveRows] 从 transcript 派生。
sealed class ChatRow {
  const ChatRow();

  /// 稳定主键(列表 diff、视口锚定都靠它)。
  String get key;

  /// 用作视口分界锚点的候选:内容不会再被合并 / 替换的行。
  bool get stable => false;
}

final class UserRow extends ChatRow {
  const UserRow(this.item, {this.steerWaiting = false});
  final UserChatItem item;

  /// 插话已被引擎收进正在跑的这一轮,但 AI 还没走到下一步、其后还没有
  /// 新回复或新过程:气泡下留状态小字,不然看着像没人理。AI 接着处理
  /// (其后出现助手/工具/提示)或这一轮结束,标记即消失。
  final bool steerWaiting;

  /// The optimistic bubble's key once echoed: the row keeps its element, so
  /// the bubble eases from "发送中" into place instead of being swapped.
  @override
  String get key => switch (item.requestId) {
    final id? => 'p$id',
    null => item.key,
  };
  @override
  bool get stable => true;
}

/// 本机刚发出、DSH 还没回显的消息。
final class PendingRow extends ChatRow {
  const PendingRow(this.prompt);
  final PendingPrompt prompt;
  @override
  String get key => 'p${prompt.requestId}';
}

/// 分支对话的顶部弱提示:上文已带入上下文、界面不重复显示,点按回原对话。
/// [parentId] 为 null 时只提示、不跳转(旧主机没给父对话)。
final class BranchOriginRow extends ChatRow {
  const BranchOriginRow(this.parentId);
  final String? parentId;
  @override
  String get key => 'branch-origin';
  @override
  bool get stable => true;
}

final class AssistantRow extends ChatRow {
  const AssistantRow(this.item, {this.showActions = false, this.footnote});
  final AssistantChatItem item;

  /// 整个对话最后一条助手正文:下面挂复制键。旧回复的操作走长按菜单。
  final bool showActions;

  /// 这一轮在这里结束:脚注数据留着,操作行右端只挂轨迹入口,
  /// 用时、步数、tokens 在点开的轨迹详情里看。
  final TurnTrace? footnote;
  @override
  String get key => item.key;
  @override
  bool get stable => !item.streaming && item.seq != null;
}

final class ToolCallRow extends ChatRow {
  const ToolCallRow(this.item, {this.card = ToolCardPlacement.inline});
  final ToolChatItem item;

  /// 带原生卡片时卡片画在哪;不带卡片的调用永远是 inline。
  /// 折叠后外露的卡片沿用这次调用的主键:同一个元素从「工具行 + 卡片」
  /// 变成「只有卡片」,不当新内容播入场。
  final ToolCardPlacement card;
  @override
  String get key => item.key;
}

/// 连续 ≥ [toolGroupThreshold] 次工具调用收成一组。
final class ToolGroupRow extends ChatRow {
  const ToolGroupRow(this.tools, {this.live = false});
  final List<ToolChatItem> tools;
  final bool live;
  @override
  String get key => 'g${tools.first.key}';
}

/// 和别的 Agent 的一段来往:连续的几次「问 / 等 / 答」画成一条对话。它是给人看的,
/// 一轮收起后留在外面。
final class PeerTalkRow extends ChatRow {
  const PeerTalkRow(this.tools, {this.earlier = const [], this.live = false});
  final List<ToolChatItem> tools;

  /// What this turn already said to them, in runs before this one: whom it waits
  /// for may have been asked there.
  final List<ToolChatItem> earlier;

  /// The turn runs and this is the last of it.
  final bool live;
  @override
  String get key => 'pt${tools.first.key}';
}

final class NoticeRowData extends ChatRow {
  const NoticeRowData(this.item, {this.grouped = const []});
  final NoticeChatItem item;

  /// Earlier consecutive notices identical to [item] (failures, or
  /// retries of one request), folded into this row for display only
  /// (the transcript and trajectory keep every one). The row shows the
  /// latest wording once; expanding lists each.
  final List<NoticeChatItem> grouped;

  int get count => grouped.length + 1;
  @override
  String get key => grouped.firstOrNull?.key ?? item.key;
  @override
  bool get stable => true;
}

/// The rendered identity of a failure notice: same code and same wording
/// on screen. Null for anything that is not a turn failure.
String? _failureSignature(NoticeChatItem item) {
  if (item.kind != 'error') return null;
  final failure = item.failure;
  final wording = turnFailureText(failure?.code, message: failure?.message, status: failure?.status);
  return '${failure?.code ?? ''}|$wording';
}

/// The rendered identity of a retry notice: same failure, same retry
/// limit. The attempt number itself is the one thing that changes, so
/// it is not part of the identity. Null for anything but a retry.
String? _retrySignature(NoticeChatItem item) {
  if (item.kind != 'retry') return null;
  final limit = RegExp(r'\(\d+(?:/(\d+))?\)').firstMatch(item.text)?.group(1) ?? '';
  final failure = item.failure;
  final cause = failure != null
      ? '${failure.code}|${failure.message}'
      : item.text.replaceFirst(RegExp(r'\(\d+(?:/\d+)?\)'), '()');
  return '$cause|$limit';
}

/// Display-only fold: consecutive identical failures (nothing between
/// them but the next prompt, a turn footnote, or a retry line) become
/// one row carrying the count. A different failure, a reply, or any
/// other content between them keeps them separate.
///
/// Consecutive retries of the same request fold the same way: one row
/// whose attempt count updates in place instead of a line per attempt.
/// The turn's closing notice (the final failure, a stop) supersedes
/// the retry row before it — it is no longer retrying.
///
/// The folded rounds' footnote icons fold with them: a failed round has
/// no reply to hang its footnote on, so each used to leave a lone
/// trajectory icon in a column. They collapse into the latest round's
/// footnote, which carries the count under the one icon.
List<ChatRow> _mergeRepeatedFailures(List<ChatRow> rows) {
  final out = <ChatRow>[];
  // Footnote icons folded away by a merge, waiting for the merged
  // round's own footnote (the next row) to carry their count.
  var foldedFootnotes = 0;
  for (final row in rows) {
    if (row is TurnFootnoteRow && foldedFootnotes > 0) {
      out.add(TurnFootnoteRow(row.trace, count: foldedFootnotes + row.count));
      foldedFootnotes = 0;
      continue;
    }
    foldedFootnotes = 0;
    if (row is NoticeRowData) {
      final retrySignature = _retrySignature(row.item);
      if (retrySignature != null) {
        if (out.lastOrNull case final NoticeRowData previous when _retrySignature(previous.item) == retrySignature) {
          out[out.length - 1] = NoticeRowData(row.item, grouped: [...previous.grouped, previous.item]);
          continue;
        }
      } else if (out.lastOrNull case final NoticeRowData previous when previous.item.kind == 'retry') {
        out.removeLast();
      }
      final signature = _failureSignature(row.item);
      if (signature != null) {
        // Walk back over what may sit between two failed rounds.
        var at = out.length - 1;
        while (at >= 0 &&
            (out[at] is UserRow ||
                out[at] is TurnFootnoteRow ||
                (out[at] is NoticeRowData && (out[at] as NoticeRowData).item.kind == 'retry'))) {
          at--;
        }
        if (at >= 0 && out[at] is NoticeRowData) {
          final previous = out[at] as NoticeRowData;
          if (_failureSignature(previous.item) == signature) {
            out.removeAt(at);
            // The prompts between rounds stay; their footnote icons and
            // retry lines fold into the merged failure.
            for (var i = out.length - 1; i >= at; i--) {
              switch (out[i]) {
                case final TurnFootnoteRow footnote:
                  foldedFootnotes += footnote.count;
                  out.removeAt(i);
                case NoticeRowData(:final item) when item.kind == 'retry':
                  out.removeAt(i);
                default:
                  break;
              }
            }
            out.add(NoticeRowData(row.item, grouped: [...previous.grouped, previous.item]));
            continue;
          }
        }
      }
    }
    out.add(row);
  }
  return out;
}

/// Display-only fold: process rows with nothing a person reads between
/// them (only their own footnote icons and change/artifact cards) are
/// one visual round — an auto-continued or callback turn right after
/// the turn it continues used to leave its own bare「已完成」line, so
/// one prompt showed three. They merge into the first row (its key, so
/// the element and its expanded state stay), counts add up, the detail
/// rows concatenate in order, change cards merge into one, and only
/// the latest footnote icon remains. A user message, a reply, or any
/// other visible row between them keeps them separate: different
/// prompts never merge.
List<ChatRow> _mergeConsecutiveProcessRows(List<ChatRow> rows) {
  final out = <ChatRow>[];
  var i = 0;
  while (i < rows.length) {
    if (rows[i] is! TurnProcessRow) {
      out.add(rows[i++]);
      continue;
    }
    final processes = <TurnProcessRow>[];
    final footnotes = <TurnFootnoteRow>[];
    final cards = <ChangeCardRow>[];
    final artifacts = <ArtifactCardRow>[];
    var j = i;
    scan:
    while (j < rows.length) {
      switch (rows[j]) {
        case final TurnProcessRow row:
          processes.add(row);
        case final TurnFootnoteRow row:
          footnotes.add(row);
        case final ChangeCardRow row:
          cards.add(row);
        case final ArtifactCardRow row:
          artifacts.add(row);
        default:
          break scan;
      }
      j++;
    }
    // Trailing footnote/cards belong to the last process row only when
    // another process row actually merged; a lone row passes through
    // untouched, in its original order.
    if (processes.length == 1) {
      out.addAll(rows.sublist(i, j));
      i = j;
      continue;
    }
    final first = processes.first;
    out.add(
      TurnProcessRow(
        first.trace,
        List.unmodifiable([for (final row in processes) ...row.rows]),
        toolCalls: processes.fold(0, (sum, row) => sum + row.toolCalls),
        messages: processes.fold(0, (sum, row) => sum + row.messages),
        cut: first.cut,
        live: processes.any((row) => row.live),
      ),
    );
    if (footnotes.isNotEmpty) {
      out.add(TurnFootnoteRow(footnotes.last.trace, count: footnotes.fold(0, (sum, row) => sum + row.count)));
    }
    if (cards.isNotEmpty) out.add(_mergeChangeCards(cards));
    out.addAll(artifacts);
    i = j;
  }
  return out;
}

/// Several rounds' change cards as one: same file sums its +/− and
/// edits, diffs concatenate in order.
ChangeCardRow _mergeChangeCards(List<ChangeCardRow> cards) {
  if (cards.length == 1) return cards.single;
  final byPath = <String, FileChange>{};
  for (final card in cards) {
    for (final file in card.files) {
      final seen = byPath[file.path];
      byPath[file.path] = seen == null
          ? file
          : FileChange(
              path: file.path,
              created: seen.created,
              added: seen.added + file.added,
              removed: seen.removed + file.removed,
              lines: [...seen.lines, ...file.lines],
              edits: seen.edits + file.edits,
              hunks: [...seen.hunks, ...file.hunks],
              lastCallId: file.lastCallId ?? seen.lastCallId,
            );
    }
  }
  return ChangeCardRow(byPath.values.toList(), anchor: cards.first.anchor);
}

/// 没挂在任何可见工具行上的审批(asker 没给 callId,或工具行还没出现)。
final class ApprovalRow extends ChatRow {
  const ApprovalRow(this.request);
  final ApprovalRequest request;
  @override
  String get key => 'ap${request.eventId}';
}

final class QuestionRow extends ChatRow {
  const QuestionRow(this.request);
  final UserQuestionRequest request;
  @override
  String get key => 'q${request.eventId}';
}

/// 一轮结束时的改动卡:这一轮改了哪些文件,各自 +/−。
final class ChangeCardRow extends ChatRow {
  const ChangeCardRow(this.files, {required this.anchor});
  final List<FileChange> files;

  /// 这一轮第一个改动工具的 callId(稳定主键)。
  final String anchor;
  @override
  String get key => 'chg$anchor';
}

/// 一轮结束时的产物卡:这一轮交付(`present`)或生成的文件(见
/// `state/artifacts.dart`)。接在改动卡后面,留在整轮折叠外面。
final class ArtifactCardRow extends ChatRow {
  const ArtifactCardRow(this.group);
  final TurnArtifacts group;
  @override
  String get key => 'art${group.endSeq}';
}

/// 一轮的过程:只把思考和工具调用收成一行摘要,助手正文(中间说的
/// 话也算)永远留在外面。点开后 [rows] 长在这一行里面。
/// 还在生成的那一片也收([live]):摘要行露最新一步和步数,不刷屏;
/// 生成完同一行变「已完成」。出错/重试收在里面,摘要行带红点和计数,
/// 点开能定位;等本人授权的调用不收,留在外面。
///
/// 运行中插话把一轮切成几片时,每一片各收一行:插话之前的片 [cut] 是那条
/// 插话的 seq,最后一片(带最终回答和脚注)[cut] 为 null。一片里正文
/// 把过程切成几段时每段一行,[segment] 区分先后。
final class TurnProcessRow extends ChatRow {
  const TurnProcessRow(
    this.trace,
    this.rows, {
    required this.toolCalls,
    required this.messages,
    this.cut,
    this.live = false,
    this.segment = 0,
  });
  final TurnTrace trace;
  final List<ChatRow> rows;

  /// 收进来的工具调用次数。
  final int toolCalls;

  /// 收进来的、有正文的助手消息条数。正文不再收进来,恒为 0,
  /// 留着给合并与摘要文案兼容。
  final int messages;

  /// 这一片还在生成:摘要露最新一步,不写「已完成」。
  final bool live;

  /// 这一片结束在哪条插话(用户消息的 seq);一轮的最后一片为 null。
  final int? cut;

  /// 同一片里被正文切开的第几段过程。
  final int segment;

  /// 最后一片沿用 `tp<轮起点>`(列表的收起动画、展开状态都按它认);
  /// 插话之前的片再带上插话的 seq,各片互不相串;同片后续段再带段号。
  @override
  String get key {
    final base = switch (cut) {
      final seq? => 'tp${trace.startSeq}@$seq',
      null => 'tp${trace.startSeq}',
    };
    return segment == 0 ? base : '$base#$segment';
  }

  @override
  bool get stable => true;
}

/// 结束的一轮没有可挂脚注的回复(出错、被停下、只有工具调用):
/// 脚注单独占一行。
final class TurnFootnoteRow extends ChatRow {
  const TurnFootnoteRow(this.trace, {this.count = 1});
  final TurnTrace trace;

  /// Rounds this one icon stands for: consecutive identical failures
  /// fold their footnotes into the latest round's (see
  /// [_mergeRepeatedFailures]); the count shows under the icon.
  final int count;
  @override
  String get key => 'ft${trace.startSeq}';
  @override
  bool get stable => true;
}

/// 斜杠指令的执行记录(`command/run` + `command/done`,或本机刚发出的)。
final class CommandNoticeRow extends ChatRow {
  const CommandNoticeRow(this.notice);
  final CommandNotice notice;
  @override
  String get key => notice.key;
  @override
  bool get stable => notice.done && notice.seq != null;
}

const toolGroupThreshold = 3;

/// How many times [deriveRows] ran: the streaming guard tests count it.
@visibleForTesting
int debugDeriveRowsCount = 0;

/// 把 transcript 折成列表行:
/// - 按 seq 把内容分到 [turns] 的各轮(`turn/start` 到 `turn/end`);一段
///   (两条用户消息之间)里挤了几轮(自动触发的轮、目标轮次、后台任务回调)
///   就各轮分开收尾;运行中插话把一轮切成几片,插话之前的片也各自收尾;
/// - 连续 ≥ 3 次工具调用合成 [ToolGroupRow];带原生卡片的调用不进组,
///   把连续的调用切开(卡片默认展开,不能藏在组里);
/// - 每一片最后一条助手正文先标记 `showActions`,收尾时只留整个对话
///   最后一条的(还在生成时一条都不留,旧回复操作走长按菜单);
/// - 改了文件的轮,在这一轮内容之后接一张 [ChangeCardRow];有 [artifacts]
///   的轮再接一张 [ArtifactCardRow](按 `turn/end` 对位);
/// - 结束了的轮带回合脚注数据:挂在这一轮最后一条回复上(轨迹入口与
///   长按菜单的「本轮轨迹」都靠它),没有这样的回复时单独一行
///   [TurnFootnoteRow];
/// - [foldTurns] 时,每一片只把思考/工具收进 [TurnProcessRow],还在生成
///   的那一片也收([TurnProcessRow.live],摘要露最新一步):助手正文不论
///   中间还是最终都原地留在外面,正文把过程切成几段就几行摘要(同条
///   正文的思考拆出去折);用户消息不会被收进去;带原生卡片的调用,工具行收进去、
///   卡片本身留在外面(接在过程行后面);等本人授权的调用整行留在外面;
/// - 斜杠指令按 seq 插进它执行时的位置,本机还没落盘的接在末尾;
/// - 同一片已露中断标记/停止提示时,后续 aborted/interrupted 提示省掉
///   (展开过程里不重复;没有标记时停止提示照常保留);
/// - 游离的审批、提问卡、未回显的乐观消息依次接在末尾(等待中由输入条上的
///   胶囊表示,列表里不插三点:它在步骤之间忽隐忽现,整列跟着跳);
///   已被"本对话都允许"自动放行的审批不再单独出卡片;
/// - 真分支对话([isBranch],已确认有父对话证据):复制过来的上文
///   只作模型上下文,界面不渲染——[visibleAfterSeq](fork 边界)及之前的
///   消息/轮/指令/产物全部滤掉,只留分支之后的新对话,顶部一行
///   [BranchOriginRow] 弱提示。边界还没加载到时先只出提示行,加载到再滤。
///   非分支一律不滤、不出提示行,哪怕误传了边界。
List<ChatRow> deriveRows({
  required List<ChatItem> items,
  List<ApprovalRequest> approvals = const [],
  List<UserQuestionRequest> questions = const [],
  List<PendingPrompt> pending = const [],
  bool running = false,
  Set<String> autoAnswered = const {},
  List<CommandNotice> commands = const [],
  List<TurnTrace> turns = const [],
  bool foldTurns = false,
  List<TurnArtifacts> artifacts = const [],
  bool compactTools = false,
  bool cleanChat = false,
  bool isBranch = false,
  String? branchParentId,
  int? visibleAfterSeq,
  Set<int> hiddenSeqs = const {},
  List<(int, int)> hiddenRanges = const [],
  Map<int, String> editedAssistantTexts = const {},
}) {
  debugDeriveRowsCount++;
  // 编辑过的 AI 消息原地换正文(落盘登记表),其余字段不动。
  if (editedAssistantTexts.isNotEmpty) {
    items = [
      for (final item in items)
        if (item is AssistantChatItem && item.seq != null && editedAssistantTexts.containsKey(item.seq))
          AssistantChatItem(
            id: item.id,
            rowKey: item.rowKey,
            seq: item.seq,
            time: item.time,
            text: editedAssistantTexts[item.seq]!,
            reasoning: item.reasoning,
            streaming: item.streaming,
            interrupted: item.interrupted,
            isFinalAnswer: item.isFinalAnswer,
            screenLine: item.screenLine,
            usage: item.usage,
            model: item.model,
          )
        else
          item,
    ];
  }
  // 内置主动消息的设置轮:播种指令以普通用户消息落盘(Host 没有隐藏
  // 通道),整轮都不露——指令、schedule_create 调用、模型的简短确认
  // 一起滤掉,Chat/Work/轨迹入口都看不到。已经露在她设备上的旧设置
  // 消息靠同一识别藏掉。设置消息排队成独立一轮;轮次轨迹在手时只滤
  // 同轮内容,没有轨迹时滤到下一条用户消息为止。
  if (items.any((item) => item is UserChatItem && isBuiltInSetupMessage(item.text))) {
    final kept = <ChatItem>[];
    var hiding = false;
    int? hideUntilSeq;
    for (final item in items) {
      if (item is UserChatItem && isBuiltInSetupMessage(item.text)) {
        hiding = true;
        hideUntilSeq = turns
            .where((t) => t.startSeq <= item.seq && (t.endSeq ?? item.seq) >= item.seq)
            .firstOrNull
            ?.endSeq;
        continue;
      }
      if (hiding) {
        final seq = switch (item) {
          AssistantChatItem(:final seq) => seq,
          ToolChatItem(:final seq) => seq ?? item.callSeq,
          NoticeChatItem(:final seq) => seq,
          UserChatItem() => null,
        };
        // A standalone proactive turn also ends the fallback when history lacks turn/start.
        if (item is! UserChatItem &&
            !(item is AssistantChatItem && item.isProactive) &&
            (hideUntilSeq == null || (seq != null && seq <= hideUntilSeq))) {
          continue;
        }
        hiding = false;
      }
      kept.add(item);
    }
    items = kept;
  }
  // 引擎自己注入给模型的注记(重启续跑、压缩、提醒等,见
  // [engineNoteSources])与陪聊内部文本(提示词、结论注记):上下文与
  // 会话日志里保留,只不在聊天界面渲染,Chat/Work 都一样。转录层落盘
  // 时已藏,这里再按同一判定滤一遍,回放/导出构造的条目也不露。陪聊
  // 提示词落盘时是普通 user 消息,靠标记分类(见 companion_lane);
  // 只认已知合成来源与标记:真人消息(user / sdk-user)与未知来源
  // 一律不藏,助手正文更不碰。
  if (items.any(
    (item) =>
        item is UserChatItem && (engineNoteSources.contains(item.sourceKind) || isCompanionInternalText(item.text)),
  )) {
    // 陪聊注记还原成问答气泡(重启后本地气泡没了也不丢记录);
    // 本地气泡还在时同文注记跳过,免重复。引擎注记照旧隐藏。
    // 一条已显示的本地气泡只抵消随后的一条同文注记，不能吃掉历史问答。
    final unmatched = <String, int>{};
    final expanded = <ChatItem>[];
    for (final item in items) {
      if (item is UserChatItem && item.sourceKind == 'companion-lane') {
        unmatched.update(item.text, (n) => n + 1, ifAbsent: () => 1);
      }
      if (item is UserChatItem && engineNoteSources.contains(item.sourceKind)) continue;
      // 陪聊提示词整条不进消息流(它的回复照常显示);注记走下面的还原。
      if (item is UserChatItem && isCompanionPrompt(item.text)) continue;
      if (item is UserChatItem && isCompanionInject(item.text)) {
        final parsed = parseCompanionInject(item.text);
        if (parsed == null) continue;
        final count = unmatched[parsed.userText] ?? 0;
        if (count > 0) {
          unmatched[parsed.userText] = count - 1;
          continue;
        }
        expanded.add(
          UserChatItem(
            seq: item.seq,
            time: item.time,
            text: parsed.userText,
            images: const [],
            files: const [],
            sourceKind: 'companion-lane',
          ),
        );
        expanded.add(
          AssistantChatItem(
            id: 'companion-restored:${item.seq}',
            text: parsed.reply,
            reasoning: '',
            time: item.time,
            streaming: false,
            seq: item.seq,
          ),
        );
        continue;
      }
      expanded.add(item);
    }
    items = expanded;
  }
  // 本地删掉的消息(引擎历史删不掉单条,见 hidden_messages_state):
  // 派生前滤掉,折叠轮和 Chat 干净列表里都不会再露面。
  if (hiddenSeqs.isNotEmpty || hiddenRanges.isNotEmpty) {
    bool hidden(ChatItem item) {
      final seq = switch (item) {
        UserChatItem(:final seq) => seq,
        AssistantChatItem(:final seq) => seq,
        ToolChatItem(:final seq) => seq ?? item.callSeq,
        NoticeChatItem(:final seq) => seq,
      };
      if (seq == null) return false;
      return hiddenSeqs.contains(seq) || hiddenRanges.any((r) => seq >= r.$1 && seq <= r.$2);
    }

    items = [
      for (final item in items)
        if (!hidden(item)) item,
    ];
    if (hiddenRanges.isNotEmpty) {
      turns = [
        for (final t in turns)
          if (!hiddenRanges.any((r) => t.startSeq >= r.$1 && t.startSeq <= r.$2)) t,
      ];
      commands = [
        for (final c in commands)
          if (c.seq == null || !hiddenRanges.any((r) => c.seq! >= r.$1 && c.seq! <= r.$2)) c,
      ];
    }
  }
  if (visibleAfterSeq case final boundary? when isBranch) {
    bool after(int? seq) => seq == null || seq > boundary;
    items = [
      for (final item in items)
        if (after(switch (item) {
          UserChatItem(:final seq) => seq,
          AssistantChatItem(:final seq) => seq,
          ToolChatItem(:final seq) => seq ?? item.callSeq,
          NoticeChatItem(:final seq) => seq,
        }))
          item,
    ];
    turns = [
      for (final trace in turns)
        if (trace.endSeq == null || trace.endSeq! > boundary) trace,
    ];
    commands = [
      for (final command in commands)
        if (after(command.seq)) command,
    ];
    artifacts = [
      for (final group in artifacts)
        if (group.endSeq > boundary) group,
    ];
  }
  // A character conversation: what it used is folded away, one call or many,
  // and so is every ended turn's process, however it ended.
  final groupAt = compactTools ? 1 : toolGroupThreshold;
  final rows = <ChatRow>[];
  final attached = <String>{};
  var tools = <ToolChatItem>[];
  var nextCommand = 0;

  // 当前这一片(同一轮里,上一个收尾点之后)在 rows 里的起点,还没有内容
  // 时为 null;这一片内容的结束位置;最后一条有正文的助手消息的下标。
  int? pieceStart;
  var pieceEnd = 0;
  int? lastText;
  // 当前这一轮([turns] 里没加载到时为 null)和它的全部工具调用(插话切开
  // 的几片合起来算,改动卡按整轮出)。
  TurnTrace? turn;
  var turnTools = <ToolChatItem>[];
  // 这一轮里已经有内容了(开场白或过程):再来的用户消息是运行中插话,
  // 不是开场。等 AI 下一步的插话 seq 记在这里,其后一有新过程就清掉。
  var turnSawContent = false;
  final waitingSteers = <int>{};
  // 本片已露「响应已中断」标记或一条停止提示:同片再来的 aborted/
  // interrupted 提示是同一件事,不在展开的过程里重复一遍。
  var pieceInterrupted = false;
  var pieceStopNotice = false;

  void flushTools({bool live = false}) {
    if (tools.isEmpty) return;
    pieceStart ??= rows.length;
    // 带原生卡片的调用单独成行,把前后切成几段,每段照旧(≥ 3 次成组)。
    var run = <ToolChatItem>[];
    void flushRun({bool live = false}) {
      if (run.length >= groupAt) {
        rows.add(ToolGroupRow(run, live: live));
      } else {
        for (final tool in run) {
          rows.add(ToolCallRow(tool));
        }
      }
      run = <ToolChatItem>[];
    }

    for (var i = 0; i < tools.length; i++) {
      final tool = tools[i];
      if (isPeerTool(tool)) {
        var end = i + 1;
        while (end < tools.length && isPeerTool(tools[end])) {
          end++;
        }
        final talk = tools.sublist(i, end);
        // Looking who is here, with nobody spoken to, is an ordinary call.
        if (talk.any((tool) => tool.name == 'peers_send' || tool.name == 'peers_wait')) {
          flushRun();
          rows.add(
            PeerTalkRow(
              talk,
              earlier: turnTools.takeWhile((tool) => !identical(tool, talk.first)).where(isPeerTool).toList(),
              live: live && end == tools.length,
            ),
          );
          i = end - 1;
          continue;
        }
      }
      if (hasToolCard(tool)) {
        flushRun();
        rows.add(ToolCallRow(tool));
      } else {
        run.add(tool);
      }
    }
    flushRun(live: live);
    tools = <ToolChatItem>[];
    pieceEnd = rows.length;
  }

  // 每一轮占的 seq:turn/start 到 turn/end;没有 turn/end 的(还在跑,或
  // Host 中途没了)到下一轮开始。[turns] 按起点排好(traceTurns 的顺序)。
  var cursor = 0;
  TurnTrace? turnAt(int seq) {
    if (turns.isEmpty) return null;
    while (cursor + 1 < turns.length && turns[cursor + 1].startSeq <= seq) {
      cursor++;
    }
    while (cursor > 0 && turns[cursor].startSeq > seq) {
      cursor--;
    }
    final trace = turns[cursor];
    if (trace.startSeq > seq) return null;
    if (trace.endSeq case final end? when seq > end) return null;
    return trace;
  }

  // 产物卡:按 turn/end 取。
  var nextArtifacts = 0;
  List<TurnArtifacts> takeArtifacts(int? beforeSeq) {
    final start = nextArtifacts;
    while (nextArtifacts < artifacts.length && (beforeSeq == null || artifacts[nextArtifacts].endSeq < beforeSeq)) {
      nextArtifacts++;
    }
    return artifacts.sublist(start, nextArtifacts);
  }

  /// 收起当前片的过程,保留显式正式答案;没有标记时用 [reply] 回退。
  /// 返回最后一条外露回复的新下标(全收进去时 null)。[cut]:这一片结束在哪条插话。
  /// [live]:这一片还在生成,摘要行露最新一步。
  int? fold(TurnTrace trace, int? reply, {int? cut, bool live = false}) {
    final start = pieceStart!;
    // Prefer explicit final answers: a late subagent result can produce another
    // answer in the same turn. Older hosts/models keep the positional fallback.
    final hasFinalAnswer = rows
        .getRange(start, pieceEnd)
        .whereType<AssistantRow>()
        .any((row) => row.item.isFinalAnswer && row.item.text.trim().isNotEmpty);
    var answer = hasFinalAnswer ? null : reply;
    if (answer != null) {
      for (var i = answer + 1; i < pieceEnd; i++) {
        final row = rows[i];
        if (row is ToolCallRow || row is ToolGroupRow || row is AssistantRow) {
          answer = null;
          break;
        }
      }
    }
    final end = answer ?? pieceEnd;
    // 按原顺序分段:思考/工具/通知攒成过程段,正文与必须露面的行
    // 原地留在外面并切开过程段——正文永远露,只折思考工具。
    final replacement = <ChatRow>[];
    var process = <ChatRow>[];
    var segmentToolCalls = 0;
    var segment = 0;
    var folded = false;
    int? keptAnswer;
    void flushProcess() {
      if (process.isEmpty) return;
      // 只有一段思考(普通问答):思考胶囊本来就是一行,不必再收一层。
      if (segmentToolCalls == 0 && process.length <= 1) {
        replacement.addAll(process);
      } else {
        replacement.add(
          TurnProcessRow(
            trace,
            List.unmodifiable(process),
            toolCalls: segmentToolCalls,
            messages: 0,
            cut: cut,
            live: live,
            segment: segment++,
          ),
        );
        folded = true;
      }
      process = <ChatRow>[];
      segmentToolCalls = 0;
    }

    void keep(ChatRow row) {
      flushProcess();
      replacement.add(row);
    }

    bool waitingApproval(ToolChatItem tool) =>
        tool.pendingApproval != null && !autoAnswered.contains(tool.pendingApproval!.eventId);
    for (var i = start; i < end; i++) {
      switch (rows[i]) {
        case final ToolCallRow row when waitingApproval(row.item):
          // 等本人授权:整行留在外面,收进去等于把授权卡藏了。答完后
          // 下一次派生它就正常收进去。
          keep(row);
        case final ToolGroupRow row when row.tools.any(waitingApproval):
          keep(row);
        case final ToolCallRow row when hasToolCard(row.item):
          // 原生卡片是给人看的:工具行收进去,卡片留在外面。
          segmentToolCalls++;
          process.add(ToolCallRow(row.item, card: ToolCardPlacement.rowOnly));
          keep(ToolCallRow(row.item, card: ToolCardPlacement.cardOnly));
        case final ToolCallRow row:
          segmentToolCalls++;
          process.add(row);
        case final ToolGroupRow row:
          segmentToolCalls += row.tools.length;
          process.add(row);
        case final AssistantRow row when row.item.text.trim().isNotEmpty:
          // 正文永远露:中间说的话(工单/阶段汇报)也是正文,不因不是
          // 最终回答就收进过程;同条的思考拆出去折。
          var item = row.item;
          if (item.reasoning.trim().isNotEmpty) {
            final (thinking, text) = _splitReasoning(item);
            process.add(AssistantRow(thinking));
            item = text;
          }
          flushProcess();
          if (item.isFinalAnswer) keptAnswer = replacement.length;
          replacement.add(AssistantRow(item));
        case final AssistantRow row:
          // 纯思考(无正文)才进过程段。
          process.add(row);
        case final NoticeRowData row:
          process.add(row);
        case final row:
          keep(row);
      }
    }
    var answerRow = answer == null ? null : rows[answer] as AssistantRow;
    if (answerRow != null && answerRow.item.reasoning.trim().isNotEmpty) {
      final (thinking, text) = _splitReasoning(answerRow.item);
      process.add(AssistantRow(thinking));
      answerRow = AssistantRow(text);
    }
    flushProcess();
    int? answerIndex;
    if (answerRow != null) {
      answerIndex = replacement.length;
      replacement.add(answerRow);
    }
    // 没有可收的过程(全是正文/等授权外露行):原样不动。
    if (!folded) return reply;
    final removed = (answer == null ? end : answer + 1) - start;
    rows.replaceRange(start, start + removed, replacement);
    pieceEnd += replacement.length - removed;
    if (answerIndex != null) return start + answerIndex;
    return keptAnswer == null ? null : start + keptAnswer;
  }

  /// 历史窗口切掉 `turn/start` 时这一片没有轨迹:折叠是界面行为,不该
  /// 因此整片摊开。用片内第一条内容的 seq 合成仅供折叠标识的轨迹
  /// (负轮号不冒充真实轮次,脚注仍只挂真实轨迹)。
  TurnTrace untracedPiece() {
    var startSeq = 0;
    for (var i = pieceStart!; i < pieceEnd; i++) {
      final seq = switch (rows[i]) {
        AssistantRow(:final item) => item.seq,
        ToolCallRow(:final item) => item.seq ?? item.callSeq,
        ToolGroupRow(:final tools) => tools.first.seq ?? tools.first.callSeq,
        NoticeRowData(:final item) => item.seq,
        _ => null,
      };
      if (seq != null) {
        startSeq = seq;
        break;
      }
    }
    return TurnTrace(
      turn: -startSeq - 1,
      startSeq: startSeq,
      start: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      spans: const [],
    );
  }

  /// 收尾当前这一片。[cut] 为 null:这一轮到这里结束(不知道属于哪一轮的
  /// 内容也按结束算),挂脚注、接改动卡和 [artifactsBefore] 之前结束的轮的
  /// 产物卡(null = 剩下的全部);否则是插话 [cut] 把这一轮切开的地方,
  /// 只收这一片的过程。
  void close({int? cut, int? artifactsBefore}) {
    flushTools();
    final last = cut == null;
    final trace = turn;
    final done = trace != null && !trace.running && trace.endSeq != null ? trace : null;
    var index = lastText;
    if (foldTurns && pieceStart != null) {
      if (done != null && (compactTools || (done.endReason?.isCompleted ?? false))) {
        index = fold(done, index, cut: cut);
      } else if (trace != null && done == null && trace.running && running) {
        // 插话切开的、还在跑的这一轮的前一片:同样收成一行,不等整轮结束。
        index = fold(trace, index, cut: cut);
      } else if (trace == null) {
        index = fold(untracedPiece(), index, cut: cut);
      }
    }
    final footnote = last ? done : null;
    if (index != null) {
      final row = rows[index] as AssistantRow;
      rows[index] = AssistantRow(row.item, showActions: true, footnote: footnote);
    } else if (footnote != null && rows.isNotEmpty) {
      rows.insert(pieceEnd, TurnFootnoteRow(footnote));
      pieceEnd++;
    }
    lastText = null;
    pieceStart = null;
    pieceInterrupted = false;
    pieceStopNotice = false;
    if (!last) return;
    if (turnTools.isNotEmpty) {
      final files = fileChangesOf(turnTools);
      if (files.isNotEmpty) {
        final anchor = turnTools.firstWhere((t) => toolKindOf(t) == ToolKind.edit).callId;
        rows.insert(pieceEnd, ChangeCardRow(files, anchor: anchor));
      }
    }
    final groups = takeArtifacts(artifactsBefore);
    if (groups.isNotEmpty && rows.isNotEmpty) {
      var at = pieceEnd;
      if (at < rows.length && rows[at] is ChangeCardRow) at++;
      for (final group in groups) {
        rows.insert(at++, ArtifactCardRow(group));
      }
    }
    turnTools = <ToolChatItem>[];
    pieceEnd = rows.length;
  }

  /// 指令行:落盘的按 seq 插在 [beforeSeq] 之前,null = 剩下的全部。
  void emitCommands(int? beforeSeq) {
    var flushed = false;
    while (nextCommand < commands.length) {
      final command = commands[nextCommand];
      final seq = command.seq;
      if (beforeSeq != null && (seq == null || seq >= beforeSeq)) break;
      if (!flushed) {
        flushTools();
        flushed = true;
      }
      rows.add(CommandNoticeRow(command));
      nextCommand++;
    }
  }

  int? seqOf(ChatItem item) => switch (item) {
    UserChatItem(:final seq) => seq,
    AssistantChatItem(:final seq) => seq,
    ToolChatItem(:final seq) => seq,
    NoticeChatItem(:final seq) => seq,
  };

  final replies = <String, AssistantChatItem>{};
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    if (item is AssistantChatItem && item.id.startsWith(companionReplyPrefix)) {
      replies[item.id.substring(companionReplyPrefix.length)] = item;
      continue;
    }
    // 陪聊气泡:本地合并的即时问答,不属于主回合——不切轮、不进折叠,
    // 原样成行排在它发送的位置,后台过程照常在它前后展开/收起。
    if (item is UserChatItem && item.sourceKind == 'companion-lane') {
      flushTools();
      rows.add(UserRow(item));
      pieceEnd = rows.length;
      continue;
    }
    if (item is AssistantChatItem &&
        (item.id.startsWith('companion-lane:') || item.id.startsWith('companion-restored:'))) {
      flushTools();
      rows.add(AssistantRow(item));
      pieceEnd = rows.length;
      continue;
    }
    // 没有 seq 的(还在流式输出的草稿)跟着前面的内容走。
    if (seqOf(item) case final seq?) {
      final owner = turnAt(seq);
      if (!identical(owner, turn)) {
        // 换了一轮:上一轮(或不知道属于哪一轮的内容)到此为止。
        close(artifactsBefore: (turn?.endSeq ?? seq - 1) + 1);
        turn = owner;
        turnSawContent = false;
        waitingSteers.clear();
      }
      emitCommands(seq);
    }
    switch (item) {
      case ToolChatItem():
        // AI 已接着处理:等着的插话被读到了。
        waitingSteers.clear();
        turnSawContent = true;
        if (item.pendingApproval case final request?) {
          attached.add(request.eventId);
        }
        tools.add(item);
        turnTools.add(item);
      case UserChatItem():
        // 同一轮里的用户消息是运行中插话:插话之前的那一片单独收尾。
        // 不知道属于哪一轮时,一条用户消息就是一轮的分界。这一轮已有
        // 内容(开场白/过程)时这条才是插话;轮还在跑就先记着等下一步。
        if (turn != null && turnSawContent && turn.running) waitingSteers.add(item.seq);
        turnSawContent = true;
        close(cut: turn == null ? null : item.seq, artifactsBefore: item.seq);
        rows.add(UserRow(item));
        pieceEnd = rows.length;
      case AssistantChatItem():
        waitingSteers.clear();
        turnSawContent = true;
        if (item.interrupted) pieceInterrupted = true;
        flushTools();
        pieceStart ??= rows.length;
        rows.add(AssistantRow(item));
        if (item.text.trim().isNotEmpty) lastText = rows.length - 1;
      case NoticeChatItem():
        waitingSteers.clear();
        turnSawContent = true;
        flushTools();
        if ((item.kind == 'aborted' || item.kind == 'interrupted') && (pieceInterrupted || pieceStopNotice)) {
          break;
        }
        if (item.kind == 'aborted' || item.kind == 'interrupted') pieceStopNotice = true;
        pieceStart ??= rows.length;
        rows.add(NoticeRowData(item));
    }
    if (item is AssistantChatItem || item is NoticeChatItem) {
      pieceEnd = rows.length;
    }
  }
  if (running) {
    flushTools(live: true);
    // 还在生成的那一片也收成一行:思考行与命令组交替刷屏就是没收它。
    // 正在流的正文是这一片的回答,留在外面;等授权的行 fold 里也留外面。
    if (foldTurns && pieceStart != null && (turn == null || turn.running)) {
      fold(turn ?? untracedPiece(), lastText, live: true);
    }
  } else {
    close();
  }
  emitCommands(null);

  final orphans = [
    for (final request in approvals)
      if (!attached.contains(request.eventId) && !autoAnswered.contains(request.eventId)) ApprovalRow(request),
  ];

  rows.addAll(orphans);
  for (final question in questions) {
    rows.add(QuestionRow(question));
  }
  for (final prompt in pending) {
    // DSH's own context for the model is nobody's message (the controller
    // leaves it out already). The built-in setup request and the companion
    // lane's internal texts are nobody's either.
    if (prompt.isEngineNote || isBuiltInSetupMessage(prompt.text) || isCompanionInternalText(prompt.text)) continue;
    rows.add(PendingRow(prompt));
  }
  _onlyLastReplyActions(rows);
  // 还在等 AI 下一步的插话:行上标出来。没在生成(轮已停/主机没了)不标,
  // 不留一个永远等不到的状态。
  if (running && waitingSteers.isNotEmpty) {
    for (var i = 0; i < rows.length; i++) {
      if (rows[i] case final UserRow row when waitingSteers.contains(row.item.seq)) {
        rows[i] = UserRow(row.item, steerWaiting: true);
      }
    }
  }
  // 连发/接着聊之后,中间的「已停止」只是上一轮的收尾标记,不再占一行;
  // 正文末尾的「已中断」标识同理删掉。停在最后(后面没新话)照常显示,
  // 停止功能与记录都不动。
  bool hasLaterMessage(int i) => rows.skip(i + 1).any((r) => r is UserRow || r is AssistantRow || r is PendingRow);
  final settled = <ChatRow>[];
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    if (row is NoticeRowData && (row.item.kind == 'aborted' || row.item.kind == 'interrupted') && hasLaterMessage(i)) {
      continue;
    }
    if (row is AssistantRow && row.item.interrupted && hasLaterMessage(i)) {
      final item = row.item;
      settled.add(
        AssistantRow(
          AssistantChatItem(
            id: item.id,
            rowKey: item.rowKey,
            seq: item.seq,
            time: item.time,
            text: item.text,
            reasoning: item.reasoning,
            streaming: item.streaming,
            isFinalAnswer: item.isFinalAnswer,
            screenLine: item.screenLine,
            usage: item.usage,
            model: item.model,
          ),
          showActions: row.showActions,
          footnote: row.footnote,
        ),
      );
    } else {
      settled.add(row);
    }
  }
  // 先完成主回合折叠和脚注，再按 requestId 把回复贴到对应插话。
  // 同一通知从 inbox 过渡到日志只渲染一次，撤回或隐藏后不留孤儿回复。
  if (replies.isNotEmpty) {
    for (var i = settled.length - 1; i >= 0; i--) {
      final id = switch (settled[i]) {
        UserRow(:final item) => item.requestId,
        PendingRow(:final prompt) when !prompt.failed && !prompt.queued => prompt.requestId,
        _ => null,
      };
      final reply = replies.remove(id);
      if (reply != null) {
        if (settled[i] case UserRow(:final item)) settled[i] = UserRow(item);
        settled.insert(i + 1, AssistantRow(reply));
      }
    }
  }
  final merged = _mergeConsecutiveProcessRows(_mergeRepeatedFailures(settled));
  final visible = cleanChat ? cleanChatRows(merged) : merged;
  if (!isBranch) return visible;
  return [BranchOriginRow(branchParentId), ...visible];
}

/// 操作行只留整个对话最后一条助手正文:每一轮收尾时都标过,这里把旧的
/// 摘掉(脚注数据留着,长按菜单进轨迹)。最后一条还在生成(没标上)时
/// 一条都不显示,不让上一轮的操作行赖着。
void _onlyLastReplyActions(List<ChatRow> rows) {
  var last = -1;
  for (var i = rows.length - 1; i >= 0; i--) {
    final row = rows[i];
    if (row is AssistantRow && row.item.text.trim().isNotEmpty) {
      last = i;
      break;
    }
  }
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    if (row is AssistantRow && row.showActions && i != last) {
      rows[i] = AssistantRow(row.item, footnote: row.footnote);
    }
  }
}

/// 回答自己的思考收进过程行:拆成只有思考的一条和只有正文的一条。
(AssistantChatItem, AssistantChatItem) _splitReasoning(AssistantChatItem item) => (
  AssistantChatItem(
    id: '${item.id}#r',
    rowKey: '${item.key}#r',
    seq: item.seq,
    time: item.time,
    text: '',
    reasoning: item.reasoning,
    model: item.model,
  ),
  AssistantChatItem(
    id: item.id,
    rowKey: item.rowKey,
    seq: item.seq,
    time: item.time,
    text: item.text,
    reasoning: '',
    interrupted: item.interrupted,
    usage: item.usage,
    model: item.model,
    isFinalAnswer: item.isFinalAnswer,
  ),
);

/// Chat 模式的干净列表:只留消息本身(用户/助手气泡、待发、交付的产物卡)
/// 和必须本人处理的审批/提问、失败一句人话。工具/命令/过程摘要、改动卡、
/// 轨迹脚注、插话状态小字全不露;Work 模式不走这里,照常全露。
/// 折叠轮([TurnProcessRow])不能整行丢:轮中间说的话、出错轮的失败提示
/// 都收在里面,整行丢等于回复没了——展开后按同一规则滤。
List<ChatRow> cleanChatRows(List<ChatRow> rows) => [
  for (final row in rows)
    ...switch (row) {
      UserRow(:final item) => [UserRow(item)],
      PendingRow() || ApprovalRow() || QuestionRow() || ArtifactCardRow() => [row],
      // Chat 不带 Work 操作行标记:只落回低调小三点(长按菜单照常)。
      AssistantRow(:final item) when item.text.trim().isNotEmpty => [AssistantRow(item)],
      NoticeRowData(:final item) when item.kind == 'error' => [row],
      TurnProcessRow(:final rows) => cleanChatRows(rows),
      _ => const <ChatRow>[],
    },
];
