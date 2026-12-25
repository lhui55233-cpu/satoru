import 'package:dsh_app/state/proactive_greetings.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

ScheduleTask task({
  required String id,
  String sessionId = 'main-chat',
  String title = '普通任务',
  String prompt = '做点事',
  bool active = true,
}) => ScheduleTask(
  id: id,
  sessionId: sessionId,
  kind: 'daily',
  title: title,
  prompt: prompt,
  active: active,
  record: const {},
  time: '09:00:00',
  timeZone: 'Asia/Shanghai',
);

ScheduleTask greeting(ProactiveSlot slot, {String sessionId = 'main-chat', bool active = true}) =>
    task(id: 'g-${slot.id}', sessionId: sessionId, title: slot.title, prompt: slot.prompt, active: active);

void main() {
  group('built-in proactive greetings', () {
    test('three default slots at 08:30 / 12:30 / 21:30 daily in the phone zone', () {
      expect(ProactiveSlot.values, hasLength(3));
      expect([for (final s in ProactiveSlot.values) s.time], ['08:30:00', '12:30:00', '21:30:00']);
      for (final slot in ProactiveSlot.values) {
        expect(slot.timing('Asia/Shanghai').toCreateSelector(), {
          'daily': {'time': slot.time, 'time_zone': 'Asia/Shanghai'},
        });
      }
    });

    test('every prompt carries her rules and its slot tone', () {
      for (final slot in ProactiveSlot.values) {
        final prompt = slot.prompt;
        expect(prompt, startsWith(slot.marker));
        for (final rule in ['主动找她说话', '一条短消息', '惦记她', '不要长篇', '不要汇报工作', '不要清单不要总结', '不要模板']) {
          expect(prompt, contains(rule), reason: '${slot.id} prompt keeps 「$rule」');
        }
      }
      expect(ProactiveSlot.morning.prompt, contains('早安'));
      expect(ProactiveSlot.noon.prompt, contains('中午'));
      expect(ProactiveSlot.evening.prompt, contains('晚上'));
      expect(ProactiveSlot.evening.prompt, contains('不要催她休息或睡觉'));
    });

    test('automation list hides greetings, keeps user tasks', () {
      final user = task(id: 'u1');
      final shown = visibleAutomationTasks([greeting(ProactiveSlot.morning), user, greeting(ProactiveSlot.evening)]);
      expect(shown, [user]);
      // Title alone still recognizes a greeting whose prompt was rewritten.
      expect(isBuiltInProactive(task(id: 'x', title: ProactiveSlot.noon.title, prompt: '改过')), isTrue);
      expect(isBuiltInProactive(user), isFalse);
    });

    test('seed request assembles one schedule_create per missing slot', () {
      final request = proactiveSeedRequest(ProactiveSlot.values, timeZone: 'Asia/Shanghai');
      expect(request, contains('3 次 schedule_create'));
      expect(request, contains('不要执行任务内容'));
      for (final slot in ProactiveSlot.values) {
        expect(request, contains(slot.title));
        expect(request, contains(slot.marker));
        expect(request, contains('"time": "${slot.time}"'));
      }
      expect(request, contains('"time_zone": "Asia/Shanghai"'));
    });

    test('ensure seeds all three into a fresh main chat', () async {
      final catalog = <ScheduleTask>[];
      String? sent;
      final present = await ensureBuiltInProactiveGreetings(
        sessionId: 'main-chat',
        timeZone: 'Asia/Shanghai',
        catalog: () async => List.of(catalog),
        send: (request) async {
          sent = request;
          catalog.addAll([for (final slot in ProactiveSlot.values) greeting(slot)]);
        },
        poll: Duration.zero,
      );
      expect(present, ProactiveSlot.values.toSet());
      expect(sent, contains('3 次 schedule_create'));
    });

    test('ensure is idempotent and only fills missing slots', () async {
      var sends = 0;
      final full = [for (final slot in ProactiveSlot.values) greeting(slot)];
      final present = await ensureBuiltInProactiveGreetings(
        sessionId: 'main-chat',
        timeZone: 'Asia/Shanghai',
        catalog: () async => full,
        send: (_) async => sends++,
        poll: Duration.zero,
      );
      expect(present, hasLength(3));
      expect(sends, 0, reason: 'all seeded: nothing sent, existing Agent untouched');

      final partial = [greeting(ProactiveSlot.morning)];
      String? sent;
      await ensureBuiltInProactiveGreetings(
        sessionId: 'main-chat',
        timeZone: 'Asia/Shanghai',
        catalog: () async => List.of(partial),
        send: (request) async {
          sent = request;
          partial.addAll([greeting(ProactiveSlot.noon), greeting(ProactiveSlot.evening)]);
        },
        poll: Duration.zero,
      );
      expect(sent, contains('2 次 schedule_create'));
      expect(sent, isNot(contains(ProactiveSlot.morning.title)));
    });

    test('setup message is recognized new and legacy, ordinary words are not', () {
      final request = proactiveSeedRequest(ProactiveSlot.values, timeZone: 'Asia/Shanghai');
      expect(request, startsWith(builtInSetupMarker));
      expect(isBuiltInSetupMessage(request), isTrue);
      // Seeded before the marker existed: fixed opening + slot marker in JSON.
      final legacy = request.substring(builtInSetupMarker.length + 1);
      expect(isBuiltInSetupMessage(legacy), isTrue);
      expect(isBuiltInSetupMessage('内置设置：请依次调用 schedule_create 帮我建个任务'), isFalse);
      expect(isBuiltInSetupMessage('老公这个不是内置消息吗'), isFalse);
    });

    test('another chat\'s greetings do not count as seeded', () async {
      final other = [for (final slot in ProactiveSlot.values) greeting(slot, sessionId: 'other-chat')];
      expect(seededProactiveSlots(other, 'main-chat'), isEmpty);
      expect(seededProactiveSlots(other, 'other-chat'), hasLength(3));
      // A paused copy does not block re-seeding a fresh room.
      expect(seededProactiveSlots([greeting(ProactiveSlot.morning, active: false)], 'main-chat'), isEmpty);
    });
  });
}
