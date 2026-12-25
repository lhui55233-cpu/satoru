import 'dart:typed_data';

import 'package:dsh_app/state/composer_quote.dart' show splitQuote;
import 'package:dsh_app/ui/chat/widgets/message_forward.dart';
import 'package:dsh_app/ui/chat/widgets/message_menu.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

SessionSummary session(String id, String title, int updatedMs, {String? origin}) => SessionSummary(
  sessionId: id,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(updatedMs),
  running: false,
  blank: false,
  agentAvailable: true,
  origin: origin,
  projections: SessionProjections(-1, {'title': title}),
);

void main() {
  test('菜单里有转发,排在第一组(不另起新对话)', () {
    expect(MessageAction.values, contains(MessageAction.forward));
    expect(MessageAction.forward.forks, isFalse);
    expect(MessageAction.forward.label, '转发');
  });

  test('目标列表:主对话最前,其余最近优先,排除当前和子代理,可搜', () {
    final sessions = [
      session('cur', '当前对话', 9000),
      session('old', '旧对话', 1000),
      session('main', '主对话那间', 2000),
      session('new', '新对话', 8000),
      session('kid', '子代理', 9500, origin: 'subagent'),
    ];
    final targets = forwardTargets(sessions, currentSessionId: 'cur', mainSessionId: 'main');
    expect(targets.map((s) => s.sessionId), ['main', 'new', 'old']);
    final searched = forwardTargets(sessions, currentSessionId: 'cur', mainSessionId: 'main', query: '旧');
    expect(searched.map((s) => s.sessionId), ['old']);
  });

  test('转发正文带引用块注明出处和谁说的,原文不截断', () {
    final long = '长' * 3000;
    final text = forwardText(
      ForwardPayload(sourceSessionId: 'a', sourceTitle: '论文对话', fromAssistant: true, text: long),
    );
    final split = splitQuote(text);
    expect(split.quote, '转发自「论文对话」 · AI 说');
    expect(split.body, long);

    final mine = forwardText(
      const ForwardPayload(sourceSessionId: 'a', sourceTitle: '', fromAssistant: false, text: '我说的'),
    );
    expect(splitQuote(mine).quote, '转发自其他对话 · 我说');
    expect(splitQuote(mine).body, '我说的');
  });

  test('图片转发带本体:字节取回成附件,顺序不变', () async {
    final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3]);
    final images = [
      const ImageAttachment(attachmentId: 'i1', mediaType: 'image/png', name: '图一.png'),
      const ImageAttachment(attachmentId: 'i2', mediaType: 'image/png'),
    ];
    final drafts = await forwardImageDrafts(images, (image) async => png);
    expect(drafts.length, 2);
    expect(drafts.first.bytes, png);
    expect(drafts.first.name, '图一.png');
    expect(drafts.first.isImage, isTrue);
    expect(drafts.last.name, 'image-2.png');
  });

  test('转发到新对话的标题:内容摘要优先,没正文用源对话名', () {
    expect(
      forwardNewChatTitle(
        const ForwardPayload(sourceSessionId: 'a', sourceTitle: '论文对话', fromAssistant: true, text: '## 习作评价\n正文'),
      ),
      '习作评价',
    );
    expect(
      forwardNewChatTitle(
        ForwardPayload(sourceSessionId: 'a', sourceTitle: '论文对话', fromAssistant: true, text: '长' * 40),
      ),
      '${'长' * 24}…',
    );
    expect(
      forwardNewChatTitle(
        const ForwardPayload(sourceSessionId: 'a', sourceTitle: '论文对话', fromAssistant: false, text: ''),
      ),
      '转发自「论文对话」',
    );
    expect(
      forwardNewChatTitle(
        const ForwardPayload(sourceSessionId: 'a', sourceTitle: '', fromAssistant: false, text: '  '),
      ),
      '转发消息',
    );
  });

  test('转发选模型:没选沿用,选了只用一次回复完恢复,选同款不动', () {
    const current = ModelSelection(provider: 'p', model: 'm1', reasoningEffort: 'high');
    const picked = ModelSelection(provider: 'p', model: 'm2', reasoningEffort: 'low');
    const fallback = ModelSelection(provider: 'p', model: 'm0');

    final none = forwardModelPlan(picked: null, targetCurrent: current, catalogDefault: fallback);
    expect(none.apply, isNull);
    expect(none.restore, isNull);

    final once = forwardModelPlan(picked: picked, targetCurrent: current, catalogDefault: fallback);
    expect(once.apply, same(picked));
    expect(once.restore, same(current));

    // 只改思考程度也算换:回复完恢复原档位。
    const effortOnly = ModelSelection(provider: 'p', model: 'm1', reasoningEffort: 'max');
    final effort = forwardModelPlan(picked: effortOnly, targetCurrent: current, catalogDefault: fallback);
    expect(effort.apply, same(effortOnly));
    expect(effort.restore, same(current));

    final samePlan = forwardModelPlan(picked: current, targetCurrent: current, catalogDefault: fallback);
    expect(samePlan.apply, isNull);
    expect(samePlan.restore, isNull);

    // 目标当前模型读不到:以目录默认当原模型恢复;都读不到恢复为空(明说)。
    final unknown = forwardModelPlan(picked: picked, targetCurrent: null, catalogDefault: fallback);
    expect(unknown.restore, same(fallback));
    final blind = forwardModelPlan(picked: picked, targetCurrent: null, catalogDefault: null);
    expect(blind.apply, same(picked));
    expect(blind.restore, isNull);
  });

  test('带文件的消息明说不支持,不假转发', () {
    final item = UserChatItem(
      seq: 1,
      time: DateTime.fromMillisecondsSinceEpoch(0),
      text: '看这个文件',
      images: const [],
      files: const [FileAttachment(name: 'a.pdf')],
    );
    final payload = forwardPayloadForUser(item, sourceSessionId: 'a', sourceTitle: '源', text: item.text);
    expect(payload.unsupported, isNotNull);
    expect(payload.unsupported, contains('转发不了'));
  });
}
