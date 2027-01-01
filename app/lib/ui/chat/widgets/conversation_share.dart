// 旁聊分享到主对话:顶部「更多」里选整段或几条,发进主对话成一张
// 卡片(点开看全文),主对话 AI 收到全文接着聊,不用复制粘贴。
//
// 与已有入口不重叠:单条消息长按「转发」(message_forward.dart)选任意
// 目标对话;这里是整段/多条、目标固定主对话、卡片形态。发送走同一条
// session/prompt 管线(verbatim),必然触发主对话回复,弹层里明说。

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/app_notes.dart' show withoutAppNotes;
import '../../../state/chat_state.dart';
import '../../../state/main_session_state.dart';
import '../../../state/sessions_state.dart';
import '../../common/app_sheet.dart';
import '../../theme/app_icons.dart';
import '../../theme/motion.dart';

/// 分享进主对话的正文首行标记:卡片渲染与 AI 都认它。
const sharedConversationMark = '【分享的对话】';

class SharedMessage {
  const SharedMessage({required this.fromAssistant, required this.text});
  final bool fromAssistant;
  final String text;
}

/// 可分享的消息:她与 AI 的正文(去应用备注),工具/通知/思考不进。
/// 图片文件本体不随分享,正文里留占位明说,不假装带了。
List<SharedMessage> shareableMessages(List<ChatItem> items) {
  final out = <SharedMessage>[];
  for (final item in items) {
    switch (item) {
      case UserChatItem():
        if (item.sourceKind != 'user' && item.sourceKind != 'sdk-user') continue;
        var text = withoutAppNotes(item.text).trim();
        final extras = [
          if (item.images.isNotEmpty) '[${item.images.length} 张图片，未随分享]',
          if (item.files.isNotEmpty) '[${item.files.length} 个文件，未随分享]',
        ];
        if (extras.isNotEmpty) text = [if (text.isNotEmpty) text, ...extras].join('\n');
        if (text.isNotEmpty) out.add(SharedMessage(fromAssistant: false, text: text));
      case AssistantChatItem():
        if (!item.streaming && item.text.trim().isNotEmpty) {
          out.add(SharedMessage(fromAssistant: true, text: item.text.trim()));
        }
      default:
        break;
    }
  }
  return out;
}

String sharedConversationText({required String title, required List<SharedMessage> messages}) {
  final name = title.trim().isEmpty ? '未命名对话' : title.trim();
  final body = [for (final m in messages) '${m.fromAssistant ? 'AI' : '我'}：${m.text}'].join('\n\n');
  return '$sharedConversationMark「$name」共 ${messages.length} 条\n'
      '下面是我从旁聊分享过来的对话，请读完接着聊。\n\n$body';
}

/// 解析分享卡片;不是分享消息返回 null。
({String title, int count, String body})? parseSharedConversation(String text) {
  if (!text.startsWith(sharedConversationMark)) return null;
  final lines = text.split('\n');
  final head = RegExp(r'^【分享的对话】「(.*)」共 (\d+) 条$').firstMatch(lines.first.trim());
  if (head == null) return null;
  // 正文在空行之后;首行与说明行不进卡片全文。
  final blank = lines.indexWhere((l) => l.trim().isEmpty);
  final body = blank < 0 ? '' : lines.skip(blank + 1).join('\n').trim();
  if (body.isEmpty) return null;
  return (title: head.group(1)!, count: int.parse(head.group(2)!), body: body);
}

/// 主对话里的分享卡片:标题+条数+首句预览,点开看全文。
class SharedConversationCard extends StatefulWidget {
  const SharedConversationCard({super.key, required this.title, required this.count, required this.body});
  final String title;
  final int count;
  final String body;

  @override
  State<SharedConversationCard> createState() => _SharedConversationCardState();
}

class _SharedConversationCardState extends State<SharedConversationCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = widget.body.replaceAll(RegExp(r'\s+'), ' ');
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.82),
          child: Material(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(AppIcons.chat, size: 16, color: theme.colorScheme.primary),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '分享的对话 · ${widget.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(_open ? AppIcons.expand : AppIcons.disclosure, size: 16),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '共 ${widget.count} 条 · ${_open ? '点按收起' : '点开看全文'}',
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 6),
                    if (_open)
                      SelectableText(widget.body, style: theme.textTheme.bodyMedium)
                    else
                      Text(preview, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 打开分享弹层:[sessionId] 是当前旁聊,[title] 其标题。
Future<void> showShareToMainSheet(BuildContext context, {required String sessionId, required String title}) {
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (_) => _ShareSheet(sessionId: sessionId, title: title),
  );
}

class _ShareSheet extends ConsumerStatefulWidget {
  const _ShareSheet({required this.sessionId, required this.title});
  final String sessionId;
  final String title;

  @override
  ConsumerState<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends ConsumerState<_ShareSheet> {
  final _picked = <int>{};
  bool _sending = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mainId = ref.watch(mainSessionProvider);
    final messages = shareableMessages(ref.watch(chatProvider(widget.sessionId)).items);
    final allPicked = messages.isNotEmpty && _picked.length == messages.length;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
              child: Text('分享到主对话', style: theme.textTheme.titleMedium),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
              child: Text(
                mainId == null
                    ? '还没设主对话：在抽屉里长按一个对话，选「设为主对话」。'
                    : mainId == widget.sessionId
                    ? '这就是主对话，不用分享给自己。'
                    : '选整段或几条，分享后主对话里是一张卡片，点开看全文，AI 读完接着聊。',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                child: Text(error, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
              ),
            if (mainId != null && mainId != widget.sessionId) ...[
              ListTile(
                leading: Icon(allPicked ? AppIcons.completed : AppIcons.pending),
                title: Text('整段分享（${messages.length} 条）'),
                onTap: _sending
                    ? null
                    : () => setState(() {
                        _picked.clear();
                        if (!allPicked) _picked.addAll(List.generate(messages.length, (i) => i));
                      }),
              ),
              Expanded(
                child: messages.isEmpty
                    ? const Center(child: Text('这个对话还没有可分享的消息'))
                    : ListView.builder(
                        itemCount: messages.length,
                        itemBuilder: (context, i) {
                          final m = messages[i];
                          return CheckboxListTile(
                            value: _picked.contains(i),
                            onChanged: _sending
                                ? null
                                : (v) => setState(() => v == true ? _picked.add(i) : _picked.remove(i)),
                            title: Text(m.fromAssistant ? 'AI' : '我', style: theme.textTheme.labelMedium),
                            subtitle: Text(
                              m.text.replaceAll(RegExp(r'\s+'), ' '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            controlAffinity: ListTileControlAffinity.leading,
                            dense: true,
                          );
                        },
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                child: FilledButton.icon(
                  onPressed: _sending || _picked.isEmpty ? null : () => _share(mainId, messages),
                  icon: SharePlane(sending: _sending),
                  label: Text(_sending ? '分享中…' : '分享 ${_picked.length} 条到主对话'),
                ),
              ),
            ] else
              const Spacer(),
          ],
        ),
      ),
    );
  }

  Future<void> _share(String mainId, List<SharedMessage> messages) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final picked = [for (final i in _picked.toList()..sort()) messages[i]];
    setState(() {
      _sending = true;
      _error = null;
    });
    final ok = await ref
        .read(chatProvider(mainId).notifier)
        .send(sharedConversationText(title: widget.title, messages: picked), verbatim: true);
    if (!mounted) return;
    if (!ok) {
      final reason = ref.read(chatProvider(mainId)).error;
      setState(() {
        _sending = false;
        _error = '分享失败${reason == null || reason.isEmpty ? '' : '：$reason'}';
      });
      return;
    }
    Navigator.pop(context);
    messenger?.showSnackBar(
      SnackBar(
        content: const Text('已分享到主对话'),
        action: SnackBarAction(
          label: '去看看',
          onPressed: () => container.read(currentSessionProvider.notifier).select(mainId),
        ),
      ),
    );
  }
}

/// The sheet can close as soon as delivery succeeds. No timer delays sending.
class SharePlane extends StatelessWidget {
  const SharePlane({super.key, required this.sending});
  final bool sending;

  @override
  Widget build(BuildContext context) {
    const plane = Icon(Icons.send_rounded, size: 18);
    if (!sending || AppMotion.reduced(context)) return plane;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.standard,
      curve: Curves.easeIn,
      child: plane,
      builder: (context, t, child) => Opacity(
        opacity: 1 - t,
        child: Transform.translate(
          offset: Offset(22 * t, -20 * t * t),
          child: Transform.rotate(angle: -0.65 * t, child: child),
        ),
      ),
    );
  }
}
