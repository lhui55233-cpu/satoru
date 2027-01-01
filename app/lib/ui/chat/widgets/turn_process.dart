// The whole-turn fold (DSH Web's foldCompletedTurns, dsh-TUI's settled groups)
// for the native chat list.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../chat_rows.dart';
import '../turn_summary.dart';
import 'stream_row.dart';
import 'thinking_pill.dart' show thinkingPreview;
import 'tool_images.dart';

/// 一轮结束后收起的过程:一行安静的摘要,点开在下面按原样列出思考、
/// 工具调用和中间消息,左边一道细线表示"属于这一轮"([StreamThread])。
///
/// ```
/// ✓ 已完成 · 7 次工具调用 · 1 条消息  ⌄
/// │ ⚛ 思考 · 先看 pubspec…
/// │ ▣ 读取 · lib/main.dart
/// ```
///
/// 用时不写在这里:回答下面的回合脚注已经有了。
///
/// 打开会话时已有的行在列表里是"往上长"的(见 ChatList 的两段 sliver),
/// 直接展开会把摘要行顶上去。这里自己驱动展开动画,每一帧在布局之前把
/// 滚动位置补回长出来的高度:摘要行不动,内容向下展开。上面的内容不够
/// 一屏时滚到顶就停(不留空白),摘要行只上移到顶上内容允许的位置。
class TurnProcess extends StatefulWidget {
  const TurnProcess({
    super.key,
    required this.row,
    required this.buildRow,
    required this.gapBefore,
    this.settle = false,
  });

  final TurnProcessRow row;

  /// 这一轮刚在眼前结束:先按展开的样子出现,再收成摘要。
  final bool settle;

  /// 展开后每一行怎么画(就是列表自己的行)。
  final Widget Function(ChatRow row) buildRow;

  /// 行与行之间的间距(列表的规则)。
  final double Function(ChatRow row, ChatRow? previous) gapBefore;

  @override
  State<TurnProcess> createState() => _TurnProcessState();
}

/// 摘要:`已完成 · 执行 3 条命令 · 2 条消息`;只有几段思考时 `已完成 · 3 段思考`。
/// 还在生成:`思考并执行了 12 步 · 执行 2 条命令`(步数 + 最新一步)。
/// 出错/重试不被折没:摘要带计数,行上另有红点(见 [turnProcessFailures])。
String turnProcessLabel(TurnProcessRow row) {
  final thoughts = row.rows.whereType<AssistantRow>().where((r) => r.item.reasoning.trim().isNotEmpty).length;
  // 只说做了什么(执行 1 条命令 · 读了 8 个文件),不说调用了工具。
  final summary = summarizeTools(_toolsInRows(row.rows));
  final notices = row.rows.whereType<NoticeRowData>();
  final errors = notices.where((r) => r.item.kind == 'error').length;
  final retries = notices.where((r) => r.item.kind == 'retry').fold(0, (sum, r) => sum + r.count);
  final tail = [
    if (summary.failed > 0) '${summary.failed} 处没成',
    if (errors > 0) appL10n.chatErrTurn,
    if (retries > 0) appL10n.chatTurnRetries(retries),
  ];
  if (row.live) {
    final steps = thoughts + row.toolCalls + row.messages;
    return [
      // Muse 形态:先说清现在在干什么,再给步数/最新一步,一行折叠可展开。
      _livePhase(row.rows),
      if (steps > 0) '$steps 步',
      ?_latestStep(row.rows),
      ...tail,
    ].join(' · ');
  }
  return [
    appL10n.commonCompleted,
    if (row.toolCalls > 0) summary.label,
    ...tail,
    if (row.messages > 0) appL10n.chatTurnMessages(row.messages),
    if (row.toolCalls == 0 && row.messages == 0 && thoughts > 0) appL10n.chatTurnThoughts(thoughts),
  ].join(' · ');
}

/// 折起来的过程里有几处失败(工具真失败 + 出错提示):大于 0 时摘要行
/// 标红点,不点开也知道这一轮出过事。
int turnProcessFailures(TurnProcessRow row) =>
    summarizeTools(_toolsInRows(row.rows)).failed +
    row.rows.whereType<NoticeRowData>().where((r) => r.item.kind == 'error').length;

/// Live phase, Muse-shaped: 正在思考 / 正在用工具 / 正在生成.
/// Latest relevant row decides; streaming assistant text is generating,
/// a running tool is tool use, and 正在思考 only when reasoning is
/// actually on record — no reasoning (e.g. 不思考档) must not claim it.
String _livePhase(List<ChatRow> rows) {
  for (final row in rows.reversed) {
    switch (row) {
      case AssistantRow(:final item) when item.text.trim().isNotEmpty:
        return '正在生成';
      case ToolCallRow(:final item) when item.status == ToolStatus.running || item.status == ToolStatus.streaming:
        return '正在用工具';
      case ToolGroupRow(:final tools)
          when tools.any((t) => t.status == ToolStatus.running || t.status == ToolStatus.streaming):
        return '正在用工具';
      case AssistantRow(:final item) when item.reasoning.trim().isNotEmpty:
        return '正在思考';
      default:
        continue;
    }
  }
  return '正在生成';
}

/// 生成中摘要露的最新一步:当前思考首行 / 正在执行的命令组 / 最新提示。
/// 思考与正文首行走 [thinkingPreview] 打码,和思考行同一规则。
String? _latestStep(List<ChatRow> rows) {
  for (final row in rows.reversed) {
    switch (row) {
      case AssistantRow(:final item) when item.reasoning.trim().isNotEmpty:
        return '${appL10n.chatThinking} · ${thinkingPreview(item.reasoning)}';
      case AssistantRow(:final item) when item.text.trim().isNotEmpty:
        return thinkingPreview(item.text);
      case ToolCallRow(:final item):
        return summarizeTools([item]).label;
      case ToolGroupRow(:final tools):
        return summarizeTools(tools).label;
      case NoticeRowData(:final item) when item.kind == 'error':
        return appL10n.chatErrTurn;
      case NoticeRowData(:final item):
        return thinkingPreview(item.text);
      default:
        continue;
    }
  }
  return null;
}

Iterable<ToolChatItem> _toolsInRows(List<ChatRow> rows) sync* {
  for (final row in rows) {
    switch (row) {
      case ToolCallRow(:final item):
        yield item;
      case ToolGroupRow(:final tools):
        yield* tools;
      default:
        break;
    }
  }
}

class _TurnProcessState extends State<TurnProcess> with SingleTickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(vsync: this, duration: AppMotion.collapse)
    ..addListener(_holdHeader)
    ..addStatusListener((status) {
      // 收完了:把内容从树上拿掉。
      if (status == AnimationStatus.dismissed && mounted) setState(() {});
    });
  late final CurvedAnimation _factor = CurvedAnimation(parent: _reveal, curve: AppMotion.collapseCurve);
  late final Animation<double> _summaryFactor = ReverseAnimation(_factor);

  // 展开时先让出空间再淡入,收起时先淡出再收高度(同 ExpandReveal)。
  late final CurvedAnimation _fade = CurvedAnimation(
    parent: _reveal,
    curve: const Interval(0.3, 1, curve: Curves.easeOut),
  );
  final _body = GlobalKey();

  /// 已经补进滚动位置的高度(内容在动画途中还可能变高,按高度记账)。
  double _held = 0;

  /// Automatic completion follows ChatList's content boundary, without the
  /// title compensation used when the person manually expands the process.
  late bool _settling = widget.settle;

  bool get _open => _reveal.status == AnimationStatus.forward || _reveal.status == AnimationStatus.completed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reveal.duration = AppMotion.of(context, _settling ? AppMotion.standard : AppMotion.collapse);
    if (!_settling || !_reveal.isDismissed) return;
    if (_reveal.duration == Duration.zero) {
      _settling = false;
      return;
    }
    // Match the reply action row's reveal: the old process shrinks while
    // its summary and the actions grow by the same progress. Start in this
    // frame, too; a post-frame start would leave the actions one frame ahead.
    _factor.reverseCurve = AppMotion.std.flipped;
    _reveal.value = 1;
    _reveal.reverse().whenCompleteOrCancel(() {
      if (!mounted) return;
      _settling = false;
      _factor.reverseCurve = null;
      _reveal.duration = AppMotion.of(context, AppMotion.collapse);
    });
  }

  @override
  void dispose() {
    _fade.dispose();
    _factor.dispose();
    _reveal.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_open) {
      _reveal.reverse();
    } else {
      _reveal.forward();
    }
    setState(() {});
  }

  /// 动画的每一帧(布局之前):在往上长的那段里,把长出来的高度从滚动
  /// 位置里扣掉。内容高度要等第一次布局后才知道,那之前先记着,帧后再补。
  void _holdHeader() {
    if (!mounted || _settling) return;
    final box = _body.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      if (_factor.value > 0) {
        SchedulerBinding.instance.addPostFrameCallback((_) => _holdHeader());
      }
      return;
    }
    final shown = _factor.value * box.size.height;
    final delta = shown - _held;
    if (delta.abs() < 0.01) return;
    _held = shown;
    final sliver = context.findAncestorRenderObjectOfType<RenderSliver>();
    if (sliver == null || sliver.constraints.growthDirection != GrowthDirection.reverse) {
      return;
    }
    final position = Scrollable.maybeOf(context)?.position;
    if (position == null || !position.hasPixels) return;
    position.jumpTo(position.pixels - delta);
  }

  @override
  Widget build(BuildContext context) {
    final label = turnProcessLabel(widget.row);
    final rows = widget.row.rows;
    final open = _open;
    final stripImages = open ? const <ToolImageRef>[] : collectToolImageRefs(_toolsInRows(rows));

    final header = StreamRowFrame(
      onTap: _toggle,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              expanded: open,
              label: label,
              excludeSemantics: true,
              onTap: _toggle,
              child: Row(
                children: [
                  StreamLead(
                    child: Icon(
                      widget.row.live ? AppIcons.running : AppIcons.completed,
                      size: 18,
                      color: DshColors.of(context).textTertiary,
                    ),
                  ),
                  const SizedBox(width: StreamRow.gap),
                  Expanded(
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: StreamRow.label(context)),
                  ),
                ],
              ),
            ),
          ),
          if (turnProcessFailures(widget.row) > 0) ...[
            const SizedBox(width: 8),
            // 失败收在里面:红点露在摘要行上,点开定位。
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: Theme.of(context).colorScheme.error, shape: BoxShape.circle),
            ),
          ],
          if (stripImages.isNotEmpty) ...[const SizedBox(width: 8), ToolImageStrip(images: stripImages)],
          const SizedBox(width: 4),
          ExcludeSemantics(child: StreamChevron(open: open)),
        ],
      ),
    );

    Widget body() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < rows.length; i++)
          Padding(
            key: ValueKey(rows[i].key),
            padding: EdgeInsets.only(top: i == 0 ? 0 : widget.gapBefore(rows[i], rows[i - 1])),
            child: widget.buildRow(rows[i]),
          ),
      ],
    );
    if (_settling) {
      // Keep the running rows' width and spacing until they disappear. Adding
      // the expanded thread's indent/padding would change their height at t=0.
      // The emerging summary becomes interactive when this brief handoff ends.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizeTransition(
            sizeFactor: _summaryFactor,
            alignment: AlignmentDirectional.topCenter,
            child: FadeTransition(
              opacity: _summaryFactor,
              child: IgnorePointer(child: header),
            ),
          ),
          SizeTransition(
            sizeFactor: _factor,
            alignment: AlignmentDirectional.topCenter,
            child: FadeTransition(
              opacity: _fade,
              child: KeyedSubtree(key: _body, child: body()),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        header,
        if (_reveal.status != AnimationStatus.dismissed)
          SizeTransition(
            sizeFactor: _factor,
            alignment: AlignmentDirectional.topCenter,
            child: FadeTransition(
              opacity: _fade,
              child: Padding(
                key: _body,
                padding: const EdgeInsets.only(top: 4, bottom: 4),
                child: StreamThread(child: body()),
              ),
            ),
          ),
      ],
    );
  }
}
