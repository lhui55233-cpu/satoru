// What a conversation is set to right now: its permission preset, whether
// plan mode is on, and the agent preset it was started with. Read from the open chat's own log (the snapshot's
// projections, then any `permission/preset` / `plan/mode` events after them),
// so the composer's permission pill and the ＋ panel need no extra request.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_mode.dart';
import 'chat_state.dart';

/// A conversation's preset and plan mode, as its log has them.
class SessionModes {
  const SessionModes({this.preset, this.plan = false, this.agentPreset});

  static const unknown = SessionModes();

  /// `read-only`, `workspace-write`, `auto`, `danger-full-access`, `custom`;
  /// null until the log or the snapshot says.
  final String? preset;

  /// Plan mode is effectively on: logged active, or a mid-turn selection
  /// queued to apply at the next step.
  final bool plan;

  /// The agent preset's id, from the snapshot; null until it says.
  final String? agentPreset;

  /// Looser than 工作区内修改: the pill above the composer says so.
  bool get risky => preset == 'danger-full-access' || preset == 'auto';

  @override
  bool operator ==(Object other) =>
      other is SessionModes && other.preset == preset && other.plan == plan && other.agentPreset == agentPreset;

  @override
  int get hashCode => Object.hash(preset, plan, agentPreset);
}

/// Plan state as the engine's projection folds it: [active] is logged, a
/// selection made mid-turn sits in [wanted] (or a still-running command)
/// until the next step commits it. The switch must show the effective
/// selection — showing only [active] reads "off" while a pending entry is
/// queued to turn plan mode on at the next step, and tapping then re-sends
/// `/plan` instead of cancelling it.
class _PlanFold {
  _PlanFold(this.active, this.wanted);
  bool active;
  bool? wanted;
  String? _runningId;
  bool? _runningWanted;

  bool get effective => _runningWanted ?? wanted ?? active;

  void apply(SessionLogEvent event) {
    switch (event) {
      case UnknownEvent(type: 'plan/mode', :final data):
        active = data['active'] == true;
        wanted = null;
      case UnknownEvent(type: 'command/run', :final data)
          when data['name'] == 'plan' && data['args'] is String:
        _runningId = data['commandId'] as String?;
        _runningWanted = (data['args'] as String).trim() != 'off';
      case UnknownEvent(type: 'command/done', :final data) when data['commandId'] == _runningId:
        if (data['kind'] == 'success') {
          wanted = _runningWanted != active ? _runningWanted : null;
        }
        _runningId = null;
        _runningWanted = null;
      default:
        break;
    }
  }
}

final _modesCache =
    Expando<
      ({int epoch, int asOfSeq, String? basePreset, bool baseActive, bool basePending, int? lastSeq, String? preset, _PlanFold plan})
    >('sessionModes');

/// Folds [projections] and the [events] logged after them.
SessionModes foldSessionModes(SessionProjections projections, Iterable<SessionLogEvent> events) {
  final basePreset = projections.permissionPreset;
  final planValue = projections.values['plan'];
  final baseActive = planValue is Map && planValue['active'] == true;
  final basePending = planValue is Map && planValue['pending'] == true;
  _PlanFold basePlan() => _PlanFold(baseActive, basePending ? !baseActive : null);
  if (events is SessionLogView) {
    final cached = _modesCache[events];
    final bool incremental =
        cached != null &&
        cached.epoch == events.epoch &&
        cached.asOfSeq == projections.asOfSeq &&
        cached.basePreset == basePreset &&
        cached.baseActive == baseActive &&
        cached.basePending == basePending;
    var preset = incremental ? cached.preset : basePreset;
    final plan = incremental ? cached.plan : basePlan();
    var lastSeq = incremental ? cached.lastSeq : null;
    final fromSeq = lastSeq ?? projections.asOfSeq;
    for (final event in events.eventsAfter(fromSeq)) {
      lastSeq = event.seq;
      if (event is PermissionPresetChangedEvent && event.preset.isNotEmpty) preset = event.preset;
      plan.apply(event);
    }
    _modesCache[events] = (
      epoch: events.epoch,
      asOfSeq: projections.asOfSeq,
      basePreset: basePreset,
      baseActive: baseActive,
      basePending: basePending,
      lastSeq: lastSeq,
      preset: preset,
      plan: plan,
    );
    return SessionModes(preset: preset, plan: plan.effective, agentPreset: projections.agentPreset);
  }
  var preset = basePreset;
  final plan = basePlan();
  for (final event in events) {
    if (event.seq <= projections.asOfSeq) continue;
    if (event is PermissionPresetChangedEvent && event.preset.isNotEmpty) preset = event.preset;
    plan.apply(event);
  }
  return SessionModes(preset: preset, plan: plan.effective, agentPreset: projections.agentPreset);
}

/// [SessionModes] of an open conversation; recomputed whenever its log
/// changes, and only notifies when the answer does. The turns are traced
/// afresh exactly when the log changes; the items also change with every
/// streamed delta.
final sessionModesProvider = Provider.autoDispose.family<SessionModes, String>((ref, sessionId) {
  ref.watch(chatProvider(sessionId).select((s) => s.turns));
  final chat = ref.read(chatProvider(sessionId).notifier);
  return foldSessionModes(chat.projections, chat.events);
});

/// 显示层唯一的 Chat/Work 判断:本对话定死的 Agent 预设说了算(老对话
/// 模式定死,切开关不改它);预设还没读到/未知预设/新对话时用记住的
/// 模式,不默认判 Work。
final isChatModeProvider = Provider.autoDispose.family<bool, String?>((ref, sessionId) {
  if (sessionId != null) {
    final preset = ref.watch(sessionModesProvider(sessionId).select((m) => m.agentPreset));
    final known = ChatMode.knownFromPreset(preset);
    if (known != null) return known == ChatMode.chat;
  }
  return ref.watch(chatModeProvider) == ChatMode.chat;
});
