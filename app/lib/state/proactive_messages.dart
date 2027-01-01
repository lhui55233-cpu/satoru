import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pets/pet_signals.dart' show agentIdentityProvider;
import 'android_features.dart';
import 'connection_state.dart';
import 'hidden_messages_state.dart';
import 'hosts_state.dart';
import 'main_session_state.dart';
import 'notify_state.dart';
import 'proactive_greetings.dart';
import 'proactive_policy.dart';
import 'session_attention_state.dart';
import 'sessions_state.dart';

final proactiveProvider = NotifierProvider<ProactiveController, ProactiveStatus>(ProactiveController.new);

class ProactiveStatus {
  factory ProactiveStatus(Map<String, dynamic> raw, {bool ready = false, String note = ''}) {
    final values = Map<String, dynamic>.of(raw);
    var invalid = false;
    void reject(String key) {
      invalid = true;
      values.remove(key);
    }

    for (final key in ['limit', 'from', 'until', 'unread', 'sent', 'checks', 'last', 'due']) {
      if (!values.containsKey(key)) continue;
      final n = values[key];
      if (n is! int || n < 0 || (key == 'limit' && (n < 1 || n > 6)) || ((key == 'from' || key == 'until') && n > 23)) {
        reject(key);
      }
    }
    for (final key in ['session', 'pending', 'style', 'day']) {
      final value = values[key];
      if (value != null && (value is! String || (key == 'session' && value.trim().isEmpty))) reject(key);
    }
    if (invalid) {
      values.remove('session');
      values.remove('pending');
      note = '本机偏好异常，主动消息已暂停。请重新设置并确认绑定。';
    }
    return ProactiveStatus._(Map.unmodifiable(values), ready, note);
  }

  ProactiveStatus._(this.values, this.ready, this.note);
  final Map<String, dynamic> values;
  final bool ready;
  final String note;
  String? get session => values['session'] as String?;
  String get style => values['style'] as String? ?? '';
  int number(String key, [int fallback = 0]) => values[key] as int? ?? fallback;
  int get limit => number('limit', 3);
  int get from => number('from', 23);
  int get until => number('until', 8);
  int get unread => number('unread');
  bool due(DateTime now) {
    final today = values['day'] == localDay(now);
    return candidateDue(
      now,
      from: from,
      until: until,
      limit: limit,
      sent: today ? number('sent') : 0,
      checks: today ? number('checks') : 0,
      lastSent: number('last'),
      due: number('due'),
      unread: unread > 0,
    );
  }
}

// The existing Android shell owns the timer. A stopped process never starts another engine.
class ProactiveController extends Notifier<ProactiveStatus> {
  static const _key = 'satoru_proactive_local_v1';
  final _random = Random.secure();
  bool _busy = false;
  int _revision = 0;
  late SharedPreferences _prefs;
  Timer? _timer;
  Future<void> _writes = Future.value();

  @override
  ProactiveStatus build() {
    ref.onDispose(() => _timer?.cancel());
    if (ref.read(operatingSystemProvider) == 'android') {
      ref.listen(viewedChatProvider, (_, next) {
        if (next != null) _readIfViewed();
      });
      unawaited(_load());
    }
    return ProactiveStatus({});
  }

  Future<void> _load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final saved = jsonDecode(_prefs.getString(_key) ?? '{}') as Map<String, dynamic>;
      state = ProactiveStatus(saved, ready: true);
      _readIfViewed();
      _arm();
    } catch (_) {
      if (ref.mounted) state = ProactiveStatus({}, note: '读取设置失败，主动消息已停用');
    }
  }

  void _arm() {
    _timer?.cancel();
    if (state.session != null) {
      _timer = Timer.periodic(const Duration(minutes: 1), (_) => unawaited(check()));
    }
  }

  void _readIfViewed() {
    final id = state.session;
    if (id != null && state.unread > 0 && isViewedChat(ref.read(viewedChatProvider), HostRef.local, id)) {
      unawaited(_save({'unread': 0}));
    }
  }

  Future<bool> _save(Map<String, dynamic> edits) async {
    final merged = {...state.values, ...edits};
    state = ProactiveStatus(merged, ready: true, note: edits.containsKey('session') ? '' : state.note);
    final validated = state.values;
    var ok = false;
    _writes = _writes.then((_) async {
      try {
        ok = await _prefs.setString(_key, jsonEncode(validated));
      } catch (_) {
        ok = false;
      }
    });
    await _writes;
    if (!ok && ref.mounted) {
      _timer?.cancel();
      state = ProactiveStatus({}, note: '本机保存失败，本次运行已暂停，请重启后检查设置');
    }
    return ok;
  }

  Future<void> configure({bool? enabled, int? limit, int? from, int? until, String? style}) async {
    if (!state.ready) return;
    _revision++;
    final id = ref.read(mainSessionProvider);
    if (enabled == true && (id == null || !ref.read(activeHostProvider).isLocal)) return;
    final previous = state.session;
    if (enabled != null && previous != null) {
      unawaited(ref.read(notifyChannelProvider).cancel(notifyGroup(HostRef.local, previous), 'proactive'));
    }
    await _save({
      if (enabled != null) ...{
        'session': enabled ? id : null,
        'pending': null,
        'unread': 0,
        'due': nextCandidate(DateTime.now(), _random).millisecondsSinceEpoch,
      },
      'limit': ?limit,
      'from': ?from,
      'until': ?until,
      'style': ?style,
    });
    if (ref.mounted) _arm();
  }

  void _note(String text) {
    if (ref.mounted && state.ready) state = ProactiveStatus(state.values, ready: true, note: text);
  }

  Future<Map<String, dynamic>> _post(DshClient client, Map<String, Object?> body) async {
    final response = await client.connection.postJson(
      '/dsh-go/v1/proactive',
      body,
      timeout: const Duration(seconds: 55),
    );
    if (response.statusCode != 200) throw StateError('bridge ${response.statusCode}');
    return jsonDecode(response.text) as Map<String, dynamic>;
  }

  Future<void> check({bool test = false}) async {
    if (_busy || !state.ready || state.session == null) return;
    final id = state.session!;
    final revision = _revision;
    final now = DateTime.now();
    final recovery = state.values['pending'] as String?;
    if (!test && recovery == null && !state.due(now)) return;
    bool active() =>
        ref.mounted &&
        _revision == revision &&
        state.session == id &&
        ref.read(activeHostProvider).isLocal &&
        ref.read(mainSessionProvider) == id &&
        ref.read(notifyPrefsProvider).loaded &&
        ref.read(notifyPrefsProvider).enabled;
    bool viewed() => isViewedChat(ref.read(viewedChatProvider), HostRef.local, id);
    if (!active()) return _note('请开启通知并选择已授权的本机主对话');
    final conn = ref.read(activeConnectionProvider).value;
    if (conn == null || !conn.isLocal || !conn.hasDsh || !conn.client.canReachDshGo) return _note('请连接本机引擎');
    final client = conn.client;
    bool current() => active() && identical(ref.read(activeConnectionProvider).value?.client, client);
    bool eligible() {
      if (!current()) return false;
      final row = ref.read(sessionsProvider).value?.where((s) => s.sessionId == id).firstOrNull;
      return row != null &&
          !row.running &&
          !row.isSubagent &&
          !row.blank &&
          (test ||
              (!viewed() &&
                  !ref.read(unreadSessionIdsProvider).contains(id) &&
                  !quietAt(DateTime.now().hour, state.from, state.until) &&
                  state.unread == 0));
    }

    if (recovery == null && !eligible()) return _note('主对话正在使用、未读、为空或暂不可用');
    _busy = true;
    if (test) _note('正在检查主对话…');
    try {
      final key = recovery ?? List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      final base = {'sessionId': id, 'key': key};
      Map<String, dynamic> result;
      if (recovery != null) {
        result = await _post(client, {...base, 'op': 'lookup'});
        if (!current()) return;
        if (result['reason'] == 'missing') {
          await _save({'pending': null});
          return _note('上次提交没有找到回执，未重复生成');
        }
      } else {
        if (!test && !await _save({'due': nextCandidate(now, _random).millisecondsSinceEpoch})) return;
        if (!eligible()) return;
        final old = await client.scheduleCatalog();
        if (!current()) return;
        if (seededProactiveSlots(old, id).isNotEmpty) return _note('请到「全部功能 → 自动化任务」暂停旧的内置主动消息，再试发');
        final model = (await client.projections(id))?.nextModel;
        if (!eligible()) return;
        if (model == null) return _note('请先在主对话选择模型并完成一轮聊天');
        final today = localDay(now);
        final same = state.values['day'] == today;
        if (!test &&
            !await _save({
              'day': today,
              'checks': same ? state.number('checks') + 1 : 1,
              'sent': same ? state.number('sent') : 0,
            })) {
          return;
        }
        if (!eligible()) return;
        final name = ref.read(agentIdentityProvider).name.trim();
        final hiddenKey = HiddenMessagesController.keyFor(HostRef.local, id);
        final stored = jsonDecode(_prefs.getString(HiddenMessagesController.prefsKey) ?? '{}') as Map;
        // The original text of an edited reply is still in the engine's history.
        final edited = jsonDecode(_prefs.getString(EditedAssistantMessagesController.prefsKey) ?? '{}') as Map;
        final ranges = jsonDecode(_prefs.getString(EditedRangesController.prefsKey) ?? '{}') as Map;
        final hidden = <int>{
          ...?ref.read(editedAssistantMessagesProvider)[hiddenKey]?.keys,
          for (final seq in (edited[hiddenKey] as Map?)?.keys ?? const []) int.parse('$seq'),
          ...?ref.read(hiddenMessagesProvider)[hiddenKey],
          ...?(stored[hiddenKey] as List?)?.whereType<int>(),
        };
        final ready = await _post(client, {
          'hidden': hidden.toList(),
          'ranges': [
            ...?(ranges[hiddenKey] as List?),
            for (final pair in ref.read(editedRangesProvider)[hiddenKey] ?? const <(int, int)>[]) [pair.$1, pair.$2],
          ],
          ...base,
          'op': 'prepare',
          'test': test,
          'provider': model.provider,
          'model': model.model,
          'style': state.style,
          'name': name.isEmpty ? 'Satoru' : name,
          'clock': now.toIso8601String(),
        });
        if (!eligible()) return;
        if (ready['status'] != 'ready') {
          return _note(switch (ready['reason']) {
            'empty' => '还没有最近的聊天内容，先在主对话聊几句。',
            'recent' => '刚聊过，稍后再检查。',
            'busy' => '会话正在处理其他任务。',
            'changed' || 'model-changed' => '聊天或模型已改变，已取消这次发送。',
            'quiet' => '这次没有生成合适的消息。',
            _ => '暂时无法生成，请检查本机连接。',
          });
        }
        if (!await _save({'pending': key, 'manual': test}) || !current()) return;
        if (!eligible()) {
          await _save({'pending': null});
          return;
        }
        result = await _post(client, {...base, 'op': 'commit', 'ticket': ready['ticket']});
      }
      if (!current()) return;
      if (result['status'] != 'saved') {
        if (recovery == null) await _save({'pending': null});
        return _note('暂未写入 · ${result['reason']}');
      }
      final text = result['text'] as String;
      final at = result['time'] as int;
      final manual = state.values['manual'] == true;
      final today = localDay(DateTime.fromMillisecondsSinceEpoch(at));
      final same = state.values['day'] == today;
      final read = viewed();
      if (!await _save({
        'pending': null,
        'unread': read ? 0 : text.split('\n').length,
        if (!manual) ...{
          'last': at,
          'day': today,
          'sent': same ? state.number('sent') + 1 : 1,
          'checks': same ? state.number('checks') : 1,
        },
      })) {
        return;
      }
      if (!current()) return;
      unawaited(ref.read(sessionsProvider.notifier).refresh());
      _readIfViewed();
      if (read ||
          viewed() ||
          DateTime.now().millisecondsSinceEpoch - at > 600000 ||
          (!manual && quietAt(DateTime.now().hour, state.from, state.until))) {
        return _note('已写入主对话');
      }
      final name = ref.read(agentIdentityProvider).name;
      final safe = text.split('\n').map((s) => snippet(s, max: 120) ?? '…').join('\n');
      final shown = await ref
          .read(notifyChannelProvider)
          .tryShow(
            NotifyPost(
              group: notifyGroup(HostRef.local, id),
              key: 'proactive',
              attention: false,
              title: name,
              text: snippet(safe) ?? '新消息',
              fullText: safe,
              publicText: '收到一条新消息',
              sessionId: id,
              host: HostRef.local,
              kind: 'proactive',
              reAlert: recovery == null,
            ),
            stillCurrent: () => current() && !viewed() && state.unread > 0,
          );
      if (current()) _note(shown ? '已写入主对话并提交通知' : '已写入主对话，未弹出通知');
    } catch (_) {
      if (current()) _note('本机桥或模型暂不可用，请检查运行时版本与模型连接');
    } finally {
      _busy = false;
    }
  }
}
