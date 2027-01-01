import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:clock/clock.dart' show clock;
import 'package:crypto/crypto.dart' show sha256;
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show RemoteHostSession, RemoteRpcException, RemoteTunnelCarrier;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../diagnostics/app_error_log.dart';
import '../l10n/l10n.dart';
import 'approval_policy.dart';
import 'attachments.dart';
import 'branch_origin_state.dart';
import 'browser_agent_state.dart';
import 'chat_error_text.dart';
import 'chat_send_queue.dart';
import 'companion_lane.dart';
import 'connection_state.dart';
import 'dsh_control_state.dart';
import 'hosts_state.dart';
import 'main_session_state.dart';
import 'memory_goals.dart';
import 'models_state.dart';
import 'notify_state.dart' show appForegroundProvider, callChatProvider, chatAlertsProvider;
import 'read_web_state.dart';
import 'reply_versions_state.dart';
import 'proactive_greetings.dart' show seedBuiltInProactiveGreetings;
import 'run_pulse.dart';
import 'turn_failure_text.dart' show isDisconnectedFailure;
import 'session_detail_state.dart';
import 'settings_state.dart' show settingsProvider;
import 'talk_days_state.dart';
import 'time_zones.dart' show detectDeviceTimeZone;
import 'vision_describe.dart';

part 'chat_compaction.dart';

/// How a message sent while a turn is running reaches the agent.
enum SendMode {
  /// The ordinary send: idle starts a turn; while one runs it joins it
  /// mid-turn (like [steer]), so the agent reads it at its next step
  /// without waiting for the turn to finish.
  now,

  /// Joins the running turn at its next step; the work goes on (DSH `steer`).
  steer,

  /// Waits for the running turn to finish (DSH `queue`).
  queue,

  /// Stops the running turn, then starts a new one with this message.
  interrupt,
}

/// Where the Host holds a prompt before it enters the transcript.
enum InboxSlot {
  /// `next-step`: picked up by the running turn at its next step.
  nextStep,

  /// `next-turn`: waits for the running turn to end.
  nextTurn,
}

/// `source.kind`s DSH puts in an agent inbox on its own, through
/// `agent.inject` / `steer` / `followup`: context for the model that the
/// next turn takes along. DSH Web leaves them out of the chat (it shows only
/// `user` interjections), and the transcript hides them once they land, so
/// they are not drawn while they wait either. `tool-jobs` is not one of them:
/// it has its own quiet row ([PendingPrompt.isBackgroundTask]). A source the
/// app does not know keeps the ordinary waiting bubble, and so does a human
/// source (`user`, `sdk-user`): only the known synthetic kinds below hide.
const engineNoteSources = {
  // dsh-session-auto-resume: the English continuation request after a Host
  // restart ("The Harness was restarted..."), sent by followup to resume
  // interrupted work. It stays in the model context and the session log;
  // only the chat rendering hides it.
  'session-auto-resume',
  // dsh-go-bridge: turn-continuation 自动续跑、steer-reply 干活时插话
  // 「先回一句再继续原活」提醒,都是给模型的合成话,不上屏。
  'turn-continuation',
  'steer-reply',
  companionReplySource,
  // dsh-user-approval: 「权限」 switched (ApprovalService.setPolicy).
  'user-approval',
  // dsh-plan-mode: plan mode switched on or off (form `notice`).
  'plan-mode',
  // dsh-working-directory: the working directory changed.
  'working-directory',
  // dsh-cordis-host-runner: a plugin run's outcome, or a failure after it.
  'cordis-host-runner',
  // dsh-subagent: a subagent finished (form `notice`).
  'subagent-settled',
  // dsh-subagent, agent team: a message from another agent (form `relay`);
  // `team-message` is the older team relay ([TeamMessage.fromEvent]).
  'agent-message',
  'team-message',
  // dsh-goal-round-driver: the next round toward a goal.
  'goal',
  // dsh-schedule: a reminder came due.
  'schedule',
  // dsh-user-questions: the answer to a question, shown on its card.
  'user-question-reply',
  // dsh-tool-goal, dsh-tools / dsh-spill-policy: context a tool call left
  // for the next step.
  'tool-goal',
  'ptc-mode',
  // Context assembly and reminders the engine injects on its own: agent
  // instructions, runtime/time context, skill and tool catalogs, model
  // selection, compaction checkpoints, referenced sessions/plugins/skills,
  // action-card status, computer-use activity, and the reminder family.
  // Most never sit in the inbox, but if one does it is still nobody's
  // message; the landed copy is already hidden by the transcript.
  'agent-instructions',
  'runtime-context',
  'time-context',
  'skill-catalog',
  'skill-invocation',
  'tool-registry',
  'model-selection',
  'compact-checkpoint',
  'session-reference',
  'plugin-reference',
  'action-cards',
  'cua-activity',
  'cua-held-inputs',
  'cua-inputs-released',
  'repeat-tool-reminder',
  'todo-reminder',
  'timeline-priority',
};

/// A prompt the transcript has not echoed yet: sent from this device, or seen
/// waiting in the agent inbox (sent elsewhere, or before the app restarted).
///
/// DSH only writes `user/message` once the prompt leaves the Agent inbox, which
/// is immediate when idle but waits for the running turn when queued. The chat
/// shows these as optimistic bubbles until the matching [UserChatItem]
/// (same `requestId`) arrives.
class PendingPrompt {
  const PendingPrompt({
    required this.requestId,
    required this.text,
    required this.time,
    this.mode = SendMode.now,
    this.attachments = const [],
    this.inboxId,
    this.slot,
    this.resendable = true,
    this.sourceKind = 'user',
    this.sourceForm,
    this.failureSeq,
  });

  final String requestId;
  final String text;
  final DateTime time;
  final SendMode mode;

  /// What was attached, shown from local bytes until DSH echoes the message.
  final List<DraftAttachment> attachments;

  /// The inbox item id once the Host reports it (for `session/updateQueue`).
  final String? inboxId;

  /// Where the Host holds it now; null before the Host reports it.
  final InboxSlot? slot;

  /// Its whole content is at hand, so it can be taken out of the inbox and
  /// sent again (「立即发送」): sent from here, or plain text sent elsewhere.
  final bool resendable;

  /// Host producer metadata, independent of the message's role or text.
  /// Local optimistic prompts keep the human default; unknown Host sources
  /// retain their existing pending behavior.
  final String sourceKind;
  final String? sourceForm;

  /// A claimed submission ended without an echo or a restored inbox item.
  /// Keep its local bytes editable on older Hosts instead of losing them.
  final int? failureSeq;
  bool get failed => failureSeq != null;

  bool get isBackgroundTask => sourceKind == 'tool-jobs';

  /// Context DSH put in the inbox for the model ([engineNoteSources]), not
  /// the person's words: it never shows in the chat and is never moved.
  bool get isEngineNote => engineNoteSources.contains(sourceKind);

  /// Written by DSH, not the person: nothing may send, steer or withdraw it.
  bool get isAutomatic => isBackgroundTask || isEngineNote;

  /// Waiting for the running turn to end.
  bool get queued => slot == InboxSlot.nextTurn || (slot == null && mode == SendMode.queue);

  PendingPrompt withMode(SendMode mode) => PendingPrompt(
    requestId: requestId,
    text: text,
    time: time,
    mode: mode,
    attachments: attachments,
    inboxId: inboxId,
    slot: slot,
    resendable: resendable,
    sourceKind: sourceKind,
    sourceForm: sourceForm,
    failureSeq: failureSeq,
  );

  /// The same input under another request id: sent again, it is a new one.
  PendingPrompt withRequestId(String requestId) => PendingPrompt(
    requestId: requestId,
    text: text,
    time: time,
    mode: mode,
    attachments: attachments,
    inboxId: inboxId,
    slot: slot,
    resendable: resendable,
    sourceKind: sourceKind,
    sourceForm: sourceForm,
    failureSeq: failureSeq,
  );

  PendingPrompt failedAt(int seq, {String? editedText}) => PendingPrompt(
    requestId: requestId,
    text: editedText ?? text,
    time: time,
    mode: mode,
    attachments: attachments,
    resendable: resendable,
    sourceKind: sourceKind,
    sourceForm: sourceForm,
    failureSeq: seq,
  );

  /// Equal prompts publish as equal lists, so the chat keeps its rows (see
  /// `ChatRowsCache`) while a reply streams with messages waiting.
  @override
  bool operator ==(Object other) =>
      other is PendingPrompt &&
      other.requestId == requestId &&
      other.text == text &&
      other.time == time &&
      other.mode == mode &&
      _sameAttachments(other.attachments, attachments) &&
      other.inboxId == inboxId &&
      other.slot == slot &&
      other.resendable == resendable &&
      other.sourceKind == sourceKind &&
      other.sourceForm == sourceForm &&
      other.failureSeq == failureSeq;

  @override
  int get hashCode =>
      Object.hash(requestId, text, time, mode, inboxId, slot, resendable, sourceKind, sourceForm, failureSeq);

  static bool _sameAttachments(List<DraftAttachment> a, List<DraftAttachment> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  PendingPrompt placed(String? inboxId, InboxSlot? slot, {MessageSource? source}) => PendingPrompt(
    requestId: requestId,
    text: text,
    time: time,
    mode: mode,
    attachments: attachments,
    inboxId: inboxId,
    slot: slot,
    resendable: resendable,
    sourceKind: source?.kind ?? sourceKind,
    sourceForm: source == null
        ? sourceForm
        : switch (source.raw['form']) {
            final String form => form,
            _ => null,
          },
  );
}

/// One slash command run in this session: the durable `command/run` +
/// `command/done` pair, or a local execution still waiting for them.
class CommandNotice {
  const CommandNotice({
    required this.id,
    required this.name,
    this.args,
    this.seq,
    this.done = false,
    this.success = true,
    this.text,
  });

  /// DSH `commandId`, or `local-N` until the Host answers.
  final String id;

  /// Registered command name without the slash (`compact`).
  final String name;

  /// Verbatim input after the name (may start with whitespace).
  final String? args;

  /// Seq of `command/run`; null while only known locally.
  final int? seq;
  final bool done;
  final bool success;

  /// The handler's result text (English from DSH's built-in commands).
  final String? text;

  String get key => 'cmd$id';

  /// `/name args` as typed.
  String get line {
    final rest = args?.trim() ?? '';
    return rest.isEmpty ? '/$name' : '/$name $rest';
  }

  CommandNotice copyWith({String? name, String? args, int? seq, bool? done, bool? success, String? text}) =>
      CommandNotice(
        id: id,
        name: name ?? this.name,
        args: args ?? this.args,
        seq: seq ?? this.seq,
        done: done ?? this.done,
        success: success ?? this.success,
        text: text ?? this.text,
      );
}

/// Render state for one session's conversation.
class ChatState {
  const ChatState({
    this.items = const [],
    this.running = false,
    this.streamLost = false,
    this.syncing = false,
    this.resyncing = false,
    this.stopping = false,
    this.title,
    this.approvals = const [],
    this.questions = const [],
    this.hasMoreHistory = false,
    this.loading = true,
    this.loadingOlder = false,
    this.error,
    this.errorDetail,
    this.syncError,
    this.defaultModelSaveFailed = false,
    this.notice,
    this.connection,
    this.model,
    this.pending = const [],
    this.autoApprove = false,
    this.autoAnswered = const {},
    this.commands = const [],
    this.turns = const [],
    this.todos,
    this.goal,
    this.conversationContinuation,
    this.clockSkew = Duration.zero,
    this.isBranch = false,
    this.branchParentId,
    this.forkBoundarySeq,
  });

  final List<ChatItem> items;
  final bool running;

  /// The live stream ended with an error; what is shown stays until the next
  /// snapshot.
  final bool streamLost;

  /// Retained content is readable, but a current complete follow snapshot
  /// has not yet been applied. This is independent of mux connectivity.
  final bool syncing;
  final bool resyncing;
  bool get controlReady => !syncing && !streamLost;

  /// Stop was asked for and the turn has not ended yet.
  final bool stopping;
  final String? title;
  final List<ApprovalRequest> approvals;
  final List<UserQuestionRequest> questions;
  final bool hasMoreHistory;
  final bool loading;
  final bool loadingOlder;
  final String? error;

  /// The raw error behind [error], folded under its banner for a person to
  /// read or copy into a report; null when the wording says it all.
  final String? errorDetail;

  /// The current history follow failure, separate from action errors.
  final String? syncError;

  /// The session model changed, but remembering it for new chats failed.
  /// Independent of transient send/sync errors; only explicit dismissal or a
  /// later saved/skipped acknowledgement clears it.
  final bool defaultModelSaveFailed;

  /// Something worth knowing that isn't a failure (e.g. images went as files
  /// because the model reads text only). Shown like [error], in info colours.
  final String? notice;
  final DshConnectionState? connection;

  /// Model the next request uses (latest `model/selection`, else the
  /// session projection). Null until the session reports one.
  final ModelSelection? model;

  /// Prompts sent from here and not yet echoed by the transcript.
  final List<PendingPrompt> pending;

  /// "本对话都允许": this client answers every approval of the session with
  /// allow-once as soon as it arrives. In memory only (reset on app restart).
  final bool autoApprove;

  /// Approval event ids this client has auto-allowed and that are still
  /// pending on the Host; the UI hides their cards (the call simply runs).
  final Set<String> autoAnswered;

  /// Slash commands of this session, durable ones in seq order, then local.
  final List<CommandNotice> commands;

  /// Where each loaded turn's time went (see [traceTurns]); the last one is
  /// open while a turn runs.
  final List<TurnTrace> turns;

  /// The session's todo list (the `todos` projection: the latest
  /// `todo/write`, cleared when the next turn starts), null when it has none.
  final List<TodoItem>? todos;

  /// The session's long-term goal (the `goal` projection), null when it has
  /// none.
  final GoalProjection? goal;

  /// Live Host eligibility for continuing a failed turn; absent while syncing.
  final int? conversationContinuation;

  /// Device clock minus Host clock, estimated from live events (zero on the
  /// on-device engine). Live timers subtract it from `DateTime.now()`.
  final Duration clockSkew;

  /// This conversation is a confirmed fork: seeded history plus parent
  /// evidence (the engine's `parentSession`, or the shell's local
  /// child→parent record from its own fork). `isSeeded` alone is not
  /// proof — seeded ordinary sessions exist, and keying off it hid their
  /// whole history behind the branch hint. No evidence, no hiding.
  final bool isBranch;

  /// The conversation this one branched from, when the header names one
  /// (side conversations do; plain branches do not).
  final String? branchParentId;

  /// Where the fork's copied history ends in the loaded log (see
  /// [ChatTranscript.forkBoundarySeq]). The copied prefix remains model
  /// context; the list renders only what came after it. Null until a loaded
  /// window reaches the boundary.
  final int? forkBoundarySeq;

  /// The running turn's trace; null when idle.
  TurnTrace? get runningTurn {
    final last = turns.isEmpty ? null : turns.last;
    return running && last != null && last.running ? last : null;
  }

  /// The first approval waiting on the person (auto-allowed ones run).
  ApprovalRequest? get openApproval => approvals.where((a) => !autoAnswered.contains(a.eventId)).firstOrNull;

  /// The open question when exactly one request asks exactly one: what is
  /// typed in the composer answers it.
  UserQuestionRequest? get singleQuestion => switch (questions) {
    [final request] when request.questions.length == 1 => request,
    _ => null,
  };

  ChatState copyWith({
    bool? running,
    bool? streamLost,
    bool? syncing,
    bool? resyncing,
    bool? stopping,
    bool? loading,
    bool? loadingOlder,
    String? error,
    String? errorDetail,
    bool clearError = false,
    String? syncError,
    bool clearSyncError = false,
    bool? defaultModelSaveFailed,
    String? notice,
    bool clearNotice = false,
    ModelSelection? model,
    List<PendingPrompt>? pending,
    bool? autoApprove,
    Set<String>? autoAnswered,
    List<CommandNotice>? commands,
    int? conversationContinuation,
    bool clearConversationContinuation = false,
  }) => ChatState(
    items: items,
    running: running ?? this.running,
    streamLost: streamLost ?? this.streamLost,
    syncing: syncing ?? this.syncing,
    resyncing: resyncing ?? this.resyncing,
    stopping: stopping ?? this.stopping,
    title: title,
    approvals: approvals,
    questions: questions,
    hasMoreHistory: hasMoreHistory,
    loading: loading ?? this.loading,
    loadingOlder: loadingOlder ?? this.loadingOlder,
    error: clearError ? null : (error ?? this.error),
    // A new error brings its own detail, or none.
    errorDetail: clearError ? null : (error != null ? errorDetail : this.errorDetail),
    syncError: clearSyncError ? null : (syncError ?? this.syncError),
    defaultModelSaveFailed: defaultModelSaveFailed ?? this.defaultModelSaveFailed,
    notice: clearNotice ? null : (notice ?? this.notice),
    connection: connection,
    model: model ?? this.model,
    pending: pending ?? this.pending,
    autoApprove: autoApprove ?? this.autoApprove,
    autoAnswered: autoAnswered ?? this.autoAnswered,
    commands: commands ?? this.commands,
    turns: turns,
    todos: todos,
    goal: goal,
    conversationContinuation: clearConversationContinuation
        ? null
        : (conversationContinuation ?? this.conversationContinuation),
    clockSkew: clockSkew,
    isBranch: isBranch,
    branchParentId: branchParentId,
    forkBoundarySeq: forkBoundarySeq,
  );
}

/// Folds `DshClient.watch(sessionId)` into [ChatState] through [ChatTranscript].
class ChatController extends Notifier<ChatState> {
  final _interactions = <Object, bool Function()>{};

  /// Only conversation screens own interaction leases. Acquiring or regaining
  /// one never replaces the data follow or retires a first message's wait.
  void Function() beginInteraction(bool Function() allowed) {
    final token = Object();
    _interactions[token] = allowed;
    _activateInteraction();
    return () => _interactions.remove(token);
  }

  void _activateInteraction() {
    final client = _client;
    final epoch = _followEpoch;
    if (client == null || epoch == null || !_synchronized || !_activationAllowed) return;
    final listener = _listenOwner;
    unawaited(
      client.activateSessionForInteraction(
        sessionId,
        epoch: epoch,
        allowed: () =>
            ref.mounted && identical(listener, _listenOwner) && identical(client, _client) && _activationAllowed,
      ),
    );
  }

  bool get _activationAllowed => _interactions.values.any((allowed) => allowed());

  ChatController(this.sessionId);

  final String sessionId;
  final ChatTranscript _transcript = ChatTranscript(
    projectNotice: (event) => companionReply(event.message, seq: event.seq, time: event.time),
  );
  Map<String, ApprovalRequest>? _approvalsMap;
  List<ApprovalRequest> _approvalsList = const [];
  Map<String, UserQuestionRequest>? _questionsMap;
  List<UserQuestionRequest> _questionsList = const [];
  StreamSubscription<DshEvent>? _sub;
  StreamSubscription<DshConnectionState>? _states;
  Timer? _flush;
  Timer? _stopTimeout;
  _ChatOperation? _stoppingOperation;
  bool _dirty = false;
  ModelSelection? _model;
  Object? _modelChange;
  int _modelSeq = -1;
  ModelSelection? _pendingLocalModel;
  bool _defaultModelSaveFailed = false;
  int? _conversationContinuation;
  Object? _historyRead;
  Object? _gapFill;
  List<PendingPrompt> _pending = const [];

  /// When this device first saw each inbox item it did not send: a waiting
  /// prompt keeps one time across publishes (and so stays equal).
  final _inboxSeen = <String, DateTime>{};

  /// Prompts removed elsewhere or consumed by a finished turn: dropped at
  /// the next publish unless they are back by then (「改为步间带上」 removes,
  /// then adds).
  final _withdrawn = <String>{};

  /// Observed inbox claims, keyed by request identity and durable sequence.
  /// A pre-step hook may consume input without writing a user/message echo.
  final _claimedAt = <String, int>{};
  final _retryingFailed = <String>{};

  /// Sends still waiting for the Host to answer the prompt RPC. A prompt
  /// here may well have landed; anything else with no inbox slot after a
  /// fresh baseline did not.
  final _delivering = <String>{};

  /// Our prompts taken out of the inbox to be sent again ([_takeOut]): their
  /// bubbles stay, as 「发送中」, until they are back.
  final _moving = <String, _ChatOperation>{};
  var _stopAttempt = 0;
  Object _listenOwner = Object();
  Object _syncScope = Object();
  ChatSendQueue _sendQueue = ChatSendQueue();
  SessionFollowEpoch? _followEpoch;
  MuxGeneration? _snapshotGeneration;
  SessionSnapshotEvent? _followSnapshot;
  bool _synchronized = false;
  bool _watchEnded = false;

  /// One automatic re-watch after `session/not-found`: an engine restart or
  /// reconnect can report it for a session that still exists, and believing
  /// it at once used to drop the person into a blank new chat and overwrite
  /// the last-session slot. Reset by every applied snapshot.
  bool _notFoundRetried = false;
  Timer? _notFoundRetry;
  Completer<bool> _syncReady = Completer<bool>();
  Future<bool>? _resyncFuture;
  Object? _resyncOwner;
  bool _autoApprove = false;
  Set<String> _autoAnswered = const {};
  final _manualControls = <String>{};
  final _claimedControls = <String>{};
  HostRef? _approvalHost;
  Object _approvalScope = Object();
  final _commands = CommandLog();
  _RemoteCompaction? _compaction;
  var _localCommands = 0;

  /// A send whose outcome is unknown (the connection dropped mid-call).
  /// Retrying its draft reuses the request id, which DSH dedups; on iOS a
  /// replacement attachment is a new submission even with the same name.
  ({String content, String requestId})? _unsettled;

  /// Device minus Host clock; null until a live event was seen (and always
  /// null on the on-device engine, which shares the clock).
  Duration? _skew;
  bool _sameClock = false;

  DshClient? get _client {
    final conn = ref.read(activeConnectionProvider).value;
    return conn != null && conn.hasDsh ? conn.client : null;
  }

  bool get _canControl =>
      _synchronized && (_followEpoch?.isCurrent ?? true) && identical(_snapshotGeneration, _client?.mux.generation);

  // A Notifier survives dependency rebuilds. The captured Ref expires even
  // after A → B → A; the mux identity also changes when one client reconnects.
  // A later stop supersedes an earlier stop even within the same generation.
  bool _currentOperation(_ChatOperation operation) =>
      operation.ref.mounted &&
      identical(_client, operation.client) &&
      identical(operation.generation, operation.client.mux.generation) &&
      identical(operation.syncScope, _syncScope) &&
      _canControl &&
      (operation.stopAttempt == null || operation.stopAttempt == _stopAttempt);

  void _requireCurrent(_ChatOperation operation) {
    if (!_currentOperation(operation)) throw const _ObsoleteChatOperation();
  }

  bool _isMoving(String requestId) {
    final operation = _moving[requestId];
    return operation != null && _currentOperation(operation);
  }

  void _finishMoving(_ChatOperation operation, String requestId) {
    if (identical(_moving[requestId], operation)) _moving.remove(requestId);
  }

  /// The loaded durable log and the session header (deliverables, artifacts:
  /// see `artifacts.dart`). [ChatState.turns] changes whenever the log does.
  /// The Host's current follow window, before it is merged with retained UI history.
  SessionSnapshotEvent? get followSnapshot => _canControl ? _followSnapshot : null;

  /// Only events delivered after this baseline. A rewind can leave newer rows in the UI.
  Iterable<SessionLogEvent> get eventsAfterFollowSnapshot {
    final snapshot = followSnapshot;
    if (snapshot == null) return const [];
    return _transcript.eventsFrom(snapshot.cursor + 1).takeWhile((event) => event.seq <= _transcript.cursor);
  }

  Iterable<SessionLogEvent> get events => _transcript.events;
  SessionHeader? get header => _transcript.header;

  /// Parent recorded locally when this shell forked the conversation
  /// (plain branches name no parent in the header). Loaded async; the
  /// branch verdict republishes when it arrives.
  String? _localBranchParentId;

  /// The conversation this one branched from; subagent children keep their
  /// own parent UI and are not branches here. Seeded history without
  /// parent evidence is an ordinary conversation: show it all.
  bool get _isBranch {
    final header = _transcript.header;
    if (header == null) return false;
    return isConfirmedBranch(
      isSeeded: header.isSeeded,
      origin: header.origin,
      engineParentId: header.parentSession,
      localParentId: _localBranchParentId,
    );
  }

  String? get _branchParentId {
    if (!_isBranch) return null;
    final parent = _transcript.header!.parentSession;
    return parent == null || parent.isEmpty ? null : parent;
  }

  /// Older history worth paging for display: once the fork boundary is
  /// loaded, everything before it is inherited context the list never
  /// renders, so paging stops there instead of walking the copied prefix.
  bool get _hasMoreVisibleHistory {
    if (!_transcript.hasMoreHistory) return false;
    final boundary = _transcript.forkBoundarySeq;
    if (boundary == null || !_isBranch) return true;
    final oldest = _transcript.oldestSeq;
    return oldest == null || oldest > boundary;
  }

  /// The last snapshot's projections (permission preset, plan mode: see
  /// `session_modes.dart`); later log events override them.
  SessionProjections get projections => _transcript.projections;

  @override
  ChatState build() {
    // Session ids and consent belong to one selected Host. A dependency
    // rebuild may reuse this Notifier for an identically named session there.
    // Reconnecting to the same Host keeps the existing conversation consent.
    final host = ref.watch(activeHostProvider);
    if (_approvalHost != host) {
      // These requests belong to the previous Host, even if the new Host has
      // the same session id. A new watch replays its own mux's pending requests.
      // Retire only the local cards; do not answer or cancel the old Host's work.
      _retireHostRequests();
      _approvalHost = host;
      // The loaded log is the previous Host's conversation, even under the
      // same session id: the next snapshot replaces it, never merges.
      _transcript.expectReplacement('host changed');
      _model = null;
      _modelSeq = -1;
      _pendingLocalModel = null;
      _defaultModelSaveFailed = false;
      _approvalScope = Object();
      _autoApprove = false;
      _autoAnswered = const {};
      _manualControls.clear();
      _claimedControls.clear();
    }
    // Async continuations from the previous build no longer own these marks.
    _modelChange = null;
    _conversationContinuation = null;
    _historyRead = null;
    _moving.clear();
    _delivering.clear();
    _synchronized = false;
    _syncScope = Object();
    _sendQueue = ChatSendQueue();
    _resyncFuture = null;
    _resyncOwner = null;
    // Kept a minute after the last screen leaves (a quick switch back reuses
    // it), and as long as a turn, an unechoed prompt or auto-approve still
    // needs the stream.
    final link = ref.keepAlive();
    Timer? release;
    void releaseLater() {
      release?.cancel();
      release = Timer(const Duration(seconds: 60), () {
        if (_transcript.running || _pending.isNotEmpty || _autoApprove) {
          releaseLater();
        } else {
          link.close();
        }
      });
    }

    ref.onCancel(releaseLater);
    ref.onResume(() => release?.cancel());
    final client = ref.watch(
      activeConnectionProvider.select((c) {
        final conn = c.value;
        return conn != null && conn.hasDsh ? conn.client : null;
      }),
    );
    ref.onDispose(() {
      // Invalidation runs before a lazy rebuild replaces the still-mounted Ref.
      _modelChange = null;
      _listenOwner = Object();
      _followEpoch?.retire();
      if (!_syncReady.isCompleted) _syncReady.complete(false);
      release?.cancel();
      _notFoundRetry?.cancel();
      _flush?.cancel();
      _flush = null;
      _stopTimeout?.cancel();
      _awayTimer?.cancel();
      unawaited(_sub?.cancel());
      unawaited(_states?.cancel());
    });
    // Not connected is a screen state (the composer explains it), not an
    // error. What was loaded stays until a new snapshot replaces it.
    _compaction = null;
    _commands.removeWhere((_, command) => command is CompactNotice);
    if (client == null) return _retained(loading: false);
    if (client.carrier case final RemoteTunnelCarrier carrier) {
      _compaction = _RemoteCompaction(ref, carrier, sessionId, (notice) {
        _commands[notice.id] = notice;
        state = state.copyWith(commands: _commandList());
      });
    }
    // 设置里打开任一 AI 授权开关后,挂着的对应请求立即放行,不用重发。
    ref.listen(
      settingsProvider.select(
        (s) => (
          s.sideChatAutoAllow,
          s.browserAutoAllow,
          s.readWebAutoAllow,
          s.imageGenerateAutoAllow,
          s.fileDropAutoAllow,
          s.sessionManageAutoAllow,
        ),
      ),
      (_, _) => _retryPendingApprovals(),
    );
    _localBranchParentId = ref.read(branchOriginLinksProvider)[sessionId];
    ref.listen(branchOriginLinksProvider.select((links) => links[sessionId]), (_, parentId) {
      if (_localBranchParentId == parentId) return;
      _localBranchParentId = parentId;
      _schedule();
    });
    final continuation = sessionPanelsProvider(sessionId).select((panels) => panels.conversationContinuation);
    final continuationOwner = ref;
    ref.listen(continuation, (_, ending) {
      if (!continuationOwner.mounted || !identical(client, _client)) return;
      _conversationContinuation = ending;
      state = state.copyWith(
        conversationContinuation: _canControl ? ending : null,
        clearConversationContinuation: !_canControl || ending == null,
      );
    });
    _conversationContinuation = ref.read(continuation);
    _sameClock = ref.read(activeConnectionProvider).value!.isLocal;
    if (_sameClock) {
      _quiet = false;
    } else {
      final host = ref.read(activeHostProvider);
      bool liveNeeded() {
        if (ref.read(appForegroundProvider)) return true;
        final call = ref.read(callChatProvider);
        return call != null && call.host == host && call.sessionId == sessionId;
      }

      _onScreen(liveNeeded(), building: true);
      ref.listen(appForegroundProvider, (_, _) => _onScreen(liveNeeded()));
      ref.listen(callChatProvider, (_, _) => _onScreen(liveNeeded()));
    }
    // Token speed and compaction for the activity pill (see run_pulse.dart).
    final pulse = ref.watch(runPulseProvider(sessionId));
    _listen(client, pulse, building: true);
    // The stream gives up after a long outage: follow again once reconnected.
    final buildOwner = ref;
    _states = client.mux.states.listen((connection) {
      if (!buildOwner.mounted || !identical(client, _client)) return;
      if (connection != DshConnectionState.connected) {
        _markSyncing();
        _compaction?.disconnected();
      }
      final stopping = _stoppingOperation;
      if (stopping != null && !_currentOperation(stopping)) _endStopping();
      if (connection == DshConnectionState.connected && _watchEnded) {
        _listen(client, pulse);
      }
    });
    return _retained(loading: _transcript.items.isEmpty);
  }

  /// How long the app may be out of sight before a running conversation on a
  /// remote host stops streaming tokens ([_quiet]).
  static const quietAfter = Duration(seconds: 30);
  Timer? _awayTimer;
  bool _awayLong = false;

  /// Remote hosts relay every streamed token as a frame of its own. While
  /// the app has been out of sight for [quietAfter], a running conversation
  /// follows without them (durable events, approvals and turn ends still
  /// arrive); back on screen it takes them up again from a fresh snapshot.
  bool _quiet = false;

  void _onScreen(bool onScreen, {bool building = false}) {
    _awayTimer?.cancel();
    _awayLong = false;
    if (!onScreen) {
      _awayTimer = Timer(quietAfter, () {
        _awayLong = true;
        _quietIfRunning();
      });
    } else if (_quiet) {
      _quiet = false;
      if (!building) _relisten();
    }
  }

  void _quietIfRunning() {
    if (!_awayLong || _quiet || !ref.mounted || !_transcript.running) return;
    _quiet = true;
    _relisten();
  }

  void _relisten() {
    final client = _client;
    if (client != null) _listen(client, ref.read(runPulseProvider(sessionId)));
  }

  List<ChatItem> _mergedItems() {
    final replies = [
      for (final queued in _transcript.inbox)
        if (queued.steering) ?companionReply(queued.message),
    ];
    return replies.isEmpty ? _transcript.items : [..._transcript.items, ...replies];
  }

  /// The loaded conversation without its live parts (running, approvals,
  /// questions), across a new or a lost connection.
  ChatState _retained({required bool loading}) => ChatState(
    items: _mergedItems(),
    title: _transcript.title,
    turns: _transcript.turns,
    todos: _transcript.todos,
    goal: _transcript.goal,
    conversationContinuation: null,
    hasMoreHistory: _hasMoreVisibleHistory,
    loading: loading,
    syncing: true,
    commands: _commandList(),
    model: _model,
    defaultModelSaveFailed: _defaultModelSaveFailed,
    pending: _placePending(),
    autoApprove: _autoApprove,
    autoAnswered: _autoAnswered,
    clockSkew: _skew ?? Duration.zero,
    isBranch: _isBranch,
    branchParentId: _branchParentId,
    forkBoundarySeq: _isBranch ? _transcript.forkBoundarySeq : null,
  );

  void _markSyncing({SessionFollowEpoch? epoch, bool building = false}) {
    _followEpoch?.retire();
    _followEpoch = epoch;
    _syncScope = Object();
    _sendQueue = ChatSendQueue();
    _historyRead = null;
    _synchronized = false;
    if (_syncReady.isCompleted) _syncReady = Completer<bool>();
    _stopTimeout?.cancel();
    _stoppingOperation = null;
    if (!building) {
      state = state.copyWith(
        syncing: true,
        stopping: false,
        loadingOlder: false,
        clearSyncError: epoch != null,
        clearConversationContinuation: true,
      );
    }
  }

  /// A first prompt may arrive immediately after session/create. Wait for the
  /// real baseline with one bounded future; keep the caller's draft meanwhile.
  /// An interrupt is never queued this way (it would target an unseen turn).
  /// A retired page request must not publish a timeout notice for a newer one.
  Future<bool> waitForSync({bool Function()? isCurrent}) async {
    if (isCurrent?.call() == false) return false;
    if (_canControl) return true;
    final owner = ref;
    final client = _client;
    final listener = _listenOwner;
    if (client == null) return false;
    final ready = await _syncReady.future.timeout(const Duration(seconds: 10), onTimeout: () => false);
    if (!owner.mounted ||
        !identical(client, _client) ||
        !identical(listener, _listenOwner) ||
        isCurrent?.call() == false) {
      return false;
    }
    if (ready && _canControl) return true;
    state = state.copyWith(notice: appL10n.stateChatSyncRequired);
    return false;
  }

  /// Reopens the actual follow, even when the mux itself never disconnected.
  /// Deduplicated and bounded; only an applied fresh snapshot is success.
  Future<bool> resync() {
    if (_resyncFuture case final existing?) return existing;
    final client = _client;
    if (client == null) return Future.value(false);
    final owner = ref;
    final attempt = _resyncOwner = Object();
    _notFoundRetried = false;
    _notFoundRetry?.cancel();
    state = state.copyWith(resyncing: true);
    _listen(client, ref.read(runPulseProvider(sessionId)));
    final listener = _listenOwner;
    if (client.mux.state != DshConnectionState.connected) client.mux.reconnect();
    final ready = _syncReady.future;
    return _resyncFuture = (() async {
      try {
        return await ready.timeout(
              const Duration(seconds: 10),
              onTimeout: () {
                if (owner.mounted && identical(client, _client) && identical(listener, _listenOwner)) {
                  _listenOwner = Object();
                  _watchEnded = true;
                  _markSyncing();
                  if (!_syncReady.isCompleted) _syncReady.complete(false);
                  unawaited(_sub?.cancel());
                  state = state.copyWith(running: false, streamLost: true, loading: false);
                }
                return false;
              },
            ) &&
            owner.mounted &&
            identical(client, _client) &&
            _canControl;
      } finally {
        if (identical(_resyncOwner, attempt)) {
          _resyncOwner = null;
          _resyncFuture = null;
          if (owner.mounted && identical(client, _client)) state = state.copyWith(resyncing: false);
        }
      }
    })();
  }

  void _retireHostRequests() {
    for (final id in [..._transcript.pendingApprovals.keys, ..._transcript.pendingQuestions.keys]) {
      _transcript.apply(HostRequestCancelledEvent(id));
    }
  }

  void _listen(DshClient client, RunPulse pulse, {bool building = false}) {
    final owner = ref;
    final listener = _listenOwner = Object();
    _watchEnded = false;
    bool current() => owner.mounted && identical(listener, _listenOwner) && identical(client, _client);
    if (!_syncReady.isCompleted) _syncReady.complete(false);
    _syncReady = Completer<bool>();
    _markSyncing(building: building);
    unawaited(_sub?.cancel());
    // A new watch replays its own mux's pending requests. It cannot retract
    // cards forwarded only by the previous watch and settled while it was away.
    // Retire local cards before replay; consent and in-flight answers stay intact.
    _retireHostRequests();
    _sub = client
        .watch(
          sessionId,
          options: WatchOptions(
            assistantStream: !_quiet,
            includeSyncEvents: true,
            // The retained transcript already holds the log through its
            // cursor: a reopened watch resyncs from there (gap filled by
            // the watcher) instead of starting cold and shrinking the
            // conversation to the snapshot window.
            resumeAfterSeq: _transcript.replacementPending || _transcript.cursor < 0 ? null : _transcript.cursor,
            activate: true,
            activationAllowed: () {
              if (!current()) return false;
              return _activationAllowed;
            },
          ),
        )
        .listen(
          (event) {
            if (!current()) return;
            if (event is SessionErrorEvent) {
              // Remote hosts have no local engine log in the diagnostics ZIP.
              appErrorLog.record(AppErrorSource.session, event.message, null);
            }
            if (event is SessionSyncEvent) {
              _markSyncing(epoch: event.epoch);
              return;
            }
            if (event is ConnectionStateEvent && event.state != DshConnectionState.connected) {
              _markSyncing();
            }
            if (event is SessionSnapshotEvent) {
              if (!identical(event.followEpoch, _followEpoch) || !(event.followEpoch?.isCurrent ?? true)) return;
              // Recheck at delivery, not only when watch() emitted the frame.
              // A queued old snapshot cannot adopt a newer (or null) mux.
              if (event.followEpoch case final epoch?) {
                final generation = client.mux.generation;
                if (generation == null || !identical(epoch.generation, generation)) return;
              }
            }
            _trackClock(event);
            pulse.observe(event, skew: _sameClock ? Duration.zero : _skew);
            _trackModel(event);
            _trackCommands(event);
            final reconcile =
                (event is InboxSplicedEvent && event.seq > _transcript.cursor) ||
                (event is SessionSnapshotEvent && event.isResync);
            final before = reconcile ? _inboxIds() : const <String>{};
            if (event is SessionSnapshotEvent) _trackSnapshotClaims(event.events);
            final changed = _transcript.apply(event);
            if (_awayLong && !_quiet && _transcript.running) scheduleMicrotask(_quietIfRunning);
            if (reconcile) {
              final removed = before.difference(_inboxIds());
              if (event is InboxSplicedEvent && !event.canceled) {
                for (final prompt in _pending) {
                  if (removed.contains(prompt.requestId)) _claimedAt[prompt.requestId] = event.seq;
                }
              } else if (event is! SessionSnapshotEvent) {
                _withdrawn.addAll(removed);
              }
              // A restored claim is waiting again, not a failed submission.
              // The recovery splice can arrive before or after turn/end.
              final inbox = {for (final q in _transcript.inbox) ?q.requestId: q};
              _claimedAt.removeWhere((id, _) => inbox.containsKey(id));
              _withdrawn.removeAll(inbox.keys);
              final restored = event is InboxSplicedEvent
                  ? {for (final message in event.inserted) ?message.source.requestId}
                  : inbox.keys.toSet();
              _pending = List.unmodifiable([
                for (final prompt in _pending)
                  if (prompt.failed && restored.contains(prompt.requestId))
                    // Keep local prompts unplaced: _placePending derives the
                    // current inbox slot, or hides it while a move is in flight.
                    prompt.placed(null, null)
                  else
                    prompt,
              ]);
            }
            // A plugin may deliberately consume input without a user echo.
            // Only failed/cancelled claims need the older-Host recovery card.
            final endings = switch (event) {
              final TurnEndedEvent end => [end],
              SessionSnapshotEvent(:final events) =>
                events.whereType<TurnEndedEvent>().toList()..sort((a, b) => a.seq.compareTo(b.seq)),
              _ => <TurnEndedEvent>[],
            };
            for (final end in endings) {
              _settleClaims(end);
            }
            // A live turn cut mid-flight (499 / cancelled / timeout) with
            // nothing produced yet retries itself once; she never sees
            // the raw code, and a second failure reads 刚才断了，再发一次.
            if (event is TurnEndedEvent) {
              final end = event;
              if (end.reason.kind != 'error') _gatewayAutoRetryUsed = false;
              scheduleMicrotask(() => unawaited(_autoRetryDisconnected(end)));
            }
            if (event is UserMessageEvent) {
              _dropEchoed([event]);
            } else if (event is SessionSnapshotEvent) {
              _dropEchoed(event.events);
            }
            // The stopped turn is over, even when what waited in the inbox
            // starts the next one at once (running never reads false).
            if (event is TurnEndedEvent && state.stopping) _endStopping();
            _trackApprovals(event);
            // pending 审批可能在快照/工具条目之前到达,那时 parse 落空、
            // 默认允许没生效;条目到齐后重扫一遍 pending,不让卡挂死。
            if (event is SessionSnapshotEvent || changed) _retryGrantedDshControl();
            if (event is SessionSnapshotEvent) {
              _notFoundRetried = false;
              _notFoundRetry?.cancel();
              // A replacement transcript may have the same sequence bounds.
              _lookupKey = null;
              _snapshotGeneration = client.mux.generation;
              _followSnapshot = event;
              _synchronized = true;
              // One publication: no ready state containing the old inbox.
              _publish(freshSnapshot: true);
              if (!_syncReady.isCompleted) _syncReady.complete(true);
              _activateInteraction();
              // A merged tail window can leave a hole behind it; page the
              // missing stretch in now instead of waiting for a scroll.
              if (_transcript.historyGap != null) unawaited(_fillHistoryGap(client, listener));
            } else if (changed) {
              _schedule();
            }
          },
          onError: (Object e, StackTrace stack) {
            if (!current()) return;
            _watchEnded = true;
            _markSyncing();
            if (!_syncReady.isCompleted) _syncReady.complete(false);
            // Not-found can be an engine restart/reconnect misreport, not a
            // deletion. Re-watch once (the retained cursor resumes where the
            // transcript left off); only a second not-found is believed, and
            // even then the selection and the last-session slot stay put so
            // a restart retries this conversation instead of a blank one.
            if (e is DshRemoteException && e.code == 'session/not-found') {
              if (!_notFoundRetried) {
                _notFoundRetried = true;
                state = state.copyWith(loading: false);
                _notFoundRetry?.cancel();
                _notFoundRetry = Timer(const Duration(seconds: 2), () {
                  if (!owner.mounted || !identical(client, _client)) return;
                  _listen(client, ref.read(runPulseProvider(sessionId)));
                });
                return;
              }
              appErrorLog.record(AppErrorSource.session, e, stack);
              final message = '${appL10n.stateChatMissing}。记录可能还在引擎里，打开左侧抽屉看看能不能找回；先别新建，免得覆盖。';
              state = state.copyWith(running: false, error: message, syncError: message, streamLost: true, loading: false);
              return;
            }
            appErrorLog.record(AppErrorSource.session, e, stack);
            final message = chatErrorText(e, action: appL10n.stateChatSyncInterrupted);
            state = state.copyWith(running: false, error: message, syncError: message, streamLost: true, loading: false);
          },
          onDone: () {
            if (!current()) return;
            _watchEnded = true;
            _markSyncing();
            if (!_syncReady.isCompleted) _syncReady.complete(false);
            state = state.copyWith(running: false, streamLost: true, loading: false);
          },
        );
  }

  Set<String> _inboxIds() => {for (final q in _transcript.inbox) ?q.requestId};

  /// Replay only unseen queue mutations: a claim and its end can both happen
  /// during disconnection, leaving no inbox diff in the replacement snapshot.
  void _trackSnapshotClaims(List<SessionLogEvent> events) {
    if (_pending.isEmpty) return;
    final ours = {for (final prompt in _pending) prompt.requestId};
    final positions = <String, ({String target, int index})>{};
    final counts = <String, int>{};
    for (final prompt in _transcript.inbox) {
      final target = prompt.steering ? 'next-step' : 'next-turn';
      final index = counts[target] ?? 0;
      counts[target] = index + 1;
      if (ours.contains(prompt.requestId)) positions[prompt.requestId!] = (target: target, index: index);
    }
    final unseen = events.where((event) => event.seq > _transcript.cursor).toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    for (final event in unseen.whereType<InboxSplicedEvent>()) {
      final end = event.start + event.removedCount;
      for (final entry in positions.entries.toList()) {
        final position = entry.value;
        if (position.target != event.target || position.index < event.start) continue;
        if (position.index < end) {
          positions.remove(entry.key);
          if (event.canceled) {
            _claimedAt.remove(entry.key);
            _withdrawn.add(entry.key);
          } else {
            _claimedAt[entry.key] = event.seq;
          }
        } else {
          positions[entry.key] = (
            target: event.target,
            index: position.index + event.inserted.length - event.removedCount,
          );
        }
      }
      for (var i = 0; i < event.inserted.length; i++) {
        final id = event.inserted[i].source.requestId;
        if (id == null || !ours.contains(id)) continue;
        positions[id] = (target: event.target, index: event.start + i);
        _claimedAt.remove(id);
        _withdrawn.remove(id);
      }
    }
  }

  void _settleClaims(TurnEndedEvent end) {
    final recover = const {'error', 'aborted', 'interrupted'}.contains(end.reason.kind);
    final inbox = _inboxIds();
    final settled = <String>{};
    _claimedAt.removeWhere((id, seq) {
      if (seq >= end.seq || inbox.contains(id)) return false;
      settled.add(id);
      return true;
    });
    if (recover) {
      _withdrawn.removeAll(settled);
      _pending = List.unmodifiable([
        for (final prompt in _pending) settled.contains(prompt.requestId) ? prompt.failedAt(end.seq) : prompt,
      ]);
    } else {
      _withdrawn.addAll(settled);
    }
  }

  /// Estimates [ChatState.clockSkew] from live durable events: arrival time
  /// minus Host time is skew plus delivery delay, so the smallest sample is
  /// the best estimate. Snapshot history and replays only ever overestimate
  /// and lose to live samples; anything over an hour is ignored as replay.
  void _trackClock(DshEvent event) {
    if (_sameClock || event is! SessionLogEvent) return;
    final sample = DateTime.now().difference(event.time);
    if (sample.abs() > const Duration(hours: 1)) return;
    final skew = _skew;
    if (skew == null || sample < skew) _skew = sample;
  }

  /// Auto-allows new approvals in auto mode; forgets answered ones once the
  /// Host withdraws them. Redeliveries (same eventId after a reconnect) are
  /// answered once.
  void _trackApprovals(DshEvent event) {
    switch (event) {
      // dsh_control 不吃通用自动批准:有同类免问授权才免卡执行,危险操作永远弹卡。
      case ApprovalRequestedEvent(:final request) when request.toolName == dshControlToolName:
        unawaited(_maybeGrantedDshControl(request));
      // read_web:当前页可能是她登录着的页面,默认逐次问;她在权限页
      // 打开「读当前页授权」才免卡,自动批准和批量都不覆盖。
      case ApprovalRequestedEvent(:final request) when request.toolName == readWebToolName:
        if (ref.read(settingsProvider).readWebAutoAllow) unawaited(_executeReadWeb(request));
      // 生成图片/素材箱:权限页常驻开关打开才免卡,默认逐次问。
      case ApprovalRequestedEvent(:final request)
          when ref.read(settingsProvider).aiToolAutoAllowed(request.toolName):
        unawaited(_autoAllow(request));
      case ApprovalRequestedEvent(:final request) when _autoApprove:
        unawaited(_maybeAutoAllow(request));
      // 只读默认免问;本任务已批量授权的同目录/同类步骤也不再弹卡。
      case ApprovalRequestedEvent(:final request):
        unawaited(_maybePolicyAllow(request));
      case HostRequestCancelledEvent(:final eventId) when _autoAnswered.contains(eventId):
        _autoAnswered = Set.unmodifiable({..._autoAnswered}..remove(eventId));
      default:
        break;
    }
  }

  Future<void> _autoAllow(ApprovalRequest request) async {
    final client = _client;
    if (client == null || _autoAnswered.contains(request.eventId)) return;
    // Same-host reconnects retain the pending answer; another host retires it.
    final scope = _approvalScope;
    _autoAnswered = Set.unmodifiable({..._autoAnswered, request.eventId});
    state = state.copyWith(autoAnswered: _autoAnswered);
    try {
      await client.respondApproval(request, ApprovalDecision.allowOnce);
    } catch (e) {
      if (!ref.mounted || !identical(scope, _approvalScope)) return;
      // Put the card back so the person can answer it by hand.
      _autoAnswered = Set.unmodifiable({..._autoAnswered}..remove(request.eventId));
      final failure = chatError(e, action: appL10n.stateChatAutoApproveFailed);
      state = state.copyWith(autoAnswered: _autoAnswered, error: failure.text, errorDetail: failure.detail);
    }
  }

  /// 本对话都允许也截住危险级:先分类,危险留卡逐次确认;
  /// callId 缺失或参数找不到时 fail-closed,不拿旧调用参数猜。
  Future<void> _maybeAutoAllow(ApprovalRequest request) async {
    if (request.callId == null) return;
    final args = _approvalArgs(request);
    if (args == null && const {'bash', 'pwsh', 'write', 'edit', 'str_replace_editor'}.contains(request.toolName)) {
      return;
    }
    if (classifyApproval(request.toolName, args).risk == ApprovalRisk.danger) return;
    await _autoAllow(request);
  }

  /// 只读或本任务已批量授权就免卡放行;危险级永远留卡。
  Future<void> _maybePolicyAllow(ApprovalRequest request) async {
    await ApprovalGrants.instance.ensureLoaded();
    if (!ref.mounted || _autoAnswered.contains(request.eventId)) return;
    final cls = classifyApproval(request.toolName, _approvalArgs(request));
    if (ApprovalGrants.instance.isGranted(sessionId, cls)) await _autoAllow(request);
  }

  Map<String, Object?>? _approvalArgs(ApprovalRequest request) {
    // callId 缺失不猜:同名旧调用的参数可能和这次完全不同。
    if (request.callId == null) return null;
    for (final item in _transcript.items) {
      if (item is! ToolChatItem || item.name != request.toolName) continue;
      if (item.callId != request.callId) continue;
      try {
        final decoded = jsonDecode(item.arguments);
        return decoded is Map<String, Object?> ? decoded : null;
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  /// "本对话都允许": allows [request] (and anything else pending) once, then
  /// keeps allowing every new approval of this conversation.
  Future<void> allowAll(ApprovalRequest request) async {
    // dsh_control 不进通用自动批准:只执行这一次,同类免问走授权卡上的时长选项。
    if (request.toolName == dshControlToolName || request.toolName == readWebToolName) {
      await respond(request, ApprovalDecision.allowOnce);
      return;
    }
    setAutoApprove(true);
    // 这一次是她亲手点的,照常放行;不 await 答复,免得答复被扣住时
    // allowAll 跟着挂死(卡已由 autoAnswered 压住,失败会恢复)。
    unawaited(_autoAllow(request));
  }

  /// 授权卡上的「一段时间内同类免问」:记下授权,执行这次并答复。
  Future<void> grantDshControl(ApprovalRequest request, Duration duration) async {
    final control = DshControlRequest.parse(request, _transcript.items);
    if (control == null || control.neverGrant) return;
    ref.read(dshControlGrantsProvider.notifier).grant(control, duration);
    await _executeDshControl(request, control);
  }

  /// 有同类免问授权就免卡执行;没有(或危险操作)留卡等老婆点。
  /// 浏览器只读动作免卡;打开/点击/填写在她同意过的同一次浏览器会话内免卡,
  /// 提交类点击/敏感填写永远留卡(见 BrowserSessionGrant)。
  Future<void> _maybeGrantedDshControl(ApprovalRequest request) async {
    final control = DshControlRequest.parse(request, _transcript.items);
    if (control == null || _manualControls.contains(request.eventId) || _claimedControls.contains(request.eventId)) return;
    final granted =
        ref
                .read(dshControlGrantsProvider.notifier)
                .isGranted(
                  control,
                  sideChatAutoAllow: ref.read(settingsProvider).sideChatAutoAllow,
                  browserAutoAllow: ref.read(settingsProvider).browserAutoAllow,
                  sessionManageAutoAllow: ref.read(settingsProvider).sessionManageAutoAllow,
                ) ||
        BrowserSessionGrant.covers(control.action, control.args) ||
        // 永不询问审批(_autoApprove):浏览器非危险动作默认已授权;
        // 提交类点击/敏感填密钥 dangerous,永远逐次留卡。
        (_autoApprove && isBrowserAction(control.action) && !control.dangerous);
    if (!granted) return;
    if (_autoAnswered.contains(request.eventId)) return;
    _autoAnswered = Set.unmodifiable({..._autoAnswered, request.eventId});
    state = state.copyWith(autoAnswered: _autoAnswered);
    await _executeDshControl(request, control);
  }

  void _retryGrantedDshControl() {
    for (final pending in _transcript.pendingApprovals.values) {
      if (pending.toolName != dshControlToolName) continue;
      if (_autoAnswered.contains(pending.eventId)) continue;
      unawaited(_maybeGrantedDshControl(pending));
    }
  }

  /// 授权开关刚打开:挂着的请求按新开关重新判定,不用 AI 重发。
  void _retryPendingApprovals() {
    _retryGrantedDshControl();
    final settings = ref.read(settingsProvider);
    for (final pending in _transcript.pendingApprovals.values) {
      if (_autoAnswered.contains(pending.eventId)) continue;
      if (pending.toolName == readWebToolName) {
        if (settings.readWebAutoAllow) unawaited(_executeReadWeb(pending));
      } else if (settings.aiToolAutoAllowed(pending.toolName)) {
        unawaited(_autoAllow(pending));
      }
    }
  }

  /// 执行已授权的 dsh_control 并答复审批:成功答 allowed-once 并留回执,
  /// 失败答 rejected,AI 那边明确知道没成。打断回合的操作先答再执行。
  Future<void> _executeDshControl(ApprovalRequest request, DshControlRequest control, {bool confirmed = false}) async {
    final client = _client;
    if (client == null) return;
    if (!_claimedControls.add(request.eventId)) return;
    final scope = _approvalScope;
    Future<String> run() => executeDshControl(ref.container, control, ownSessionId: sessionId, setModel: setModel, confirmed: confirmed);
    // 聊天里只留短回执;browser_read 的正文交桥给 AI,不刷屏。
    String shortReceipt(String receipt) {
      final first = receipt.split('\n').first;
      return first.length > 80 ? '${first.substring(0, 80)}…' : first;
    }

    try {
      if (control.interruptsTurn || (control.action == 'delete_session' && control.args['sessionId'] == sessionId)) {
        await client.respondApproval(request, ApprovalDecision.allowOnce);
        final receipt = await run();
        if (ref.mounted) state = state.copyWith(notice: 'AI 操作 DSH:${shortReceipt(receipt)}');
        return;
      }
      final receipt = await run();
      if (!_manualControls.contains(request.eventId) && !control.dangerous &&
          const {'browser_open', 'browser_click', 'browser_fill'}.contains(control.action)) {
        BrowserSessionGrant.grant();
      }
      // 回执交桥给 AI:create_session 等默认允许动作的成功/失败原因
      // 都要让模型知道,不装成弹卡被拒。
      await deliverBrowserResult(client, request, text: receipt);
      await client.respondApproval(request, ApprovalDecision.allowOnce);
      if (ref.mounted) {
        state = state.copyWith(
          notice: isBrowserAction(control.action)
              ? 'AI 后台浏览器:${shortReceipt(receipt)}'
              : 'AI 操作 DSH:${shortReceipt(receipt)}',
        );
      }
    } on BrowserConfirmationRequired {
      // The DOM revealed a submit control or a secret field before any
      // mutation. Restore the original card and never retry it automatically.
      if (!ref.mounted || !identical(scope, _approvalScope)) return;
      _manualControls.add(request.eventId);
      _claimedControls.remove(request.eventId);
      _autoAnswered = Set.unmodifiable({..._autoAnswered}..remove(request.eventId));
      state = state.copyWith(autoAnswered: _autoAnswered, notice: '浏览器检测到表单操作或敏感输入框，需要单独确认');
    } catch (e) {
      // 失败原因交桥给 AI(没找到元素/上限/主机不可用等),不装成没授权。
      await deliverBrowserResult(
        client,
        request,
        error: e is StateError ? e.message : 'AI 操作没执行成:${control.summary}',
      );
      try {
        await client.respondApproval(request, ApprovalDecision.reject);
      } catch (_) {
        // 审批可能已被别处答掉;失败原因照样报给老婆。
      }
      if (ref.mounted) {
        state = state.copyWith(
          error: isBrowserAction(control.action) && e is StateError
              ? 'AI 后台浏览器没执行成:${e.message}'
              : 'AI 操作 DSH 没执行成:${control.summary}',
        );
      }
    }
  }

  /// Turns auto-approve on (answering what is already pending) or off.
  void setAutoApprove(bool enabled) {
    _autoApprove = enabled;
    state = state.copyWith(autoApprove: enabled);
    if (!enabled) return;
    for (final pending in _transcript.pendingApprovals.values) {
      if (pending.toolName == readWebToolName) continue;
      if (pending.toolName == dshControlToolName) {
        unawaited(_maybeGrantedDshControl(pending));
        continue;
      }
      unawaited(_maybeAutoAllow(pending));
    }
  }

  void _trackCommands(DshEvent event) {
    switch (event) {
      case SessionSnapshotEvent(:final events, :final isResync):
        if (!isResync) _commands.removeWhere((_, c) => c.seq != null);
        events.forEach(_applyCommandEvent);
      case SessionLogEvent():
        _applyCommandEvent(event);
      default:
        break;
    }
  }

  void _applyCommandEvent(SessionLogEvent event) => _commands.apply(event);

  List<CommandNotice> _commandList() => _commands.view;

  /// Only a bare `/compact` on an opted-in Remote Host bypasses
  /// `commands/execute`; either path reports inline as a [CommandNotice].
  Future<bool> runCommand(String line) async {
    final owner = ref;
    final client = _client;
    final trimmed = line.trim();
    if (client == null || !trimmed.startsWith('/')) return false;
    final compaction = _compaction;
    if (trimmed == '/compact' && compaction != null) {
      final session = compaction.carrier.session;
      if (session == null || session.isClosed) {
        state = state.copyWith(error: appL10n.chatConnectToSend);
        return false;
      }
      if (compaction.supported) {
        state = state.copyWith(clearError: true);
        return compaction.run(start: true);
      }
    }
    final space = trimmed.indexOf(RegExp(r'\s'));
    final name = trimmed.substring(1, space < 0 ? trimmed.length : space);
    final args = space < 0 ? null : trimmed.substring(space);
    final localId = 'local-${_localCommands++}';
    // DSH logs command/run before executing, with its own commandId. The
    // execute response only returns that id after completion, so an optimistic
    // local row cannot be safely paired with a concurrent durable event.
    state = state.copyWith(clearError: true);
    try {
      final result = await client.executeCommand(sessionId, trimmed);
      if (!owner.mounted) return false;
      final id = result.commandId;
      if (id == null) {
        // Invalid syntax or an unknown name: DSH logs nothing.
        _commands[localId] = CommandNotice(
          id: localId,
          name: name,
          args: args,
          done: true,
          success: false,
          text: result.text ?? appL10n.stateCommandMissing,
        );
      } else {
        final durable = _commands[id];
        _commands[id] = CommandNotice(
          id: id,
          name: durable?.name ?? name,
          args: durable?.args ?? args,
          seq: durable?.seq,
          done: true,
          success: result.success,
          text: result.text ?? durable?.text,
        );
      }
      state = state.copyWith(commands: _commandList());
      return result.success;
    } catch (e) {
      if (!owner.mounted) return false;
      _commands[localId] = CommandNotice(
        id: localId,
        name: name,
        args: args,
        done: true,
        success: false,
        text: chatErrorText(e, action: appL10n.stateCommandFailed),
      );
      state = state.copyWith(commands: _commandList());
      return false;
    }
  }

  void _trackModel(DshEvent event) {
    switch (event) {
      case ModelSelectedEvent(:final seq, :final selection?):
        if (seq < _modelSeq) return;
        _modelSeq = seq;
        _model = selection;
        // A live event is host order: it either confirms the local pick or
        // supersedes it, so the snapshot guard below can stand down.
        _pendingLocalModel = null;
      case SessionSnapshotEvent(:final events, :final projections, :final isResync, :final cursor):
        ModelSelection? latest;
        var latestSeq = -1;
        for (final e in events) {
          if (e is ModelSelectedEvent && e.selection != null && e.seq >= latestSeq) {
            latest = e.selection;
            latestSeq = e.seq;
          }
        }
        final candidate = latest ?? projections.nextModel;
        final evidenceSeq = latest != null ? latestSeq : projections.asOfSeq;
        if (candidate != null) {
          // Late snapshot: its model evidence predates what we already
          // applied, or it predates a local pick not yet confirmed by a
          // live model/selection event. Never let it resurrect a deleted
          // model (e.g. a removed 1017) over the pick she just made.
          if (evidenceSeq < _modelSeq) return;
          if (_pendingLocalModel != null && !sameModelSelection(candidate, _pendingLocalModel)) return;
          _model = candidate;
          if (evidenceSeq > _modelSeq) _modelSeq = evidenceSeq;
          if (sameModelSelection(candidate, _pendingLocalModel)) _pendingLocalModel = null;
        } else if (!isResync && _pendingLocalModel == null && cursor >= _modelSeq) {
          _model = null;
        }
      default:
        break;
    }
  }

  /// Coalesces streaming updates to roughly one rebuild per frame.
  void _schedule() {
    _dirty = true;
    _flush ??= Timer(const Duration(milliseconds: 32), () {
      _flush = null;
      if (_dirty) _publish();
    });
  }

  void _publish({bool freshSnapshot = false}) {
    _dirty = false;
    _moving.removeWhere((_, operation) => !_currentOperation(operation));
    final items = _mergedItems();
    // A lost stream leaves no turn/end behind: the transcript still reads
    // running, but nothing is generating for her until a fresh snapshot.
    final running = _transcript.running && (freshSnapshot || !state.streamLost);
    if (!running) {
      _stopTimeout?.cancel();
      _stoppingOperation = null;
    }
    if (_withdrawn.isNotEmpty) {
      final inbox = _inboxIds();
      _pending = List.unmodifiable(
        _pending.where(
          (p) => p.failed || !_withdrawn.contains(p.requestId) || inbox.contains(p.requestId) || _isMoving(p.requestId),
        ),
      );
      // A moving prompt's mark waits: if it never comes back, it goes then.
      _withdrawn.retainAll(_moving.keys.where(_isMoving));
    }
    if (_claimedAt.isNotEmpty) {
      final pendingIds = _pending.map((prompt) => prompt.requestId).toSet();
      _claimedAt.removeWhere((requestId, _) => !pendingIds.contains(requestId));
    }
    // A fresh baseline that carries the inbox is the Host saying what it
    // holds. A prompt that is neither there nor echoed, and is not waiting on
    // its own prompt answer, did not make it: stop showing it as on its way.
    // A claimed one left the inbox for the agent; its turn end settles it.
    if (freshSnapshot && _delivering.isEmpty && _pending.isNotEmpty && _transcript.projections.has('inbox')) {
      final inbox = _inboxIds();
      _pending = List.unmodifiable([
        for (final prompt in _pending)
          if (!prompt.failed &&
              !_isMoving(prompt.requestId) &&
              !inbox.contains(prompt.requestId) &&
              !_claimedAt.containsKey(prompt.requestId))
            prompt.failedAt(_transcript.cursor)
          else
            prompt,
      ]);
    }
    final pending = _placePending();
    state = ChatState(
      items: items,
      running: running,
      streamLost: freshSnapshot ? false : state.streamLost,
      syncing: !_canControl,
      resyncing: state.resyncing,
      stopping: running && state.stopping,
      title: _transcript.title,
      approvals: _pendingApprovalsList(),
      questions: _pendingQuestionsList(),
      hasMoreHistory: _hasMoreVisibleHistory,
      loading: false,
      loadingOlder: state.loadingOlder,
      error: freshSnapshot ? null : state.error,
      errorDetail: freshSnapshot ? null : state.errorDetail,
      syncError: freshSnapshot ? null : state.syncError,
      defaultModelSaveFailed: _defaultModelSaveFailed,
      notice: freshSnapshot ? null : state.notice,
      connection: _transcript.connectionState,
      model: _model,
      pending: pending,
      autoApprove: _autoApprove,
      autoAnswered: _autoAnswered,
      commands: _commandList(),
      turns: _transcript.turns,
      todos: _transcript.todos,
      goal: _transcript.goal,
      conversationContinuation: _canControl ? _conversationContinuation : null,
      clockSkew: _skew ?? Duration.zero,
      isBranch: _isBranch,
      branchParentId: _branchParentId,
      forkBoundarySeq: _isBranch ? _transcript.forkBoundarySeq : null,
    );
  }

  List<ApprovalRequest> _pendingApprovalsList() {
    final map = _transcript.pendingApprovals;
    if (identical(map, _approvalsMap)) return _approvalsList;
    _approvalsMap = map;
    return _approvalsList = map.isEmpty ? const [] : List<ApprovalRequest>.unmodifiable(map.values);
  }

  List<UserQuestionRequest> _pendingQuestionsList() {
    final map = _transcript.pendingQuestions;
    if (identical(map, _questionsMap)) return _questionsList;
    _questionsMap = map;
    return _questionsList = map.isEmpty ? const [] : List<UserQuestionRequest>.unmodifiable(map.values);
  }

  /// Our pending prompts with their inbox slot, plus prompts waiting in the
  /// inbox that this device didn't send (another client, or before a restart).
  /// What DSH put there itself for the model ([PendingPrompt.isEngineNote])
  /// is left out: it is not anyone's message waiting to be sent, and nothing
  /// here may move it.
  List<PendingPrompt> _placePending() {
    final inbox = _transcript.inbox;
    final inboxIds = {for (final q in inbox) q.id};
    _inboxSeen.removeWhere((id, _) => !inboxIds.contains(id));
    if (inbox.isEmpty && _moving.isEmpty) return _pending;
    final byRequest = {for (final q in inbox) ?q.requestId: q};
    final ours = {for (final p in _pending) p.requestId};
    InboxSlot slotOf(QueuedPrompt q) => q.steering ? InboxSlot.nextStep : InboxSlot.nextTurn;
    final placed = [
      for (final p in _pending)
        if (_isMoving(p.requestId))
          p.withMode(SendMode.now)
        else if (byRequest[p.requestId] case final q?)
          p.placed(q.id, slotOf(q), source: q.message.source)
        else
          p,
      for (final q in inbox)
        if (!ours.contains(q.requestId))
          PendingPrompt(
            requestId: q.requestId ?? q.id,
            text: q.text,
            time: _inboxSeen.putIfAbsent(q.id, DateTime.now),
            mode: q.steering ? SendMode.steer : SendMode.queue,
            inboxId: q.id,
            slot: slotOf(q),
            // Attachments sent elsewhere have no bytes here to send again.
            resendable: q.message.source.isHuman && q.message.parts.every((p) => p is TextPart),
            sourceKind: q.message.source.kind,
            sourceForm: switch (q.message.source.raw['form']) {
              final String form => form,
              _ => null,
            },
          ),
    ];
    return List.unmodifiable(placed.where((p) => !p.isEngineNote && !isCompanionInternalText(p.text)));
  }

  /// What waits in the inbox, in the order the agent takes it: every
  /// interjection with the first queued prompt, then the rest of the queue
  /// one turn each.
  List<PendingPrompt> _waiting() {
    final placed = {for (final p in _placePending()) ?p.inboxId: p};
    return [for (final q in _transcript.inbox) ?placed[q.id]];
  }

  /// Reconcile newly received echoes, not a bounded tail of rendered history.
  void _dropEchoed(Iterable<SessionLogEvent> events) {
    if (_pending.isEmpty) return;
    final echoed = {
      for (final event in events.whereType<UserMessageEvent>())
        if (event.isHumanPrompt) ?event.requestId,
    };
    if (echoed.isEmpty) return;
    final rest = _pending.where((p) => !echoed.contains(p.requestId)).toList();
    if (rest.length != _pending.length) _pending = List.unmodifiable(rest);
  }

  /// Sends [text] with [attachments]; resolves to `false` when it could not be
  /// delivered. Files are staged for a receipt or referenced by their
  /// uploaded workspace path; images go inline.
  ///
  /// While a turn runs, [mode] picks how the message reaches the agent; when
  /// idle every mode just starts a turn.
  ///
  /// [verbatim] sends [text] exactly as given (trimmed only to decide it is
  /// empty): the pending bubble, the retry key and the prompt all carry it.
  /// [beforeDeliver] runs once this send has chosen its request id (a retry of
  /// an unsettled send keeps the old one) and before anything goes out, for a
  /// side channel keyed by that id. Its failure fails the
  /// send like any other; false drops the send quietly.
  Future<bool> send(
    String text, {
    List<DraftAttachment> attachments = const [],
    SendMode mode = SendMode.now,
    bool verbatim = false,
    String? originalRequestId,
    Future<bool> Function(String requestId)? beforeDeliver,
    bool Function()? deliveryAllowed,
  }) {
    final owner = ref;
    final queue = _sendQueue;
    final client = _client;
    return queue.run(() async {
      if (!owner.mounted || queue != _sendQueue || client != _client) return false;
      return _sendInOrder(
        text,
        attachments: attachments,
        mode: mode,
        verbatim: verbatim,
        originalRequestId: originalRequestId,
        beforeDeliver: beforeDeliver,
        deliveryAllowed: deliveryAllowed,
      );
    });
  }

  Future<bool> _sendInOrder(
    String text, {
    required List<DraftAttachment> attachments,
    required SendMode mode,
    required bool verbatim,
    String? originalRequestId,
    Future<bool> Function(String requestId)? beforeDeliver,
    bool Function()? deliveryAllowed,
  }) async {
    if (!_gatewayAutoRetryInFlight) _gatewayAutoRetryUsed = false;
    final client = _client;
    final trimmed = text.trim();
    if (client == null || (trimmed.isEmpty && attachments.isEmpty)) {
      return false;
    }
    var body = verbatim ? text : trimmed;
    // A new conversation carries the long-term memory on its first
    // message; later messages in the same conversation do not repeat it.
    if (!verbatim && _transcript.items.isEmpty && attachments.isEmpty) {
      final memory = MemoryGoalsStore.memoryBlock(await MemoryGoalsStore().loadMemory());
      if (memory.isNotEmpty) body = '$memory$body';
    }
    if (!_canControl && (mode == SendMode.interrupt || !await waitForSync())) return false;
    if (!ref.mounted || !identical(client, _client) || !_canControl) return false;
    final operation = _ChatOperation(ref, client, _syncScope);
    final content = _contentKey(body, attachments);
    final retrying = originalRequestId != null || _unsettled?.content == content;
    final requestId = originalRequestId ?? (retrying ? _unsettled!.requestId : _requestId());
    _unsettled = null;
    // Retired on the same Host: the text comes back. A send that may have landed (or a retry of
    // one) keeps its request id for the next try, so the Host takes it once.
    bool retire({bool uncertain = false}) {
      if ((uncertain || retrying) && ref.mounted && identical(_client, operation.client)) {
        _unsettled = (content: content, requestId: requestId);
      }
      return _retireSend(requestId);
    }

    final running = state.running;
    // 回合中普通发送一律进主回合:她的新话原文 steer 进 next-step,
    // 主模型步间读到并在同一上下文里回,不再分流陪聊——分流后主模型
    // 看不到她的话,迟到的陪聊注记还会盖过她、回合结束更会新开一轮。
    // 只有明确叫停走取消。长按选的模式、带附件、斜杠指令、回答提问照旧。
    var routed = mode;
    if (running &&
        mode == SendMode.now &&
        attachments.isEmpty &&
        !verbatim &&
        originalRequestId == null &&
        beforeDeliver == null &&
        deliveryAllowed == null &&
        state.singleQuestion == null &&
        !body.startsWith('/') &&
        !isCompanionInternalText(body) &&
        isCancelInterjection(body)) {
      routed = SendMode.interrupt;
    }
    // Waiting for the turn to end (queue) or stopping first are the
    // explicit long-press choices.
    final effective = running ? (routed == SendMode.now ? SendMode.steer : routed) : SendMode.now;
    _pending = List.unmodifiable([
      ..._pending,
      PendingPrompt(
        requestId: requestId,
        text: body,
        time: DateTime.now(),
        mode: effective,
        attachments: List.unmodifiable(attachments),
      ),
    ]);
    _delivering.add(requestId);
    // A retried request can already be in the log; the Host will not echo it twice.
    if (retrying) _dropEchoed(_transcript.events);
    state = state.copyWith(
      pending: _placePending(),
      // A lost stream keeps saying so.
      clearError: !state.streamLost,
      clearNotice: true,
    );
    try {
      if (beforeDeliver != null) {
        final go = await beforeDeliver(requestId);
        if (!_currentOperation(operation)) return retire();
        if (!go) {
          // The caller let it go (the caller left this conversation meanwhile):
          // nothing went out, so nothing waits and nothing failed.
          _pending = List.unmodifiable(_pending.where((p) => p.requestId != requestId));
          state = state.copyWith(pending: _placePending());
          return false;
        }
      }
      // Prompt IDs deduplicate prompts, not uploads. A late inbox entry or
      // echo can settle the original request even while staging this retry.
      bool settledAttachmentRetry() {
        if (!retrying || attachments.isEmpty) return false;
        if (_inboxIds().contains(requestId)) _retireSend(requestId);
        if (_pending.any((p) => p.requestId == requestId)) return false;
        _sent();
        return true;
      }

      if (settledAttachmentRetry()) return true;
      final receipts = await _stageFiles(operation, attachments);
      if (!_currentOperation(operation)) return retire();
      var promptMode = effective == SendMode.steer ? PromptMode.steer : PromptMode.queue;
      String? stopFailed;
      // Interrupt stops first, then sends: DSH keeps the inbox across a stop
      // but only starts the next turn for a prompt that arrives after it (one
      // queued before the stop would wait for whatever is sent next). After
      // the turn has ended, too: an accepted cancel returns while the turn is
      // still winding down, and if it hands an unread interjection back to
      // the inbox it drops the wake of a prompt that came in meanwhile (#1762).
      if (effective == SendMode.interrupt) {
        if (settledAttachmentRetry()) return true;
        final stopped = await _stop(operation);
        // Retirement is not a failed cancel: it must never fall back to steer.
        if (!_currentOperation(operation)) return retire();
        if (stopped) {
          await _stopSettled();
          if (!_currentOperation(operation)) return retire();
        } else {
          // The turn goes on: the message joins it instead.
          promptMode = PromptMode.steer;
          stopFailed = appL10n.stateChatStopSteered;
          _pending = List.unmodifiable([
            for (final p in _pending) p.requestId == requestId ? p.withMode(SendMode.steer) : p,
          ]);
          state = state.copyWith(pending: _placePending());
        }
      }
      if (settledAttachmentRetry()) return true;
      final notice = await _deliver(
        operation,
        body,
        attachments,
        receipts,
        requestId: requestId,
        mode: promptMode,
        deliveryAllowed: deliveryAllowed,
      );
      _sent();
      if (ref.exists(chatAlertsProvider)) {
        ref.read(chatAlertsProvider.notifier).markPromptActivity(ref.read(activeHostProvider), sessionId);
      }
      // Delivered: sent, even if the watch moved on meanwhile (its echo comes on the new one).
      if (!_currentOperation(operation)) return true;
      state = state.copyWith(error: stopFailed, notice: notice);
      return true;
    } catch (e, stack) {
      // The echo or durable inbox/claim/end feedback proves acceptance (also when a preparation
      // failure never writes a user/message echo, and across a reconnect of the same Host).
      if (ref.mounted &&
          identical(_client, operation.client) &&
          (!_pending.any((p) => p.requestId == requestId) ||
              _pending.any((p) => p.requestId == requestId && p.failed) ||
              _claimedAt.containsKey(requestId) ||
              _withdrawn.contains(requestId) ||
              _inboxIds().contains(requestId))) {
        _sent();
        return true;
      }
      final unknown = _outcomeUnknown(e, attachments);
      if (!_currentOperation(operation)) return retire(uncertain: unknown);
      _recordSendFailure(operation, e, stack, unknown: unknown);
      if (unknown) {
        _unsettled = (content: content, requestId: requestId);
      }
      _pending = List.unmodifiable(_pending.where((p) => p.requestId != requestId));
      final failure = _sendFailure(e);
      state = state.copyWith(pending: _placePending(), error: failure.text, errorDetail: failure.detail);
      if (ref.exists(chatAlertsProvider)) {
        ref
            .read(chatAlertsProvider.notifier)
            .reportSendFailure(
              host: ref.read(activeHostProvider),
              sessionId: sessionId,
              title: state.title,
              text: failure.text,
              detail: failure.detail,
            );
      }
      return false;
    } finally {
      _delivering.remove(requestId);
    }
  }

  /// Has the Host run again, in place and with no new message, the failed
  /// turn it offered as [ChatState.conversationContinuation]. False when it
  /// refused; the turn stays as it was and the error says why. A second press
  /// while the first is on its way does nothing.
  Future<bool> continueFailedTurn() async {
    if (!_gatewayAutoRetryInFlight) _gatewayAutoRetryUsed = false;
    final client = _client;
    if (client == null || state.conversationContinuation == null || _continuing) return false;
    _continuing = true;
    try {
      await client.continueConversation(sessionId);
      return true;
    } catch (e) {
      if (ref.mounted && identical(client, _client)) {
        _showError(chatError(e, action: appL10n.stateSendFailed));
      }
      return false;
    } finally {
      _continuing = false;
    }
  }

  bool _continuing = false;

  /// One automatic gateway retry per failure streak: the resent prompt gets
  /// a new seq, so keying by prompt seq would loop forever. A manual send
  /// or a successful turn resets the streak; after that she retries by hand.
  bool _gatewayAutoRetryUsed = false;
  bool _gatewayAutoRetryInFlight = false;

  Future<void> _autoRetryDisconnected(TurnEndedEvent end) async {
    final failure = end.reason.error;
    if (end.reason.kind != 'error' ||
        failure == null ||
        !isDisconnectedFailure(failure.code, message: failure.message, status: failure.status)) {
      return;
    }
    // Give the continuation listener a beat to name this ending.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!ref.mounted || _transcript.running || state.pending.isNotEmpty) return;
    final items = _transcript.items;
    final at = items.lastIndexWhere((item) => item is NoticeChatItem && item.seq == end.seq);
    if (at < 0) return;
    UserChatItem? prompt;
    var worked = false;
    for (var i = at - 1; i >= 0 && prompt == null; i--) {
      switch (items[i]) {
        case final UserChatItem item:
          prompt = item;
        case ToolChatItem():
          worked = true;
        case AssistantChatItem(:final text) when text.trim().isNotEmpty:
          worked = true;
        case NoticeChatItem(kind: final kind) when kind != 'retry':
          return;
        default:
          break;
      }
    }
    // Anything already produced (text or tool work) may have billed:
    // never auto-retry over it. Attachments likewise stay manual.
    if (prompt == null || worked || prompt.images.isNotEmpty || prompt.files.isNotEmpty) return;
    if (_gatewayAutoRetryUsed) return;
    _gatewayAutoRetryUsed = true;
    _gatewayAutoRetryInFlight = true;
    try {
      if (state.conversationContinuation == end.seq) {
        if (await continueFailedTurn()) return;
      }
      if (prompt.text.trim().isNotEmpty) await send(prompt.text);
    } finally {
      _gatewayAutoRetryInFlight = false;
    }
  }

  /// Explicit recovery for an older Host that lost a claimed input. It never
  /// writes into the composer, and rechecks identity after the editor/sync wait.
  Future<bool> retryFailed(PendingPrompt prompt, String text) async {
    if (!_retryingFailed.add(prompt.requestId)) return false;
    try {
      final client = _client;
      if (client == null) return false;
      final operation = _ChatOperation(ref, client, _syncScope);
      if (!await waitForSync() || !_currentOperation(operation)) return false;
      final current = _pending.where((p) => p.requestId == prompt.requestId).firstOrNull;
      if (current == null ||
          !current.failed ||
          current.failureSeq != prompt.failureSeq ||
          _inboxIds().contains(prompt.requestId) ||
          _transcript.items.whereType<UserChatItem>().any((item) => item.requestId == prompt.requestId)) {
        return false;
      }
      final edited = text.trim();
      if (edited.isEmpty && current.attachments.isEmpty) return false;
      _pending = List.unmodifiable([
        for (final p in _pending) p.requestId == current.requestId ? p.failedAt(p.failureSeq!, editedText: edited) : p,
      ]);
      state = state.copyWith(pending: _placePending());
      final ok = await send(edited, attachments: current.attachments);
      if (!_currentOperation(operation)) return false;
      if (ok) {
        _pending = List.unmodifiable(_pending.where((p) => p.requestId != current.requestId));
        _publish();
      }
      return ok;
    } finally {
      _retryingFailed.remove(prompt.requestId);
    }
  }

  /// The watch this send was started against is gone (a new follow, another
  /// Host, a later stop): its answer can no longer be matched to the bubble.
  /// The optimistic bubble goes with it instead of waiting forever — a Host
  /// that did take the prompt still echoes it, and a send that never went out
  /// leaves its text to the screen (「没发出去」 hands it back to the composer).
  bool _retireSend(String requestId) {
    if (!ref.mounted) return false;
    if (_pending.any((p) => p.requestId == requestId)) {
      _pending = List.unmodifiable(_pending.where((p) => p.requestId != requestId));
      state = state.copyWith(pending: _placePending());
    }
    return false;
  }

  /// Prompts taken out of the inbox will not be put back (this app stopped
  /// owning that conversation first): their bubbles go, and the screen puts
  /// their text back, instead of leaving them waiting forever.
  List<PendingPrompt> _retireTaken(List<PendingPrompt> prompts) {
    if (prompts.isEmpty || !ref.mounted) return const [];
    final gone = {for (final prompt in prompts) prompt.requestId};
    _pending = List.unmodifiable(_pending.where((p) => !gone.contains(p.requestId)));
    state = state.copyWith(pending: _placePending());
    return List.unmodifiable(prompts);
  }

  /// A message went out: mark today's square of 过去一年的对话.
  void _sent() {
    if (!ref.mounted) return;
    ref.read(talkDaysProvider.notifier).count();
  }

  /// Retry the same text and attachment selections. Picking again is a new
  /// intent even if the name matches; encoding preserves text boundaries.
  static String _contentKey(String text, List<DraftAttachment> attachments) => jsonEncode([
    text,
    [for (final a in attachments) a.id],
  ]);

  /// Stage receipts or publish to the workspace when staging is unavailable.
  /// Images stay inline unless [images] is set.
  Future<({List<String> receipts, List<String> paths})> _stageFiles(
    _ChatOperation operation,
    List<DraftAttachment> attachments, {
    bool images = false,
  }) async {
    final receipts = <String>[];
    final paths = <String>[];
    final client = operation.client;
    for (final attachment in attachments) {
      if (attachment.isImage != images) continue;
      _requireCurrent(operation);
      try {
        final receipt = await client.tryStagePromptFile(sessionId, attachment.bytes, name: attachment.name);
        if (receipt != null) {
          receipts.add(receipt.receiptId);
        } else {
          _requireCurrent(operation);
          final file = await client.uploadWorkspaceFile(sessionId, attachment.bytes, name: attachment.name);
          paths.add(file.path);
        }
      } catch (e, stack) {
        Error.throwWithStackTrace(_UploadFailed(e), stack);
      }
      _requireCurrent(operation);
    }
    return (receipts: receipts, paths: paths);
  }

  /// `session/prompt` with the images of [attachments] inline and [staged]
  /// for its uploaded files. A model that reads text only (V4 Pro) refuses
  /// images at admission, recording nothing: the same request goes again
  /// with them staged as files, so the message still lands and tools can
  /// open them, and the returned notice says so. Remote workspace uploads
  /// supply paths instead of receipt IDs.
  Future<String?> _deliver(
    _ChatOperation operation,
    String text,
    List<DraftAttachment> attachments,
    ({List<String> receipts, List<String> paths}) staged, {
    required String requestId,
    required PromptMode mode,
    bool Function()? deliveryAllowed,
  }) async {
    final client = operation.client;
    final images = [
      for (final a in attachments)
        if (a.isImage) PromptImage.fromBytes(a.bytes, mediaType: a.mediaType!, name: a.name),
    ];
    Future<void> prompt(
      List<PromptImage> images,
      ({List<String> receipts, List<String> paths}) files, [
      String? bodyOverride,
    ]) {
      _requireCurrent(operation);
      if (deliveryAllowed != null && !deliveryAllowed()) {
        throw const DshClosedException('Prepared phone route source changed');
      }
      final body = bodyOverride ?? text;
      final paths = files.paths.map((path) => '- ${jsonEncode(path)}').join('\n');
      final content = paths.isEmpty
          ? body
          : [if (body.isNotEmpty) body, '${appL10n.stateWorkspaceFilesHint}\n$paths'].join('\n\n');
      return client.prompt(
        sessionId,
        content,
        images: images,
        fileReceiptIds: files.receipts,
        requestId: requestId,
        mode: mode,
        // No clientTimeZone: DSH needs an IANA name, which Dart can't provide; the
        // local process already runs with TZ set from the device (RuntimeController).
      );
    }

    try {
      await prompt(images, staged);
      return null;
    } on DshRemoteException catch (e) {
      if (images.isEmpty || !_imagesRefused(e)) {
        rethrow;
      }
      _requireCurrent(operation);
      // 纯文本模型拒图:图片理解开着且配好时先转文字描述随消息发,
      // 多模态模型不拒图走不到这里。转失败回落图片当文件发。
      final vision = ref.read(visionConfigProvider);
      if (vision.ready) {
        List<String>? descriptions;
        try {
          descriptions = [
            for (final a in attachments.where((a) => a.isImage))
              '【图片 ${a.name} 的文字描述】\n${await describeImage(vision, a.bytes, a.mediaType!)}',
          ];
        } catch (_) {
          descriptions = null;
        }
        _requireCurrent(operation);
        if (descriptions != null) {
          await prompt(const [], staged, [if (text.isNotEmpty) text, ...descriptions].join('\n\n'));
          return '图片已转成文字描述发给模型';
        }
      }
      if (!client.supportsFileUpload) rethrow;
      final uploaded = await _stageFiles(operation, attachments, images: true);
      await prompt(const [], (
        receipts: [...staged.receipts, ...uploaded.receipts],
        paths: [...staged.paths, ...uploaded.paths],
      ));
      return appL10n.stateChatTextOnlyModel;
    }
  }

  static bool _imagesRefused(Object e) =>
      e is DshRemoteException && e.details['reason'] == 'MODEL_DOES_NOT_SUPPORT_IMAGES';

  /// The banner for a send that did not go through.
  static ChatError _sendFailure(Object e) => switch (e) {
    _UploadFailed(:final cause) => chatError(cause, action: appL10n.stateAttachmentUploadFailed),
    // Older Remote Hosts may not support workspace uploads either.
    _ when _imagesRefused(e) => (text: appL10n.stateChatImageModelRequired, detail: null),
    _ => chatError(e, action: appL10n.stateSendFailed),
  };

  /// A current send without observed acceptance reaches this diagnostic.
  /// Keep content and arbitrary remote error text out of the process log.
  void _recordSendFailure(_ChatOperation operation, Object error, StackTrace stack, {required bool unknown}) {
    final cause = error is _UploadFailed ? error.cause : error;
    final stage = error is _UploadFailed ? 'attachment_upload' : 'prompt';
    final connection = ref.read(activeConnectionProvider).value;
    final host = connection != null && identical(connection.client, operation.client)
        ? connection.kind.name
        : 'unknown';
    appErrorLog.record(
      AppErrorSource.session,
      'chat_send_failure stage=$stage host=$host category=${chatFailureCategory(cause)} '
      'outcome_unknown=$unknown${chatFailureCode(cause)}',
      stack,
    );
  }

  /// A prompt response can overflow after dispatch. An upload overflow,
  /// however, cannot mean that the prompt was submitted.
  static bool _outcomeUnknown(Object error, List<DraftAttachment> attachments) {
    if (error is DshRemoteException && error.code == 'RESPONSE_TOO_LARGE') return attachments.isNotEmpty;
    final cause = error is _UploadFailed ? error.cause : error;
    return cause is DshTransportException || cause is DshCarrierLostException;
  }

  void dismissNotice() => state = state.copyWith(clearNotice: true);

  /// 「正在停止」 until the turn ends; a turn still going after 10 s gets its
  /// stop key back.
  void _beginStopping(_ChatOperation operation) {
    operation.stopAttempt = ++_stopAttempt;
    _stoppingOperation = operation;
    state = state.copyWith(stopping: true);
    _stopTimeout?.cancel();
    _stopTimeout = Timer(const Duration(seconds: 10), () {
      // The timeout only releases this attempt's button. It does not make a
      // late reply current again after the user has started another stop.
      if (operation.ref.mounted && identical(_client, operation.client) && operation.stopAttempt == _stopAttempt) {
        _stoppingOperation = null;
        state = state.copyWith(stopping: false);
      }
    });
  }

  /// 「正在停止」 is over: the turn ended, or the stop failed ([error]).
  void _endStopping([String? error]) {
    _stopTimeout?.cancel();
    _stoppingOperation = null;
    state = state.copyWith(stopping: false, error: error);
  }

  /// `session/cancel` behind 「正在停止」; false, with the stop key back and
  /// [failure] in the banner, when it did not go through.
  Future<bool> _stop(_ChatOperation operation, {String? failure}) async {
    if (!_currentOperation(operation)) return false;
    _beginStopping(operation);
    try {
      await operation.client.cancel(sessionId);
      return _currentOperation(operation);
    } catch (_) {
      if (_currentOperation(operation)) _endStopping(failure);
      return false;
    }
  }

  /// Resolves when 「正在停止」 is over: the stopped turn ended, the stop key
  /// came back after ten seconds, or the follow started over. Also when this
  /// build goes away (its listeners and stop timer go with it); the caller's
  /// operation is retired then.
  Future<void> _stopSettled() {
    if (!state.stopping) return Future.value();
    final settled = Completer<void>();
    void done() {
      if (!settled.isCompleted) settled.complete();
    }

    final unlisten = listenSelf((_, next) {
      if (!next.stopping) done();
    });
    final undispose = ref.onDispose(done);
    return settled.future.whenComplete(() {
      unlisten();
      undispose();
    });
  }

  /// A different turn may have started before cancel reached the Host. Wait
  /// for idle, not just the first turn/end or the stop button being released.
  Future<bool> _waitForIdleAfterStop(_ChatOperation operation) async {
    if (!_currentOperation(operation)) return false;
    if (!_transcript.running) return true;
    final idle = Completer<bool>();
    void done(bool result) {
      if (!idle.isCompleted) idle.complete(result);
    }

    final unlisten = listenSelf((_, next) {
      if (!_currentOperation(operation)) {
        done(false);
      } else if (!next.running) {
        done(true);
      }
    });
    final undispose = operation.ref.onDispose(() => done(false));
    try {
      return await idle.future.timeout(const Duration(seconds: 10), onTimeout: () => false);
    } finally {
      unlisten();
      undispose();
    }
  }

  /// Stop just this sent prompt. Its HTTP/RPC can be in flight before its
  /// echo or inbox slot arrives. Keep this follow alive until we can identify
  /// its own slot or running turn, even if the original room has closed.
  void Function() stopPrompt(String requestId) {
    final owner = ref;
    final client = _client;
    if (client == null) return () {};
    final lease = owner.keepAlive();
    late final Timer deadline;
    var closed = false;
    var scheduled = false;
    String? lastSlot;
    late final void Function() unlisten;
    late final void Function() undispose;
    void close() {
      if (closed) return;
      closed = true;
      deadline.cancel();
      unlisten();
      undispose();
      lease.close();
    }

    void check() {
      scheduled = false;
      if (closed) return;
      if (!owner.mounted || !identical(client, _client)) {
        close();
        return;
      }
      if (!state.controlReady) return;
      final echo = events
          .whereType<UserMessageEvent>()
          .where((e) => e.isHumanPrompt && !e.message.source.raw.containsKey('principal') && e.requestId == requestId)
          .firstOrNull;
      if (echo != null) {
        final turn = state.turns.reversed
            .where((t) => t.startSeq <= echo.seq && (t.endSeq == null || echo.seq <= t.endSeq!))
            .firstOrNull;
        if (turn == null) return;
        if (turn.running && state.runningTurn?.turn == turn.turn && !state.stopping) {
          unawaited(_stop(_ChatOperation(owner, client, _syncScope), failure: appL10n.stateChatStopFailed));
        }
        close();
        return;
      }
      final pending = state.pending.where((p) => p.requestId == requestId).firstOrNull;
      if (pending?.failed == true) {
        close();
        return;
      }
      if (pending != null && pending.inboxId != null && pending.inboxId != lastSlot) {
        lastSlot = pending.inboxId;
        unawaited(
          withdrawQueued(pending).then((ok) {
            if (ok) close(); // A concurrent claim will instead arrive as an echo.
          }),
        );
      }
    }

    unlisten = listenSelf((_, _) {
      if (!scheduled && !closed) {
        scheduled = true;
        scheduleMicrotask(check);
      }
    });
    undispose = owner.onDispose(close);
    // Same grace period as a closed chat screen. A lost, superseded HTTP
    // delivery may never acquire a durable identity on this host.
    deadline = Timer(const Duration(seconds: 60), close);
    check();
    return close;
  }

  /// A false send with this identity may still receive a durable echo.
  bool awaitingPromptOutcome(String requestId) => _unsettled?.requestId == requestId;

  /// The stop key. What waits in the inbox then goes right away, as if the
  /// turn had ended: DSH keeps the inbox across a stop but starts no turn
  /// for it, so once the stopped turn has actually ended, the last waiting
  /// prompt that can go again is taken out and put back, which wakes the
  /// queue (a tail that cannot go again — attachments sent elsewhere — must
  /// not strand everything ahead of it). Putting it back before the turn
  /// ends would only queue it behind the dying turn and lose the wake.
  /// Resolves to what could not be put back (the screen returns it to the
  /// composer).
  Future<List<PendingPrompt>> cancel() async {
    final client = _client;
    if (client == null || !_canControl || !state.running || state.stopping) return const [];
    final operation = _ChatOperation(ref, client, _syncScope);
    if (!await _stop(operation, failure: appL10n.stateChatStopFailed) || !_currentOperation(operation)) {
      return const [];
    }
    // Nothing that can wake the queue: the stop alone is the whole job, and
    // the key must not wait on the turn winding down.
    if (!_waiting().any((p) => p.resendable)) return const [];
    if (!await _waitForIdleAfterStop(operation) || !_currentOperation(operation)) return const [];
    // Re-pick after idle: the dying turn may have claimed some of the queue.
    final last = _waiting().where((p) => p.resendable).lastOrNull;
    if (last == null || !await _takeOut(operation, last)) return const [];
    if (!_currentOperation(operation)) return _retireTaken([last]);
    return _putBack(operation, [last]);
  }

  /// 「立即发送」: stops the running turn so [prompt] goes right away, in its
  /// place among what else waits (「发送」 does the same for a prompt left
  /// waiting with no turn running). It is taken out of the inbox first: gone
  /// already means the agent has read it, and nothing is stopped. After the
  /// old turn ends it goes back, which starts the next turn. If the stop
  /// fails, the removed prompt stays visible for retry. Prompts queued
  /// behind it go back after it, or they would overtake it. Resolves to what
  /// could not be put back (the screen returns it to the composer).
  Future<List<PendingPrompt>> sendNow(PendingPrompt prompt) async {
    final client = _client;
    if (client == null || !_canControl || prompt.isAutomatic || prompt.inboxId == null || !prompt.resendable) {
      return const [];
    }
    final operation = _ChatOperation(ref, client, _syncScope);
    final hostScope = _approvalScope;
    final behind = [
      for (final p in _waiting().skipWhile((p) => p.requestId != prompt.requestId).skip(1))
        if (p.slot == InboxSlot.nextTurn && p.resendable) p,
    ];
    if (!await _takeOut(operation, prompt)) return const [];
    if (!_currentOperation(operation)) return _retireTaken([prompt]);
    if (_transcript.running) {
      final accepted = await _stop(operation);
      final idle = accepted && await _waitForIdleAfterStop(operation);
      if (!idle || !_currentOperation(operation)) {
        // Keep the removed prompt on the same Host even if its follow changed.
        // A replacement Host must never get the old Host's text or attachments.
        if (ref.mounted && identical(hostScope, _approvalScope)) {
          _finishMoving(operation, prompt.requestId);
          final existing = _pending.where((p) => p.requestId == prompt.requestId).firstOrNull;
          if (existing != null) {
            _pending = List.unmodifiable([
              for (final p in _pending) identical(p, existing) ? p.failedAt(_transcript.cursor) : p,
            ]);
          } else if (!_inboxIds().contains(prompt.requestId) &&
              !_transcript.items.whereType<UserChatItem>().any((item) => item.requestId == prompt.requestId)) {
            // A fresh follow can have already removed the local optimistic copy.
            _pending = List.unmodifiable([..._pending, prompt.failedAt(_transcript.cursor)]);
          }
          state = state.copyWith(pending: _placePending(), error: appL10n.stateChatStopFailed);
        }
        return const [];
      }
    }
    final moved = [prompt];
    for (final p in behind) {
      if (!_currentOperation(operation)) return _retireTaken(moved);
      if (await _takeOut(operation, p)) moved.add(p);
    }
    if (!_currentOperation(operation)) return _retireTaken(moved);
    return _putBack(operation, moved);
  }

  /// Takes [prompt] out of the inbox to send it again ([_putBack]); its
  /// bubble stays, as one of ours if it was sent elsewhere. False when it
  /// was gone already (read by the agent, or withdrawn elsewhere) or the
  /// call failed.
  Future<bool> _takeOut(_ChatOperation operation, PendingPrompt prompt) async {
    if (prompt.isAutomatic || !_currentOperation(operation)) return false;
    if (!_pending.any((p) => p.requestId == prompt.requestId)) {
      _pending = List.unmodifiable([
        ..._pending,
        PendingPrompt(
          requestId: prompt.requestId,
          text: prompt.text,
          time: prompt.time,
          mode: prompt.mode,
          sourceKind: prompt.sourceKind,
          sourceForm: prompt.sourceForm,
        ),
      ]);
      // The selected queue card can outlive its echo arriving from the Host.
      _dropEchoed(_transcript.events);
    }
    _moving[prompt.requestId] = operation;
    state = state.copyWith(pending: _placePending());
    try {
      await operation.client.updateQueue(sessionId, prompt.inboxId!, remove: true);
      return _currentOperation(operation);
    } catch (e) {
      if (!_currentOperation(operation)) return false;
      _finishMoving(operation, prompt.requestId);
      if (e is! DshRemoteException || e.code != 'session/queue-item-not-found') {
        _showError(chatError(e, action: appL10n.stateSendFailed));
      }
      _publish();
      return false;
    }
  }

  /// Sends [prompts] again, in order, after [_takeOut]: each under a new
  /// request id (the Host keeps every id it took, even once the input left
  /// its queue, and would only acknowledge the old one again), its bubble
  /// following it; files staged anew (taking a prompt out retired their
  /// receipts), an interjection as one again. The first to arrive after a
  /// stop starts the next turn. Resolves to the ones that did not make it
  /// back; their bubbles go and the banner says why.
  Future<List<PendingPrompt>> _putBack(_ChatOperation operation, List<PendingPrompt> prompts) async {
    final lost = <PendingPrompt>[];
    Object? failure;
    for (final taken in prompts) {
      if (!_currentOperation(operation)) return _retireTaken([...lost, taken]);
      // A retry after an unclear answer keeps this id ([_unsettled]).
      final prompt = _reissue(taken);
      try {
        await _deliver(
          operation,
          prompt.text,
          prompt.attachments,
          await _stageFiles(operation, prompt.attachments),
          requestId: prompt.requestId,
          mode: prompt.slot == InboxSlot.nextStep ? PromptMode.steer : PromptMode.queue,
        );
        if (!_currentOperation(operation)) return const [];
        // Back in the inbox: taking it out does not withdraw it.
        _withdrawn.remove(prompt.requestId);
      } catch (e) {
        if (!_currentOperation(operation)) return const [];
        // Its echo already came: it got there.
        if (!_pending.any((p) => p.requestId == prompt.requestId)) continue;
        lost.add(prompt);
        failure = e;
        if (_outcomeUnknown(e, prompt.attachments)) {
          _unsettled = (content: _contentKey(prompt.text, prompt.attachments), requestId: prompt.requestId);
        }
      } finally {
        if (_currentOperation(operation)) _finishMoving(operation, prompt.requestId);
      }
    }
    // Never return a retired Host's content into the replacement composer.
    if (!_currentOperation(operation)) return const [];
    if (failure != null) {
      final gone = {for (final p in lost) p.requestId};
      _pending = List.unmodifiable(_pending.where((p) => !gone.contains(p.requestId)));
      _showError(_sendFailure(failure));
    }
    _publish();
    return lost;
  }

  /// [prompt]'s bubble and move under a new request id, for [_putBack].
  PendingPrompt _reissue(PendingPrompt prompt) {
    final id = _requestId();
    _pending = List.unmodifiable([for (final p in _pending) p.requestId == prompt.requestId ? p.withRequestId(id) : p]);
    if (_moving.remove(prompt.requestId) case final operation?) _moving[id] = operation;
    return prompt.withRequestId(id);
  }

  /// Moves a queued prompt into the running turn (`session/updateQueue` steer).
  Future<bool> steerQueued(PendingPrompt prompt) async {
    final id = prompt.inboxId;
    final client = _client;
    if (prompt.isAutomatic || id == null || client == null || !_canControl) return false;
    final operation = _ChatOperation(ref, client, _syncScope);
    try {
      await client.updateQueue(sessionId, id, steer: true);
      return _currentOperation(operation);
    } on DshRemoteException catch (e) {
      if (!_currentOperation(operation)) return false;
      _showError(
        e.code == 'session/steer-unavailable'
            ? (text: appL10n.stateChatTurnEnded, detail: null)
            : chatError(e, action: appL10n.stateChatSteerFailed),
      );
      return false;
    } catch (e) {
      if (!_currentOperation(operation)) return false;
      _showError(chatError(e, action: appL10n.stateChatSteerFailed));
      return false;
    }
  }

  /// Takes a prompt back out of the inbox before the agent reads it; the
  /// caller puts its text and attachments back into the composer.
  Future<bool> withdrawQueued(PendingPrompt prompt) async {
    final id = prompt.inboxId;
    final client = _client;
    if (prompt.isAutomatic || id == null || client == null || !_canControl) return false;
    final operation = _ChatOperation(ref, client, _syncScope);
    try {
      await client.updateQueue(sessionId, id, remove: true);
    } on DshRemoteException catch (e) {
      if (!_currentOperation(operation)) return false;
      _showError(
        e.code == 'session/queue-item-not-found'
            ? (text: appL10n.stateChatUndoTooLate, detail: null)
            : chatError(e, action: appL10n.stateChatUndoFailed),
      );
      return false;
    } catch (e) {
      if (!_currentOperation(operation)) return false;
      _showError(chatError(e, action: appL10n.stateChatUndoFailed));
      return false;
    }
    if (!_currentOperation(operation)) return false;
    _pending = List.unmodifiable(_pending.where((p) => p.requestId != prompt.requestId));
    _publish();
    return true;
  }

  /// 执行已授权的 read_web:提取当前页交桥后答 allowed-once;
  /// 提取/交文字失败答 rejected 并报给老婆,AI 那边明确知道没读成。
  Future<bool> _executeReadWeb(ApprovalRequest request) async {
    final client = _client;
    if (client == null) return false;
    try {
      await deliverReadWebPage(client, request);
      await client.respondApproval(request, ApprovalDecision.allowOnce);
      return true;
    } catch (e) {
      try {
        await client.respondApproval(request, ApprovalDecision.reject);
      } catch (_) {
        // 审批可能已被别处答掉;失败原因照样报给老婆。
      }
      if (ref.mounted) {
        final detail = e is StateError ? e.message : '页面文字没取到';
        state = state.copyWith(error: '读当前页没成:$detail');
      }
      return false;
    }
  }

  Future<bool> respond(ApprovalRequest request, ApprovalDecision decision) async {
    // read_web 同意 = 壳先提取当前页交文字、成功才答 allowed-once;失败答 rejected。
    if (request.toolName == readWebToolName && decision == ApprovalDecision.allowOnce) {
      return _executeReadWeb(request);
    }
    // dsh_control 同意 = 壳先执行、成功才答 allowed-once;拒绝直接答 rejected。
    if (request.toolName == dshControlToolName && decision == ApprovalDecision.allowOnce) {
      final control = DshControlRequest.parse(request, _transcript.items);
      if (control != null) {
        await _executeDshControl(request, control, confirmed: true);
        return true;
      }
      // Fail closed: an unparseable dsh_control (missing callId, unknown
      // args) must never fall through to a generic allow-once.
      try {
        await _client?.respondApproval(request, ApprovalDecision.reject);
      } catch (_) {}
      if (ref.mounted) {
        state = state.copyWith(error: '这次 AI 操作读不到具体内容，已拒绝，没有执行。');
      }
      return false;
    }
    final scope = _approvalScope;
    try {
      await _client?.respondApproval(request, decision);
      return _client != null;
    } catch (e) {
      if (ref.mounted && identical(scope, _approvalScope)) {
        _showError(chatError(e, action: appL10n.stateChatApprovalFailed));
      }
      return false;
    }
  }

  Future<bool> answer(UserQuestionRequest request, List<QuestionAnswer> answers) async {
    final scope = _approvalScope;
    try {
      await _client?.answerQuestion(request, answers);
      return true;
    } catch (e) {
      if (!ref.mounted || !identical(scope, _approvalScope)) return false;
      _showError(chatError(e, action: appL10n.stateChatAnswerFailed));
      return false;
    }
  }

  /// Settles the pending Host waterfall as rejected. Keep the card until the
  /// Host/client cancellation event removes it; an RPC failure leaves it retryable.
  Future<bool> rejectQuestion(UserQuestionRequest request) async {
    final client = _client;
    if (client == null) return false;
    final scope = _approvalScope;
    try {
      await client.rejectQuestion(
        request,
        code: 'ASK_CANCELLED',
        message: 'The user declined to answer this question.',
      );
      return true;
    } catch (e) {
      if (ref.mounted && identical(scope, _approvalScope)) {
        _showError(chatError(e, action: appL10n.stateChatAnswerFailed));
      }
      return false;
    }
  }

  /// Switches the model for this session (takes effect on the next request).
  Future<bool> setModel(ModelSelection selection) async {
    final owner = ref;
    if (!owner.mounted) return false;
    final client = _client;
    if (client == null) return false;
    final generation = client.mux.generation;
    final attempt = Object();
    _modelChange = attempt;
    // Model selection is valid before the first follow snapshot. Its owner
    // is the build/client/mux and latest choice, not the send/stop sync gate.
    bool current() =>
        owner.mounted &&
        identical(ref, owner) &&
        identical(_client, client) &&
        identical(client.mux.generation, generation) &&
        identical(_modelChange, attempt);
    final previous = _model;
    _pendingLocalModel = selection;
    _model = selection;
    state = state.copyWith(model: selection);
    try {
      if (!current()) return false;
      final result = await client.setModelResult(
        sessionId,
        provider: selection.provider,
        model: selection.model,
        reasoningEffort: selection.reasoningEffort,
      );
      if (!current()) return false;
      _model = result.selected;
      _pendingLocalModel = result.selected;
      switch (result.defaultSave?.status) {
        case ModelDefaultSaveStatus.failed:
          _defaultModelSaveFailed = true;
        case ModelDefaultSaveStatus.saved || ModelDefaultSaveStatus.skipped:
          _defaultModelSaveFailed = false;
        case ModelDefaultSaveStatus.unknown || null:
          break;
      }
      state = state.copyWith(model: result.selected, defaultModelSaveFailed: _defaultModelSaveFailed);
      // Old hosts do not acknowledge persistence; a fresh catalog is still
      // useful, but is never presented as proof that the default was saved.
      ref.invalidate(modelCatalogProvider);
      return current();
    } catch (e) {
      if (!current()) return false;
      _pendingLocalModel = null;
      _model = previous;
      final failure = chatError(e, action: appL10n.stateChatModelSwitchFailed);
      state = ChatState(
        items: state.items,
        running: state.running,
        streamLost: state.streamLost,
        syncing: state.syncing,
        resyncing: state.resyncing,
        stopping: state.stopping,
        title: state.title,
        approvals: state.approvals,
        questions: state.questions,
        hasMoreHistory: state.hasMoreHistory,
        loading: state.loading,
        loadingOlder: state.loadingOlder,
        error: failure.text,
        errorDetail: failure.detail,
        syncError: state.syncError,
        defaultModelSaveFailed: _defaultModelSaveFailed,
        connection: state.connection,
        model: previous,
        pending: state.pending,
        autoApprove: state.autoApprove,
        autoAnswered: state.autoAnswered,
        commands: state.commands,
        turns: state.turns,
        todos: state.todos,
        goal: state.goal,
        conversationContinuation: state.conversationContinuation,
        clockSkew: state.clockSkew,
        isBranch: state.isBranch,
        branchParentId: state.branchParentId,
        forkBoundarySeq: state.forkBoundarySeq,
      );
      return false;
    } finally {
      if (identical(_modelChange, attempt)) _modelChange = null;
    }
  }

  Future<void> loadOlder() async {
    final client = _client;
    final oldest = _transcript.oldestSeq;
    if (client == null || oldest == null || !_hasMoreVisibleHistory || state.loadingOlder) {
      return;
    }
    final owner = ref;
    final generation = client.mux.generation;
    final request = _historyRead = Object();
    bool current() =>
        owner.mounted &&
        identical(_historyRead, request) &&
        identical(_client, client) &&
        identical(client.mux.generation, generation);
    state = state.copyWith(loadingOlder: true);
    try {
      // Same window as the official web client: back to a turn start (at
      // least 50 messages, two turns), so the oldest loaded turn keeps its
      // `turn/start` (footnote, fold); 500 caps one giant turn.
      final page = await client.history(
        sessionId,
        throughSeq: _transcript.newestSeq ?? oldest,
        beforeSeq: oldest,
        maxMessages: 500,
        turnWindow: const TurnWindow(50, 2),
      );
      if (!current()) return;
      _transcript.prependHistory(page);
      _dropEchoed(page.events);
      // A done event may have arrived before its run was loaded. Fold the
      // merged log in seq order so paging cannot resurrect a finished command.
      _transcript.events.forEach(_applyCommandEvent);
      _historyRead = null;
      state = state.copyWith(loadingOlder: false);
      _publish();
    } catch (e) {
      if (!current()) return;
      _historyRead = null;
      final failure = chatError(e, action: appL10n.stateChatHistoryFailed);
      state = state.copyWith(loadingOlder: false, error: failure.text, errorDetail: failure.detail);
    }
  }

  /// Pages in the stretch a merged snapshot window skipped over
  /// ([ChatTranscript.historyGap]), newest page first, until the loaded log
  /// is contiguous again. A failed page keeps everything already shown and
  /// says so; it does not retry on its own.
  Future<void> _fillHistoryGap(DshClient client, Object listener) async {
    if (_gapFill != null) return;
    final owner = ref;
    final generation = client.mux.generation;
    final request = _gapFill = Object();
    bool current() =>
        owner.mounted &&
        identical(_gapFill, request) &&
        identical(listener, _listenOwner) &&
        identical(_client, client) &&
        identical(client.mux.generation, generation);
    try {
      while (current()) {
        final gap = _transcript.historyGap;
        if (gap == null) return;
        final page = await client.history(sessionId, throughSeq: gap.toSeq, beforeSeq: gap.toSeq + 1, maxMessages: 500);
        if (!current()) return;
        final usable = page.events.where((e) => e.seq >= gap.fromSeq && e.seq <= gap.toSeq).toList();
        if (usable.isEmpty) {
          // The Host has nothing for a stretch its own window skipped:
          // keep what is shown and say the middle could not be loaded.
          final failure = chatError(
            StateError('history gap ${gap.fromSeq}..${gap.toSeq} unfillable'),
            action: appL10n.stateChatHistoryFailed,
          );
          state = state.copyWith(error: failure.text, errorDetail: failure.detail);
          return;
        }
        _transcript.mergeHistoryPage(HistoryPage(usable, page.hasMore));
        _dropEchoed(usable);
        _transcript.events.forEach(_applyCommandEvent);
        _publish();
      }
    } catch (e) {
      if (!current()) return;
      final failure = chatError(e, action: appL10n.stateChatHistoryFailed);
      state = state.copyWith(error: failure.text, errorDetail: failure.detail);
    } finally {
      if (identical(_gapFill, request)) _gapFill = null;
    }
  }

  void dismissError() => state = state.copyWith(clearError: true);

  void dismissDefaultModelSaveWarning() {
    _defaultModelSaveFailed = false;
    state = state.copyWith(defaultModelSaveFailed: false);
  }

  // ---------------------------------------------------------------------------
  // Message actions. DSH 0.2.1 cannot edit, regenerate or rewind a session in
  // place (the log is append-only); branching is `session/fork` at an exact
  // event prefix, and the fork opens as a new conversation.

  /// Shows [message] in the error banner (failures of message actions that
  /// live outside this controller, e.g. feedback).
  void reportError(String message) => state = state.copyWith(error: message);

  /// The banner for a failed action, with its raw error folded under it.
  void _showError(ChatError failure) => state = state.copyWith(error: failure.text, errorDetail: failure.detail);

  /// Per-message lookups over the loaded log, valid until it changes.
  (int?, int?)? _lookupKey;
  final Map<int, int?> _branchPoints = {};
  final Map<int, String?> _replyIds = {};
  final Map<int, String?> _userIds = {};

  void _checkLookups() {
    final key = (_transcript.oldestSeq, _transcript.newestSeq);
    if (key == _lookupKey) return;
    _lookupKey = key;
    _branchPoints.clear();
    _replyIds.clear();
    _userIds.clear();
  }

  /// Where "从这里分叉" cuts for [item]: the `turn/end` of the turn it
  /// closes; null when it is not the last thing of a finished turn (the
  /// official web client's rule).
  int? branchPointAfter(AssistantChatItem item) {
    final seq = item.seq;
    if (seq == null || item.streaming) return null;
    _checkLookups();
    return _branchPoints.putIfAbsent(seq, () => forkPointAfterReply(_transcript.eventsFrom(seq), seq));
  }

  /// DSH `message.id` of the durable reply [item] (the feedback target).
  String? replyMessageId(AssistantChatItem item) {
    final seq = item.seq;
    if (seq == null || item.streaming) return null;
    _checkLookups();
    return _replyIds.putIfAbsent(seq, () {
      for (final event in _transcript.eventsFrom(seq)) {
        if (event.seq == seq) {
          final id = event is AssistantMessageEvent ? event.message.id : '';
          return id.isEmpty ? null : id;
        }
        if (event.seq > seq) break;
      }
      return null;
    });
  }

  /// DSH `message.id` of the durable user prompt [item].
  String? userMessageId(UserChatItem item) {
    final seq = item.seq;
    _checkLookups();
    return _userIds.putIfAbsent(seq, () {
      for (final event in _transcript.eventsFrom(seq)) {
        if (event.seq == seq) {
          final id = event is UserMessageEvent ? event.message.id : '';
          return id.isEmpty ? null : id;
        }
        if (event.seq > seq) break;
      }
      return null;
    });
  }

  /// The one fork this conversation is making, by request key. A repeat of
  /// the same request (double tap, a second list showing the same message)
  /// joins it instead of forking a second same-name child; a different
  /// fork while one is in flight is refused, as the message actions
  /// already refuse it in the UI. Cleared when the fork settles.
  (String, Future<ForkOutcome?>)? _forkFlight;

  Future<ForkOutcome?> _joinFork(String key, Future<ForkOutcome?> Function() start) {
    final flight = _forkFlight;
    if (flight != null) return flight.$1 == key ? flight.$2 : Future.value(null);
    final future = start();
    _forkFlight = (key, future);
    unawaited(
      future.then<void>(
        (_) {
          if (identical(_forkFlight?.$2, future)) _forkFlight = null;
        },
        onError: (_) {
          if (identical(_forkFlight?.$2, future)) _forkFlight = null;
        },
      ),
    );
    return future;
  }

  /// "从这里分叉": a new conversation with everything through [item]'s turn.
  /// Null on failure (the reason is in [ChatState.error]).
  Future<ForkOutcome?> branchAfter(AssistantChatItem item) {
    final cut = branchPointAfter(item);
    if (cut == null) {
      state = state.copyWith(error: appL10n.stateChatBranchLastReply);
      return Future.value(null);
    }
    return _joinFork('branch:$cut', () => _forkAt(cut));
  }

  /// "编辑后重发": a new conversation with everything before [item], so the
  /// prompt can be rewritten and sent again there (「重新回答」 sends it
  /// again as it was). Null on failure; [action] names what failed in the
  /// error banner. [edited] distinguishes the two in the version index.
  ///
  /// The version record is written here, inside the fork transaction, not
  /// by the caller after checking it is still current: once the engine has
  /// made the child it exists whatever happens to this action, and a child
  /// with no version record is a same-name naked branch in the drawer. If
  /// the action went stale meanwhile the record is marked orphaned, so the
  /// child stays identifiable and recoverable by hand instead of hidden.
  Future<ForkOutcome?> forkBeforePrompt(UserChatItem item, {String? action, bool edited = false}) =>
      _joinFork('prompt:${item.seq}:${edited ? 'edit' : 'regen'}', () async {
        final client = _client;
        if (client == null) return null;
        final host = ref.read(activeHostProvider);
        final operation = _ChatOperation(ref, client, _syncScope);
        if (!_currentOperation(operation)) return null;
        var cut = forkPointBeforePrompt(_transcript.events, item.seq);
        if (cut == null && item.seq > 0) {
          // The prompt opens the loaded window: read what came right before it.
          try {
            final page = await client.history(sessionId, throughSeq: item.seq - 1, turnWindow: const TurnWindow(4, 2));
            if (!_currentOperation(operation)) return null;
            cut = forkPointBeforePrompt(page.events, item.seq);
          } catch (e) {
            if (!_currentOperation(operation)) return null;
            _showError(chatError(e, action: appL10n.stateChatEarlierHistoryFailed));
            return null;
          }
        }
        if (cut == null) {
          state = state.copyWith(error: appL10n.stateChatNoEarlierHistory);
          return null;
        }
        return _forkAt(
          cut,
          action: action,
          operation: operation,
          bumpTitle: false,
          version: (host: host, promptSeq: item.seq, edited: edited),
        );
      });

  Future<ForkOutcome?> _forkAt(
    int cut, {
    String? action,
    _ChatOperation? operation,
    bool bumpTitle = true,
    ({HostRef host, int promptSeq, bool edited})? version,
  }) async {
    final client = operation?.client ?? _client;
    if (client == null) return null;
    final owner = operation ?? _ChatOperation(ref, client, _syncScope);
    if (!_currentOperation(owner)) return null;
    // Captured before the fork: recording the child must not depend on
    // this conversation still being the current one when it lands.
    final branchOrigins = ref.read(branchOriginLinksProvider.notifier);
    final versions = version == null ? null : ref.read(replyVersionsProvider.notifier);
    try {
      final outcome = await client.forkAt(sessionId, cut, sourceTitle: state.title, bumpTitle: bumpTitle);
      // 普通分支引擎不记 parentSession,本地记 child→parent,分支顶部
      // 提示行靠它点回原对话(分支/编辑重发/重新回答都汇到这里)。
      // fork 已存在,即使本次操作已过期也照记。
      branchOrigins.record(childId: outcome.sessionId, parentId: sessionId);
      final current = _currentOperation(owner);
      if (version != null) {
        await versions!.recordFork(
          version.host,
          parentSessionId: sessionId,
          parentPromptSeq: version.promptSeq,
          childSessionId: outcome.sessionId,
          edited: version.edited,
          orphaned: !current,
        );
      }
      if (current && ref.read(mainSessionProvider) == sessionId) {
        // Forking the main chat moves the pointer (and greetings) to the
        // child she is about to open; ensure pauses the old set as strays.
        ref.read(mainSessionProvider.notifier).setMain(outcome.sessionId);
        unawaited(() async {
          try {
            await seedBuiltInProactiveGreetings(
              client,
              sessionId: outcome.sessionId,
              timeZone: await detectDeviceTimeZone(),
            );
          } on Object {
            // Greeting seed retries on next drawer ensure.
          }
        }());
      }
      return current ? outcome : null;
    } catch (e) {
      if (!_currentOperation(owner)) return null;
      _showError(chatError(e, action: action ?? appL10n.stateChatBranchFailed));
    }
    return null;
  }
}

/// Slash commands of one session by id: folds the log-only `command/run` /
/// `command/done` pairs and holds local failures without a durable id. The
/// sorted [view] is rebuilt only after a change (the chat list compares its
/// inputs by identity).
class CommandLog {
  final _byId = <String, CommandNotice>{};
  List<CommandNotice>? _view;

  CommandNotice? operator [](String id) => _byId[id];

  void operator []=(String id, CommandNotice notice) {
    _byId[id] = notice;
    _view = null;
  }

  void remove(String id) {
    if (_byId.remove(id) != null) _view = null;
  }

  void removeWhere(bool Function(String id, CommandNotice notice) test) {
    final before = _byId.length;
    _byId.removeWhere(test);
    if (_byId.length != before) _view = null;
  }

  /// Folds one durable event; other event types are ignored.
  void apply(SessionLogEvent event) {
    final id = event.data['commandId'];
    if (id is! String) return;
    switch (event.type) {
      case 'command/run':
        final name = event.data['name'];
        final args = event.data['args'];
        final existing = _byId[id];
        this[id] = existing == null
            ? CommandNotice(
                id: id,
                name: name is String ? name : '',
                args: args is String ? args : null,
                seq: event.seq,
              )
            : existing.copyWith(name: name is String ? name : null, args: args is String ? args : null, seq: event.seq);
      case 'command/done':
        final existing = _byId[id];
        if (existing == null) return; // its run is outside the loaded window
        final text = event.data['text'];
        this[id] = existing.copyWith(
          done: true,
          success: event.data['kind'] == 'success',
          text: text is String ? text : null,
        );
    }
  }

  /// Durable commands in seq order, then local ones in insertion order.
  List<CommandNotice> get view {
    if (_view case final view?) return view;
    if (_byId.isEmpty) return _view = const [];
    final durable = [
      for (final c in _byId.values)
        if (c.seq != null) c,
    ]..sort((a, b) => a.seq!.compareTo(b.seq!));
    return _view = List.unmodifiable([
      ...durable,
      for (final c in _byId.values)
        if (c.seq == null) c,
    ]);
  }
}

/// Ownership of one asynchronous send/stop/fork transaction. A superseded stop
/// cannot remove or replay an inbox belonging to its successor.
class _ChatOperation {
  _ChatOperation(this.ref, this.client, this.syncScope) : generation = client.mux.generation;

  final Ref ref;
  final DshClient client;
  final MuxGeneration? generation;
  final Object syncScope;
  int? stopAttempt;
}

class _ObsoleteChatOperation implements Exception {
  const _ObsoleteChatOperation();
}

/// A file of the prompt could not be staged.
class _UploadFailed implements Exception {
  const _UploadFailed(this.cause);
  final Object cause;
}

final _random = Random.secure();

/// RFC 4122 v4 id for `session/prompt` (lets the echo be matched to the
/// optimistic bubble; retries with the same id are idempotent on DSH).
String _requestId() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

final chatProvider = NotifierProvider.autoDispose.family<ChatController, ChatState, String>(ChatController.new);
