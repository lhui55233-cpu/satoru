// Built-in proactive greetings: every newly set-up Agent (a fresh character
// room) quietly carries three daily schedule tasks — morning, noon, evening
// — that prompt the Agent to speak first in its main chat. They are built
// in, not user automation: no entry in the automation list, no time editor,
// no switches. Creation goes straight through the Host `schedule/create`
// RPC with target {kind: session, sessionId: main}: no setup turn ever
// enters the conversation log/context. Delivery is the Host's schedule
// inbox into the same conversation.

import 'dart:async';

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
    // Only target.sessionId counts (ScheduleTask.sessionId is derived from
    // it for target tasks); involvedSessionIds is delivery history, not
    // binding, and must not make another chat's greeting look seeded here.
    if (task.active && task.sessionId == sessionId) ?proactiveSlotOf(task),
};

/// Same-slot duplicates on the main chat beyond the first active copy.
List<ScheduleTask> duplicateProactiveGreetings(Iterable<ScheduleTask> tasks, String sessionId) {
  final seen = <ProactiveSlot>{};
  final duplicates = <ScheduleTask>[];
  for (final task in tasks) {
    if (!task.active || task.sessionId != sessionId) continue;
    final slot = proactiveSlotOf(task);
    if (slot != null && !seen.add(slot)) duplicates.add(task);
  }
  return duplicates;
}

/// First line of the setup message. The Host has no hidden prompt channel,
/// so seeding lands in the log as an ordinary user message; this marker is
/// how every chat surface knows to keep the whole setup turn out of sight.
const builtInSetupMarker = '[satoru-builtin-setup]';

/// Whether [text] is an old built-in setup message (seeding no longer
/// sends one), including copies seeded before the marker existed.
bool isBuiltInSetupMessage(String text) =>
    text.startsWith(builtInSetupMarker) ||
    (text.startsWith('内置设置：请依次调用') && text.contains('schedule_create') && text.contains('[satoru-builtin-proactive:'));

/// Built-in greetings bound to a conversation other than [sessionId]:
/// leftovers from a previous main chat or a character room. They keep
/// firing into a chat she no longer sees as her main one, so seeding the
/// unique main pauses them (never deletes: the task stays, inactive).
List<ScheduleTask> strayProactiveGreetings(Iterable<ScheduleTask> tasks, String sessionId) => [
  for (final task in tasks)
    if (task.active && isBuiltInProactive(task) && task.sessionId != sessionId) task,
];

/// Seeds missing slots directly via [create] (schedule/create RPC with
/// target session), pauses strays and same-slot duplicates, returns slots
/// present afterwards. No prompt is sent into any conversation, so no
/// seed turn pollutes context. [catalog]/[create]/[pause] are test seams.
Future<Set<ProactiveSlot>> ensureBuiltInProactiveGreetings({
  required String sessionId,
  required String timeZone,
  required Future<List<ScheduleTask>> Function() catalog,
  required Future<void> Function(ProactiveSlot slot) create,
  Future<void> Function(ScheduleTask task)? pause,
}) async {
  final existing = await catalog();
  if (pause != null) {
    for (final task in [
      ...strayProactiveGreetings(existing, sessionId),
      ...duplicateProactiveGreetings(existing, sessionId),
    ]) {
      try {
        await pause(task);
      } on Object {
        // One stubborn stray/duplicate must not block seeding the main chat.
      }
    }
  }
  var present = seededProactiveSlots(existing, sessionId);
  for (final slot in ProactiveSlot.values) {
    if (present.contains(slot)) continue;
    await create(slot);
  }
  present = seededProactiveSlots(await catalog(), sessionId);
  return present;
}

/// Pauses every active built-in greeting bound to [sessionId] (main unset /
/// deleted / archived). Never deletes.
Future<void> pauseBuiltInProactiveGreetings(DshClient client, {required String sessionId}) async {
  final tasks = await client.scheduleCatalog();
  for (final task in tasks) {
    if (task.active && isBuiltInProactive(task) && task.sessionId == sessionId) {
      try {
        await client.setScheduleActive(task, false);
      } on Object {
        // Best-effort pause; next ensure retries.
      }
    }
  }
}

/// Hard-deletes built-in greetings bound to [sessionId]. Pausing is not
/// enough before permanent session deletion: the engine's deletion seam
/// refuses (session-related) while any schedule task still references the
/// session, paused or not — which made the main chat undeletable. Only
/// built-in greetings are removed; user automation is never touched.
List<ScheduleTask> builtInGreetingsBoundTo(Iterable<ScheduleTask> tasks, String sessionId) => [
  for (final task in tasks)
    if (isBuiltInProactive(task) && task.sessionId == sessionId) task,
];

Future<void> deleteBuiltInProactiveGreetings(DshClient client, {required String sessionId}) async {
  for (final task in builtInGreetingsBoundTo(await client.scheduleCatalog(), sessionId)) {
    await client.deleteSchedule(task);
  }
}

final _seedFlights = <String, Future<Set<ProactiveSlot>>>{};

/// [ensureBuiltInProactiveGreetings] on a live [client], single-flight per
/// client+session: concurrent ensures join one flight instead of racing
/// duplicate creates. Best-effort; failure leaves the room usable.
Future<Set<ProactiveSlot>> seedBuiltInProactiveGreetings(
  DshClient client, {
  required String sessionId,
  required String timeZone,
}) {
  final key = '${identityHashCode(client)}:$sessionId';
  final flying = _seedFlights[key];
  if (flying != null) return flying;
  late final Future<Set<ProactiveSlot>> flight;
  flight =
      ensureBuiltInProactiveGreetings(
        sessionId: sessionId,
        timeZone: timeZone,
        catalog: client.scheduleCatalog,
        create: (slot) async {
          await client.createSchedule(
            title: slot.title,
            prompt: slot.prompt,
            timing: slot.timing(timeZone),
            targetSessionId: sessionId,
          );
        },
        pause: (task) async {
          await client.setScheduleActive(task, false);
        },
      ).whenComplete(() {
        if (identical(_seedFlights[key], flight)) _seedFlights.remove(key);
      });
  _seedFlights[key] = flight;
  return flight;
}
