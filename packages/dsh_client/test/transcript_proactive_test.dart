import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

SessionLogEvent _event(int seq, String type, Map<String, Object?> data) =>
    SessionLogEvent.fromJson({'seq': seq, 'time': 1000 + seq, 'type': type, 'data': data});

SessionLogEvent _reply(int seq, String id, String text) => _event(seq, 'assistant/message', {
  'turn': seq,
  'step': 1,
  'saidAtUtc': 500,
  'message': {
    'id': id,
    'role': 'assistant',
    'source': {'kind': 'model'},
    'content': [
      {'type': 'text', 'text': text},
    ],
  },
});

void main() {
  test('standalone proactive turn stays one durable message live and after history replay', () {
    const text = '早啊\n出门了吗？\n记得拿伞\n今天会下雨';
    final events = [
      _event(1, 'turn/start', {'turn': 2}),
      _reply(2, 'satoru-proactive:abc', text),
      _event(3, 'turn/end', {
        'turn': 2,
        'reason': {'kind': 'completed'},
      }),
    ];
    final live = ChatTranscript();
    events.forEach(live.apply);
    final history = ChatTranscript()
      ..mergeHistoryPage(HistoryPage(events, false))
      ..mergeHistoryPage(HistoryPage(events, false));
    for (final transcript in [live, history]) {
      final item = transcript.items.single as AssistantChatItem;
      expect(item.isProactive, isTrue);
      expect(item.screenLine, isFalse);
      expect(item.proactiveBubbles, ['早啊', '出门了吗？', '记得拿伞', '今天会下雨']);
      expect(item.text, text);
      expect(item.time?.millisecondsSinceEpoch, 1002);
      expect(item.key, 'm2.1');
      expect(transcript.turns.single.endSeq, 3);
    }
  });

  test('blank lines are ignored and extra lines stay in the last bubble', () {
    final transcript = ChatTranscript()
      ..apply(_reply(1, 'satoru-proactive:1', '  早啊  \r\n\n'))
      ..apply(_reply(2, 'satoru-proactive:2', '一\n二\n\n三\r\n四\n五'));
    final items = transcript.items.whereType<AssistantChatItem>();
    expect(items.first.proactiveBubbles, ['早啊']);
    expect(items.last.proactiveBubbles, ['一', '二', '三', '四\n五']);
  });

  test('screen lines, ordinary multiline text and similar IDs stay distinct', () {
    final transcript = ChatTranscript()
      ..apply(_reply(1, 'screen:satoru-proactive:1', 'hello'))
      ..apply(_reply(2, 'satoru-proactive-other:2', 'satoru-proactive:\nhello'));
    final items = transcript.items.whereType<AssistantChatItem>();
    expect(items.first.screenLine, isTrue);
    expect(items.first.time?.millisecondsSinceEpoch, 500);
    expect(items.last.screenLine, isFalse);
    expect(items.every((item) => !item.isProactive && item.proactiveBubbles == null), isTrue);
  });
}
