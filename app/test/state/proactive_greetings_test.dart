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

    test('automation list retains legacy greetings and user tasks', () {
      final user = task(id: 'u1');
      final shown = visibleAutomationTasks([greeting(ProactiveSlot.morning), user, greeting(ProactiveSlot.evening)]);
      expect(shown, hasLength(3));
      expect(shown[1], same(user));
      // Title alone still recognizes a greeting whose prompt was rewritten.
      expect(isBuiltInProactive(task(id: 'x', title: ProactiveSlot.noon.title, prompt: '改过')), isTrue);
      expect(isBuiltInProactive(user), isFalse);
    });

    test('direct create carries slot title/prompt/timing, no seed prompt', () {
      for (final slot in ProactiveSlot.values) {
        expect(slot.title, contains('内置主动消息'));
        expect(slot.prompt, contains(slot.marker));
        expect(slot.timing('Asia/Shanghai').toChange(), {
          'kind': 'daily',
          'daily': {'time': slot.time, 'time_zone': 'Asia/Shanghai'},
        });
      }
    });

    test('ensure seeds all three into a fresh main chat', () async {
      final catalog = <ScheduleTask>[];
      final created = <ProactiveSlot>[];
      final present = await ensureBuiltInProactiveGreetings(
        sessionId: 'main-chat',
        timeZone: 'Asia/Shanghai',
        catalog: () async => List.of(catalog),
        create: (slot) async {
          created.add(slot);
          catalog.add(greeting(slot));
        },
      );
      expect(present, ProactiveSlot.values.toSet());
      expect(created, ProactiveSlot.values);
    });

    test('ensure is idempotent and only fills missing slots', () async {
      var creates = 0;
      final full = [for (final slot in ProactiveSlot.values) greeting(slot)];
      final present = await ensureBuiltInProactiveGreetings(
        sessionId: 'main-chat',
        timeZone: 'Asia/Shanghai',
        catalog: () async => full,
        create: (_) async => creates++,
      );
      expect(present, hasLength(3));
      expect(creates, 0, reason: 'all seeded: nothing created');

      final partial = [greeting(ProactiveSlot.morning)];
      final created = <ProactiveSlot>[];
      await ensureBuiltInProactiveGreetings(
        sessionId: 'main-chat',
        timeZone: 'Asia/Shanghai',
        catalog: () async => List.of(partial),
        create: (slot) async {
          created.add(slot);
          partial.add(greeting(slot));
        },
      );
      expect(created, [ProactiveSlot.noon, ProactiveSlot.evening]);
    });

    test('stray greetings bound elsewhere are paused, never deleted, main set untouched', () async {
      final catalog = [
        for (final slot in ProactiveSlot.values) greeting(slot),
        for (final slot in ProactiveSlot.values) greeting(slot, sessionId: 'old-main'),
        task(id: 'user-1', sessionId: 'old-main'),
      ];
      final paused = <String>[];
      var creates = 0;
      final present = await ensureBuiltInProactiveGreetings(
        sessionId: 'main-chat',
        timeZone: 'Asia/Shanghai',
        catalog: () async => List.of(catalog),
        create: (_) async => creates++,
        pause: (task) async => paused.add(task.id),
      );
      expect(present, hasLength(3));
      expect(creates, 0, reason: 'main already seeded');
      expect(paused, hasLength(3), reason: 'only the old-main greeting set pauses');
      expect(strayProactiveGreetings(catalog, 'main-chat').map((t) => t.sessionId).toSet(), {'old-main'});
    });

    test('old setup message is recognized, ordinary words are not', () {
      final request = '$builtInSetupMarker\n内置设置：请依次调用 schedule_create ${ProactiveSlot.morning.marker}';
      expect(isBuiltInSetupMessage(request), isTrue);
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

    test('involvedSessionIds does not count, same-slot duplicates pause', () async {
      final involvedOnly = ScheduleTask(
        id: 'inv',
        sessionId: 'other-chat',
        kind: 'daily',
        title: ProactiveSlot.morning.title,
        prompt: ProactiveSlot.morning.prompt,
        active: true,
        record: const {},
        involvedSessionIds: const ['main-chat'],
      );
      expect(seededProactiveSlots([involvedOnly], 'main-chat'), isEmpty);
      expect(strayProactiveGreetings([involvedOnly], 'main-chat'), [involvedOnly]);
      final dup = greeting(ProactiveSlot.morning);
      final dup2 = task(id: 'dup2', title: ProactiveSlot.morning.title, prompt: ProactiveSlot.morning.prompt);
      expect(duplicateProactiveGreetings([dup, dup2], 'main-chat'), [dup2]);
    });

    test('删除主聊天前只清绑它的内置问候，暂停的也清，用户任务不动', () {
      final tasks = [
        greeting(ProactiveSlot.morning),
        greeting(ProactiveSlot.noon, active: false),
        greeting(ProactiveSlot.evening, sessionId: 'other'),
        task(id: 'u1'),
      ];
      expect(builtInGreetingsBoundTo(tasks, 'main-chat').map((t) => t.id), ['g-morning', 'g-noon']);
    });
  });
}
