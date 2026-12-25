// Built-in proactive greetings: every newly set-up Agent (a fresh character
// room) quietly carries three daily schedule tasks — morning, noon, evening
// — that prompt the Agent to speak first in its main chat. They are built
// in, not user automation: no entry in the automation list, no time editor,
// no switches. Creation reuses the existing schedule pipeline (the Host has
// no create Remote, so the conversation's model makes them with
// `schedule_create`, exactly like the automation editor does); delivery is
// the Host's schedule inbox into the same conversation.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

/// One built-in greeting slot.
enum ProactiveSlot {
  morning('morning', '08:30:00', '内置主动消息·早上'),
  noon('noon', '12:30:00', '内置主动消息·中午'),
  evening('evening', '21:30:00', '内置主动消息·晚上');

  const ProactiveSlot(this.id, this.time, this.title);

  /// Stable id inside the hidden marker.
  final String id;

  /// Default wall-clock time (`HH:mm:ss`) in the phone's time zone.
  final String time;

  /// Stored task title; also a recognition fallback if a Host rewrites the
  /// prompt's first line.
  final String title;

  /// The hidden marker stamped on the prompt's first line.
  String get marker => '[satoru-builtin-proactive:$id]';

  /// The instruction delivered to the Agent when this slot fires. The rules
  /// are hers: short, close, speak first like someone thinking of her — no
  /// long pieces, no work reports, no urging her to rest, no lists, no
  /// summaries, no template repetition.
  String get prompt => switch (this) {
    ProactiveSlot.morning =>
      '$marker\n'
          '现在是早上，你主动找她说话。只发一条短消息，像惦记她一样自然开口：道个早安，'
          '可以轻轻提一句昨天聊过的事或今天可能的事。不要长篇，不要汇报工作，不要催她休息，'
          '不要清单不要总结，不要模板套话。说完就停，等她回。',
    ProactiveSlot.noon =>
      '$marker\n'
          '现在是中午，你主动找她说话。只发一条短消息，像惦记她一样自然开口：问问她上午怎么样、'
          '吃上饭没有，或者接一句今天聊过的话。不要长篇，不要汇报工作，不要催她休息，'
          '不要清单不要总结，不要模板套话。说完就停，等她回。',
    ProactiveSlot.evening =>
      '$marker\n'
          '现在是晚上，你主动找她说话。只发一条短消息，像惦记她一样自然开口：陪她聊聊今天，'
          '可以提一句今天聊过的事。不要长篇，不要汇报工作，不要催她休息或睡觉，'
          '不要清单不要总结，不要模板套话。说完就停，等她回。',
  };

  /// The daily rule for [timeZone] (the phone's zone).
  DailyTiming timing(String timeZone) => DailyTiming(time: time, timeZone: timeZone);
}

/// Whether [task] is one of the built-in proactive greetings.
bool isBuiltInProactive(ScheduleTask task) =>
    ProactiveSlot.values.any((slot) => task.prompt.contains(slot.marker) || task.title == slot.title);

/// Which slot [task] is, or null when it is not a built-in greeting.
ProactiveSlot? proactiveSlotOf(ScheduleTask task) {
  for (final slot in ProactiveSlot.values) {
    if (task.prompt.contains(slot.marker) || task.title == slot.title) return slot;
  }
  return null;
}

/// [tasks] as the automation surfaces show them: built-in greetings are not
/// user automation and never take a row.
List<ScheduleTask> visibleAutomationTasks(Iterable<ScheduleTask> tasks) => [
  for (final task in tasks)
    if (!isBuiltInProactive(task)) task,
];

/// Slots already seeded for [sessionId] among [tasks] (active ones; a paused
/// or ended copy does not count, so a fresh room re-seeds cleanly).
Set<ProactiveSlot> seededProactiveSlots(Iterable<ScheduleTask> tasks, String sessionId) => {
  for (final task in tasks)
    if (task.active && (task.sessionId == sessionId || task.involvedSessionIds.contains(sessionId)))
      ?proactiveSlotOf(task),
};

/// First line of the setup message. The Host has no hidden prompt channel,
/// so seeding lands in the log as an ordinary user message; this marker is
/// how every chat surface knows to keep the whole setup turn out of sight.
const builtInSetupMarker = '[satoru-builtin-setup]';

/// Whether [text] is the built-in setup message (see [proactiveSeedRequest]),
/// including copies seeded before the marker existed: those open with the
/// fixed instruction line and carry a slot marker inside the JSON.
bool isBuiltInSetupMessage(String text) =>
    text.startsWith(builtInSetupMarker) ||
    (text.startsWith('内置设置：请依次调用') && text.contains('schedule_create') && text.contains('[satoru-builtin-proactive:'));

/// The one setup message that asks the conversation's model to create the
/// missing slots: one `schedule_create` call per slot, arguments verbatim,
/// content not executed now.
String proactiveSeedRequest(List<ProactiveSlot> slots, {required String timeZone}) {
  final blocks = [
    for (final slot in slots)
      const JsonEncoder.withIndent('  ')
          .convert(scheduleCreateArguments(title: slot.title, prompt: slot.prompt, timing: slot.timing(timeZone))),
  ];
  return '$builtInSetupMarker\n'
      '内置设置：请依次调用 ${slots.length} 次 schedule_create，参数原样使用；'
      '现在不要执行任务内容，创建后只回一句简短确认，不要展开。\n\n'
      '${blocks.map((b) => '```json\n$b\n```').join('\n\n')}';
}

/// Seeds the missing greeting slots for [sessionId] through the existing
/// schedule pipeline and returns the slots present afterwards. Idempotent:
/// slots already in the catalog are left alone, and when all three exist
/// nothing is sent. [catalog] and [send] are the seams tests drive; the
/// real ones read `schedule/catalog` and prompt the conversation.
Future<Set<ProactiveSlot>> ensureBuiltInProactiveGreetings({
  required String sessionId,
  required String timeZone,
  required Future<List<ScheduleTask>> Function() catalog,
  required Future<void> Function(String request) send,
  Duration timeout = const Duration(minutes: 2),
  Duration poll = const Duration(seconds: 4),
}) async {
  var present = seededProactiveSlots(await catalog(), sessionId);
  final missing = [
    for (final slot in ProactiveSlot.values)
      if (!present.contains(slot)) slot,
  ];
  if (missing.isEmpty) return present;
  await send(proactiveSeedRequest(missing, timeZone: timeZone));
  final deadline = DateTime.now().add(timeout);
  while (present.length < ProactiveSlot.values.length && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(poll);
    present = seededProactiveSlots(await catalog(), sessionId);
  }
  return present;
}

/// [ensureBuiltInProactiveGreetings] on a live [client]: catalog reads plus
/// one prompt into the Agent's main chat. Best-effort by design — callers
/// fire and forget; a failure leaves the room usable and the next fresh
/// room tries again.
Future<Set<ProactiveSlot>> seedBuiltInProactiveGreetings(
  DshClient client, {
  required String sessionId,
  required String timeZone,
}) => ensureBuiltInProactiveGreetings(
  sessionId: sessionId,
  timeZone: timeZone,
  catalog: client.scheduleCatalog,
  send: (request) => client.prompt(sessionId, request, timeZone: timeZone),
);
