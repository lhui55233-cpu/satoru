// 消息转发:长按菜单「转发」选一个目标对话(或新建对话),把这条消息以
// 带引用块的新消息发进目标对话(她身份发送),图片带本体。
//
// 是否触发回复:现有发送管线只有 session/prompt(queue 空闲即开新轮、
// steer 步间带上),没有「只落消息不触发」的静默管线;agent.inject 是
// 引擎给模型的隐藏上下文,落不进聊天界面。所以转发必然触发目标对话
// 回复,选目标的弹层里明说,不假装静默。
//
// 转发时选模型/思考程度:session/prompt 没有单次模型参数,只有会话级
// session/selectModel。所以选了就先切目标会话模型再发,这一轮回复结束
// 后自动切回原模型;期间她手动改过模型则不覆盖。切模型还会顺带保存
// 「下个新会话默认」,恢复时切回原模型会把默认一并切回。

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/attachments.dart' show DraftAttachment, inlineImageType;
import '../../../state/chat_state.dart';
import '../../../state/composer_quote.dart' show withQuote;
import '../../../state/main_session_state.dart';
import '../../../state/models_state.dart'
    show
        currentModelCatalogProvider,
        isStaleModelSelection,
        modelListViewProvider,
        newChatModelOverride,
        pickableModelCatalog;
import '../../../state/regenerate.dart' show sessionImageBytes;
import '../../../state/sessions_state.dart';
import '../../common/app_sheet.dart';
import '../../theme/app_icons.dart';
import '../model_sheet.dart' show effortLabel, modelShortName, showModelSheet;

/// 一条待转发的消息。图片是源对话里存着的附件,转发时取回本体再发;
/// [unsupported] 非空时不给选目标,直接明说为什么转不了。
class ForwardPayload {
  const ForwardPayload({
    required this.sourceSessionId,
    required this.sourceTitle,
    required this.fromAssistant,
    required this.text,
    this.images = const [],
    this.unsupported,
  });

  final String sourceSessionId;

  /// 源对话名,写进引用块;查不到传空,引用块只写「转发自其他对话」。
  final String sourceTitle;

  /// true = AI 说的,false = 她说的。
  final bool fromAssistant;

  /// 原消息正文(用户消息已去掉应用备注;助手消息是 Markdown 原文)。
  final String text;
  final List<ImageAttachment> images;
  final String? unsupported;
}

/// 用户消息的转发载荷。带文件的消息转不了:引擎只回图片本体
/// (`session/attachment`),文件内容取不回来(同「重新回答」的限制),
/// 明说不支持,不只转发文字说明假装转了。
ForwardPayload forwardPayloadForUser(
  UserChatItem item, {
  required String sourceSessionId,
  required String sourceTitle,
  required String text,
}) {
  return ForwardPayload(
    sourceSessionId: sourceSessionId,
    sourceTitle: sourceTitle,
    fromAssistant: false,
    text: text,
    images: item.images,
    unsupported: item.files.isEmpty ? null : '带文件的消息暂时转发不了：文件本体取不回来，只能转文字和图片。',
  );
}

/// 转发进目标对话的正文:引用块注明转发自哪个对话、谁说的,正文是
/// 原消息全文(不截断)。目标气泡按引用回复的样子显示(splitQuote)。
String forwardText(ForwardPayload payload) {
  final from = payload.sourceTitle.trim().isEmpty ? '转发自其他对话' : '转发自「${payload.sourceTitle.trim()}」';
  final who = payload.fromAssistant ? 'AI 说' : '我说';
  return withQuote('$from · $who', payload.text);
}

/// 可选的目标对话:排除当前对话和子代理,主对话排最前,其余按最近
/// 活跃;query 按标题过滤。
List<SessionSummary> forwardTargets(
  List<SessionSummary> sessions, {
  required String currentSessionId,
  String? mainSessionId,
  String query = '',
}) {
  final q = query.trim().toLowerCase();
  final targets = [
    for (final s in sessions)
      if (s.sessionId != currentSessionId && !s.isSubagent && (q.isEmpty || (s.title ?? '').toLowerCase().contains(q)))
        s,
  ];
  targets.sort((a, b) {
    final aMain = a.sessionId == mainSessionId;
    final bMain = b.sessionId == mainSessionId;
    if (aMain != bMain) return aMain ? -1 : 1;
    return b.updatedAt.compareTo(a.updatedAt);
  });
  return targets;
}

/// 转发到新对话的标题:内容首行摘要优先(去 Markdown 记号、截断),
/// 纯图片等没正文时用源对话名,不叫无标题。
String forwardNewChatTitle(ForwardPayload payload) {
  for (final line in payload.text.split('\n')) {
    final cleaned = line.replaceAll(RegExp(r'^[#>\s\-*+`]+'), '').trim();
    if (cleaned.isEmpty) continue;
    return cleaned.length <= 24 ? cleaned : '${cleaned.substring(0, 24)}…';
  }
  final source = payload.sourceTitle.trim();
  return source.isEmpty ? '转发消息' : '转发自「$source」';
}

bool sameModelSelection(ModelSelection? a, ModelSelection? b) =>
    a?.provider == b?.provider && a?.model == b?.model && a?.reasoningEffort == b?.reasoningEffort;

/// 转发选模型的生效计划:[apply] 非空表示发送前先切到它,[restore]
/// 是回复结束后切回的原模型。没选、或选的正是目标当前模型时两者都
/// 空(沿用,不动常驻)。目标当前模型读不到时以目录默认当原模型恢复;
/// 两者都读不到时 restore 为空——切了就恢复不回去,调用方须明说。
({ModelSelection? apply, ModelSelection? restore}) forwardModelPlan({
  required ModelSelection? picked,
  required ModelSelection? targetCurrent,
  required ModelSelection? catalogDefault,
}) {
  if (picked == null) return (apply: null, restore: null);
  final current = targetCurrent ?? catalogDefault;
  if (sameModelSelection(picked, current)) return (apply: null, restore: null);
  return (apply: picked, restore: current);
}

/// 图片本体取回成新附件,顺序不变。取回失败抛错,调用方明说。
Future<List<DraftAttachment>> forwardImageDrafts(
  List<ImageAttachment> images,
  Future<Uint8List> Function(ImageAttachment image) bytesOf,
) async {
  final drafts = <DraftAttachment>[];
  for (final (index, image) in images.indexed) {
    final bytes = await bytesOf(image);
    final type = inlineImageType(bytes) ?? image.mediaType;
    final given = image.name?.trim() ?? '';
    drafts.add(
      DraftAttachment(
        name: given.isNotEmpty
            ? given
            : 'image-${index + 1}.${switch (type) {
                'image/jpeg' => 'jpg',
                'image/gif' => 'gif',
                'image/webp' => 'webp',
                _ => 'png',
              }}',
        bytes: bytes,
        mediaType: type,
      ),
    );
  }
  return drafts;
}

/// 选目标对话并转发。不支持的类型直接弹明说,不进选目标。
Future<void> showForwardSheet(BuildContext context, ForwardPayload payload) {
  return showAppSheet<void>(context, isScrollControlled: true, builder: (sheet) => _ForwardSheet(payload: payload));
}

class _ForwardSheet extends ConsumerStatefulWidget {
  const _ForwardSheet({required this.payload});

  final ForwardPayload payload;

  @override
  ConsumerState<_ForwardSheet> createState() => _ForwardSheetState();
}

class _ForwardSheetState extends ConsumerState<_ForwardSheet> {
  String _query = '';
  String? _sendingId;
  String? _error;

  /// 这次转发选的模型/思考程度;null = 沿用目标对话当前(新对话沿用
  /// 当前对话),点目标直接转发不加确认步。
  ModelSelection? _picked;

  /// 源对话的模型;外部 Agent 对话(ext:…)不是 DSH 会话,不去读它,
  /// 沿用目标/目录默认。
  ModelSelection? get _sourceModel => widget.payload.sourceSessionId.startsWith('ext:')
      ? null
      : ref.read(chatProvider(widget.payload.sourceSessionId)).model;

  void _pickModel() {
    final source = _sourceModel;
    showModelSheet(
      context,
      current: _picked ?? source ?? ref.read(currentModelCatalogProvider)?.defaultSelection,
      confirmSelection: true,
      onSelected: (selection) {
        if (mounted) setState(() => _picked = selection);
      },
    );
  }

  /// 回复结束后把目标会话模型切回 [restore]。期间她手动改过模型
  /// (当前模型已不是这次选的)就不覆盖。返回的回调用于发送失败时
  /// 立即恢复并摘监听。
  void Function() _restoreModelWhenDone(
    ProviderContainer container,
    String sessionId, {
    required ModelSelection applied,
    required ModelSelection restore,
  }) {
    var done = false;
    late final ProviderSubscription<ChatState> sub;
    void finish({bool now = false}) {
      if (done) return;
      done = true;
      sub.close();
      final current = container.read(chatProvider(sessionId)).model;
      if (now || sameModelSelection(current, applied)) {
        unawaited(container.read(chatProvider(sessionId).notifier).setModel(restore));
      }
    }

    sub = container.listen(chatProvider(sessionId), (previous, next) {
      if (previous?.running == true && !next.running) finish();
    });
    return () => finish(now: true);
  }

  Future<List<DraftAttachment>> _drafts() => forwardImageDrafts(
    widget.payload.images,
    (image) => sessionImageBytes(ref, widget.payload.sourceSessionId, image),
  );

  Future<void> _forward(SessionSummary target) async {
    if (_sendingId != null) return;
    final payload = widget.payload;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _sendingId = target.sessionId;
      _error = null;
    });
    void Function()? restoreNow;
    try {
      final drafts = await _drafts();
      final catalog = pickableModelCatalog(ref.read(modelListViewProvider));
      final targetModel = ref.read(chatProvider(target.sessionId)).model;
      if (isStaleModelSelection(catalog, _picked ?? targetModel)) {
        setState(() {
          _sendingId = null;
          _error = '目标对话的模型已被删除，先在目标对话里换一个模型再转发。';
        });
        return;
      }
      final plan = forwardModelPlan(
        picked: _picked,
        targetCurrent: ref.read(chatProvider(target.sessionId)).model,
        catalogDefault: ref.read(currentModelCatalogProvider)?.defaultSelection,
      );
      if (plan.apply case final apply?) {
        final switched = await ref.read(chatProvider(target.sessionId).notifier).setModel(apply);
        if (!mounted) return;
        if (!switched) {
          setState(() {
            _sendingId = null;
            _error = '模型切换失败，没有转发。';
          });
          return;
        }
        if (plan.restore case final restore?) {
          restoreNow = _restoreModelWhenDone(container, target.sessionId, applied: apply, restore: restore);
        }
      }
      // verbatim:不让目标对话首条消息的长期记忆块顶到引用块前面。
      final ok = await ref
          .read(chatProvider(target.sessionId).notifier)
          .send(forwardText(payload), attachments: drafts, verbatim: true);
      if (!mounted) return;
      if (!ok) {
        restoreNow?.call();
        final reason = ref.read(chatProvider(target.sessionId)).error;
        setState(() {
          _sendingId = null;
          _error = '转发失败${reason == null || reason.isEmpty ? '' : '：$reason'}';
        });
        return;
      }
      final title = (target.title?.trim().isNotEmpty ?? false) ? target.title!.trim() : '未命名对话';
      final note = switch (plan) {
        (apply: final apply?, restore: _?) => '，本次回复用 ${modelShortName(apply, null)}，回复完恢复原模型',
        (apply: final apply?, restore: null) => '，本次回复用 ${modelShortName(apply, null)}（原模型读不到，恢复不了）',
        _ => '',
      };
      Navigator.pop(context);
      messenger?.showSnackBar(
        SnackBar(
          content: Text('已转发到「$title」$note'),
          action: SnackBarAction(
            label: '去看看',
            onPressed: () => container.read(currentSessionProvider.notifier).select(target.sessionId),
          ),
        ),
      );
    } catch (e) {
      restoreNow?.call();
      if (!mounted) return;
      setState(() {
        _sendingId = null;
        _error = '转发失败：$e';
      });
    }
  }

  /// 转发到新对话:新建、把转发内容作为首条发出、直接跳进去。
  /// 模型没选就沿用当前对话的;选了就是新对话的常驻模型,不恢复。
  Future<void> _forwardNew() async {
    if (_sendingId != null) return;
    final payload = widget.payload;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _sendingId = '';
      _error = null;
    });
    try {
      final drafts = await _drafts();
      final sessionId = await ref.read(sessionsProvider.notifier).create();
      final catalog = pickableModelCatalog(ref.read(modelListViewProvider));
      final wanted = _picked ?? _sourceModel;
      // A deleted source/picked model must not poison the new chat.
      final selection = isStaleModelSelection(catalog, wanted) ? newChatModelOverride(catalog, null) : wanted;
      if (selection != null) {
        await ref.read(chatProvider(sessionId).notifier).setModel(selection);
      }
      final ok = await ref
          .read(chatProvider(sessionId).notifier)
          .send(forwardText(payload), attachments: drafts, verbatim: true);
      if (!mounted) return;
      if (!ok) {
        final reason = ref.read(chatProvider(sessionId)).error;
        setState(() {
          _sendingId = null;
          _error = '转发失败${reason == null || reason.isEmpty ? '' : '：$reason'}（新对话已建好）';
        });
        return;
      }
      // 标题在发出后定:内容摘要优先。改名失败不拦转发,引擎会自动起名。
      try {
        await ref.read(sessionsProvider.notifier).rename(sessionId, forwardNewChatTitle(payload));
      } catch (_) {}
      if (!mounted) return;
      Navigator.pop(context);
      container.read(currentSessionProvider.notifier).select(sessionId);
      messenger?.showSnackBar(const SnackBar(content: Text('已转发到新对话')));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sendingId = null;
        _error = '转发失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final payload = widget.payload;
    if (payload.unsupported case final unsupported?) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('转发', style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              Text(unsupported, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      );
    }
    final sessions = ref.watch(sessionsProvider);
    final mainId = ref.watch(mainSessionProvider);
    final targets = forwardTargets(
      sessions.value ?? const [],
      currentSessionId: payload.sourceSessionId,
      mainSessionId: mainId,
      query: _query,
    );
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
              child: Text('转发到', style: theme.textTheme.titleMedium),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
              child: Text(
                '转发后，对方对话会收到这条消息并回复。',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            ListTile(
              leading: const Icon(AppIcons.model),
              title: const Text('回复模型'),
              subtitle: Text(
                _picked == null
                    ? '沿用目标对话的模型和思考程度（新对话沿用当前对话）'
                    : '${modelShortName(_picked, ref.watch(currentModelCatalogProvider))}'
                          '${_picked!.reasoningEffort == null ? '' : ' · 思考${effortLabel(_picked!.reasoningEffort!)}'}'
                          '，只用这一次回复',
              ),
              trailing: _picked == null
                  ? const Icon(AppIcons.disclosure)
                  : IconButton(
                      icon: const Icon(AppIcons.close),
                      tooltip: '恢复沿用',
                      onPressed: _sendingId == null ? () => setState(() => _picked = null) : null,
                    ),
              onTap: _sendingId == null ? _pickModel : null,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                onChanged: (value) => setState(() => _query = value),
                decoration: const InputDecoration(hintText: '搜对话', prefixIcon: Icon(AppIcons.search), isDense: true),
              ),
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
                child: Text(error, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
              ),
            if (_query.trim().isEmpty)
              ListTile(
                leading: const Icon(AppIcons.newChat),
                title: const Text('新对话'),
                subtitle: const Text('新建对话，转发内容作为首条发出'),
                trailing: _sendingId == ''
                    ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : null,
                onTap: _sendingId == null ? _forwardNew : null,
              ),
            Expanded(
              child: sessions.isLoading && sessions.value == null
                  ? const Center(child: CircularProgressIndicator())
                  : targets.isEmpty
                  ? Center(
                      child: Text(
                        _query.trim().isEmpty ? '没有其他对话' : '没找到这个对话',
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    )
                  : ListView.builder(
                      itemCount: targets.length,
                      itemBuilder: (context, index) {
                        final target = targets[index];
                        final title = (target.title?.trim().isNotEmpty ?? false) ? target.title!.trim() : '未命名对话';
                        return ListTile(
                          leading: const Icon(AppIcons.chat),
                          title: Row(
                            children: [
                              Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                              if (target.sessionId == mainId) ...[
                                const SizedBox(width: 8),
                                Chip(
                                  label: const Text('主对话'),
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                              ],
                            ],
                          ),
                          subtitle: target.running ? const Text('正在生成') : null,
                          trailing: _sendingId == target.sessionId
                              ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                              : null,
                          onTap: _sendingId == null ? () => _forward(target) : null,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
