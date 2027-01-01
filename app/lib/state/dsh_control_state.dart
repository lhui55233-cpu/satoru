// AI 操作 DSH 本身(dsh_control 工具):AI 发起 → 授权卡 → 老婆同意 → 壳执行。
//
// 工具在桥里注册(runtime/bridge/.../control/dsh-control.js),本身不改任何东西,
// 只把请求放上既有 approval/request 瀑布。壳在这里解析工具参数、查免问授权、
// 执行操作;执行成功才答 allowed-once,失败答 rejected,AI 那边就知道没成。
// 危险操作(删会话、关引擎)永远逐次确认,免问授权对它们不生效。

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../runtime/runtime_state.dart' show localRuntimeProvider;
import 'browser_agent_state.dart';
import 'connection_state.dart' show activeConnectionProvider;
import 'engine_control.dart';
import 'engine_settings_state.dart';
import 'plugins_state.dart'
    show PluginInstallPhase, PluginInstallRequest, installedPluginsProvider, pluginInstallsProvider;
import 'session_deletion_state.dart';
import 'provider_backend.dart';
import 'provider_keys.dart';
import 'main_session_state.dart';
import 'sessions_state.dart' show currentSessionProvider, sessionsProvider;
import 'side_chat_state.dart';
import 'settings_state.dart' show ChatTextSize, settingsProvider;

const dshControlToolName = 'dsh_control';

/// 一次 dsh_control 请求:动作 + 参数 + 给人看的说明(桥生成的 reason)。
class DshControlRequest {
  const DshControlRequest({required this.action, required this.args, required this.summary});

  final String action;
  final Map<String, Object?> args;
  final String summary;

  /// 危险操作每次都要确认,免问授权不覆盖。浏览器提交类点击/敏感填写同列。
  bool get dangerous => const {'delete_session', 'stop_engine', 'fill_api_key', 'install_plugin'}.contains(action) || browserActionDangerous(action, args);

  /// 开旁聊她已定默认允许:不弹授权卡,壳直接执行并留回执。只放
  /// create_session 本身;旁聊里的危险动作照旧逐次,任务里夹密钥
  /// 桥和壳都拒。删对话/关引擎/填密钥永远逐次,不受影响。
  bool get autoAllowed => action == 'create_session' || browserReadonlyActions.contains(action);

  /// 不给时长免问:开旁聊已默认允许无需授权记录;装插件/整任务/
  /// 改名/切对话逐次弹卡。浏览器动作也不给时长免问:放行只覆盖
  /// 同一次浏览器会话(见 BrowserSessionGrant)。
  bool get neverGrant =>
      dangerous ||
      const {
        'create_session',
        'install_plugin',
        'task',
        'rename_session',
        'switch_session',
        // 改配置逐卡:时长免问只剩切模型/开关插件/重启这类,不再覆盖任意配置值。
        'set_engine_setting',
        'set_plugin_config',
        'set_shell_setting',
      }.contains(action) ||
      isBrowserAction(action);

  /// 执行会打断当前回合(重启/关引擎/删自己):先答授权再执行,不然回执发不出去。
  bool get interruptsTurn => action == 'restart_engine' || action == 'stop_engine';

  /// 从审批请求 + 对话条目里解析;不是 dsh_control 或参数读不到返回 null。
  static DshControlRequest? parse(ApprovalRequest request, List<ChatItem> items) {
    if (request.toolName != dshControlToolName) return null;
    // 桥把校验过的 action+params 随请求带过来:直接用,不依赖工具条目
    // 是否已进 transcript(pending 审批在快照前转发时条目还不在,反查
    // 落空会让 create_session 的默认允许没生效、卡一直挂着)。
    final rawAction = request.raw['action'];
    final rawParams = request.raw['params'];
    if (rawAction is String && rawAction.isNotEmpty && rawParams is Map) {
      return DshControlRequest(
        action: rawAction,
        args: {for (final e in rawParams.entries) '${e.key}': e.value},
        summary: request.reason ?? rawAction,
      );
    }
    // 旧桥没带参数:按 callId 反查工具条目。Fail closed: without callId
    // we cannot know which call this card is for; matching the first
    // dsh_control item could execute stale args.
    if (request.callId == null || request.callId!.isEmpty) return null;
    for (final item in items) {
      if (item is! ToolChatItem || item.name != dshControlToolName) continue;
      if (item.callId != request.callId) continue;
      try {
        final decoded = jsonDecode(item.arguments);
        if (decoded is! Map<String, Object?>) return null;
        final action = decoded['action'];
        if (action is! String || action.isEmpty) return null;
        return DshControlRequest(action: action, args: decoded, summary: request.reason ?? action);
      } on FormatException {
        return null;
      }
    }
    return null;
  }
}

/// 一条免问授权:同类动作在到期前不再弹卡。设置页可撤销。
class DshControlGrant {
  const DshControlGrant({required this.action, required this.label, required this.expiresAt});

  final String action;

  /// 授权时那次操作的说明,设置页列表里给人看。
  final String label;
  final DateTime expiresAt;

  bool get active => expiresAt.isAfter(DateTime.now());

  Map<String, Object?> toJson() => {'action': action, 'label': label, 'expiresAt': expiresAt.millisecondsSinceEpoch};

  static DshControlGrant? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final action = json['action'], label = json['label'], expiresAt = json['expiresAt'];
    if (action is! String || label is! String || expiresAt is! int) return null;
    return DshControlGrant(action: action, label: label, expiresAt: DateTime.fromMillisecondsSinceEpoch(expiresAt));
  }
}

class DshControlGrantsController extends Notifier<Map<String, DshControlGrant>> {
  static const _prefsKey = 'dsh_control_grants_v1';
  bool _loaded = false;

  @override
  Map<String, DshControlGrant> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!ref.mounted || _loaded) return;
    _loaded = true;
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final grants = <String, DshControlGrant>{};
      for (final entry in decoded) {
        final grant = DshControlGrant.fromJson(entry);
        if (grant != null && grant.active) grants[grant.action] = grant;
      }
      // 加载完成前刚授的权不被旧存档盖掉。
      state = {...grants, ...state};
    } on FormatException {
      // 存档坏了就当没有授权,逐次确认,不放行。
    }
  }

  bool isGranted(
    DshControlRequest request, {
    bool sideChatAutoAllow = true,
    bool browserAutoAllow = true,
    bool sessionManageAutoAllow = false,
  }) {
    // 危险操作(删会话/关引擎/提交类点击/敏感填写)永远逐次,
    // 任何常驻开关都不覆盖。
    if (request.dangerous) return false;
    // 开旁聊默认允许可在设置 › 权限关掉:关了就留卡逐次问。
    if (request.action == 'create_session') return sideChatAutoAllow;
    // 内置浏览器打开/点击/填写默认允许,权限页可关;只读本就免卡。
    if (isBrowserAction(request.action)) return browserAutoAllow || browserReadonlyActions.contains(request.action);
    // 改名/切换对话:权限页开关打开才免卡。
    if (request.action == 'rename_session' || request.action == 'switch_session') return sessionManageAutoAllow;
    if (request.autoAllowed) return true;
    if (request.neverGrant) return false;
    return state[request.action]?.active ?? false;
  }

  void grant(DshControlRequest request, Duration duration) {
    if (request.neverGrant) return;
    state = {
      ...state,
      request.action: DshControlGrant(
        action: request.action,
        label: request.summary,
        expiresAt: DateTime.now().add(duration),
      ),
    };
    unawaited(_save());
  }

  void revoke(String action) {
    if (!state.containsKey(action)) return;
    state = {...state}..remove(action);
    unawaited(_save());
  }

  void revokeAll() {
    if (state.isEmpty) return;
    state = const {};
    unawaited(_save());
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    final active = state.values.where((g) => g.active).map((g) => g.toJson()).toList();
    await prefs.setString(_prefsKey, jsonEncode(active));
  }
}

final dshControlGrantsProvider = NotifierProvider<DshControlGrantsController, Map<String, DshControlGrant>>(
  DshControlGrantsController.new,
);

/// 执行一次已授权的 dsh_control。成功返回回执文案,失败抛错(调用方答 rejected)。
/// [setModel] 切本对话模型(走 ChatController 既有路径);[ownSessionId] 防删自己时序。
Future<String> executeDshControl(
  ProviderContainer container,
  DshControlRequest request, {
  bool confirmed = false,
  required String ownSessionId,
  required Future<bool> Function(ModelSelection selection) setModel,
}) async {
  final args = request.args;
  String need(String key) {
    final value = args[key];
    if (value is! String || value.trim().isEmpty) throw StateError('dsh_control 缺参数 $key');
    return value.trim();
  }

  if (request.dangerous && !confirmed) throw StateError('这项操作需要单独确认');
  switch (request.action) {
    case 'fill_api_key':
      final provider = need('provider');
      final conn = container.read(activeConnectionProvider).value;
      if (conn == null || !conn.isLocal || !conn.hasDsh) throw StateError('只能为本机引擎补填密钥');
      final backend = ClientProviderBackend(conn.client, isLocal: true, hostLabel: '本机');
      await restoreProviderKey(backend, container.read(providerKeyVaultProvider), provider);
      return '已从本机凭据库为 $provider 补填密钥';
    case 'switch_model':
      final selection = ModelSelection(
        provider: need('provider'),
        model: need('model'),
        reasoningEffort: args['reasoningEffort'] is String ? args['reasoningEffort'] as String : null,
      );
      if (!await setModel(selection)) throw StateError('切模型失败');
      return '已切到 ${selection.provider} / ${selection.model}';
    case 'set_plugin_enabled':
      final plugin = need('plugin');
      final enabled = args['enabled'];
      if (enabled is! bool) throw StateError('dsh_control 缺参数 enabled');
      final bundles = await container.read(installedPluginsProvider.future);
      final bundle = bundles?.where((b) => b.name == plugin).firstOrNull;
      if (bundle == null) throw StateError('找不到插件 $plugin');
      final result = await container.read(installedPluginsProvider.notifier).setEnabled(bundle, enabled);
      if (!result.succeeded) throw StateError('插件${enabled ? '打开' : '关闭'}失败');
      return '插件 $plugin 已${enabled ? '打开' : '关闭'}';
    case 'set_engine_setting':
    case 'set_plugin_config':
      return _setEngineSettings(container, _changesOf(args));
    case 'set_shell_setting':
      return _setShellSettings(container, _changesOf(args));
    case 'restart_engine':
      if (!await EngineControl.restart(container)) throw StateError('引擎没停干净,没重启');
      return '引擎已重启';
    case 'stop_engine':
      await container.read(localRuntimeProvider.notifier).stop();
      return '引擎已关闭';
    case 'create_session':
      return _createSideChat(container, args, ownSessionId: ownSessionId);
    case 'install_plugin':
      return _installPlugin(container, args);
    case 'rename_session':
      final renameId = need('sessionId');
      final title = need('title');
      await container.read(sessionsProvider.notifier).rename(renameId, title);
      return '对话已改名为「$title」';
    case 'switch_session':
      final switchId = need('sessionId');
      container.read(currentSessionProvider.notifier).select(switchId);
      return '已切到对话 $switchId';
    case 'task':
      return _runTask(container, args, ownSessionId: ownSessionId, setModel: setModel);
    case 'browser_open':
    case 'browser_read':
    case 'browser_click':
    case 'browser_fill':
    case 'browser_list_environments':
    case 'browser_close':
      return executeBrowserAction(request.action, args, confirmed: confirmed);
    case 'delete_session':
      final sessionId = need('sessionId');
      final owner = SessionDeletionOwner.capture(container);
      if (owner == null) throw StateError('当前主机不可用');
      try {
        final result = await container.read(sessionDeletionProvider.notifier).delete([sessionId], owner: owner);
        if (!result.deleted.contains(sessionId)) {
          throw StateError('删除失败:${result.failures[sessionId] ?? '未知原因'}');
        }
      } finally {
        owner.close();
      }
      return '对话 $sessionId 已删除';
    default:
      throw StateError('不认识的动作 ${request.action}');
  }
}

/// 开旁聊:带标题/任务说明新建,挂父子关系;后台跑则派活并盯结论回主对话,
/// 带她过去则切到旁聊。没给标题任务时就是旧的新建空白对话。
Future<String> _createSideChat(
  ProviderContainer container,
  Map<String, Object?> args, {
  required String ownSessionId,
}) async {
  String? opt(String key) {
    final v = args[key];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  final title = opt('title');
  final task = opt('task');
  final mode = opt('mode') ?? (task == null ? null : 'background');
  if (mode != null && mode != 'background' && mode != 'goto') throw StateError('旁聊 mode 只能是 background 或 goto');
  final provider = opt('provider'), model = opt('model');
  if ((provider == null) != (model == null)) throw StateError('旁聊的 provider 和 model 要一起给');
  // 壳侧拦密钥:不只靠桥。任务/标题夹密钥赋值或明显 bearer/sk 串都拒。
  final secretPattern = RegExp(
    r'(api[-_]?key|secret|token|password|passwd|credential|private[-_]?key)\s*[:=]|bearer\s+[A-Za-z0-9._-]{12,}|sk-[A-Za-z0-9_-]{16,}',
    caseSensitive: false,
  );
  if ((task != null && secretPattern.hasMatch(task)) || (title != null && secretPattern.hasMatch(title))) {
    throw StateError('旁聊任务里不许带密钥;填密钥永远逐次确认,不能塞进旁聊任务');
  }
  final mainSession0 = container.read(mainSessionProvider);
  final parentId = (mainSession0 != null) ? mainSession0 : ownSessionId;
  final links = container.read(sideChatLinksProvider).values.where((l) => l.parentId == parentId).toList();
  // 防连开:同父同标题/同任务已有 running 旁聊,不再开新的。
  final duplicate = links
      .where(
        (l) =>
            l.status == SideChatStatus.running &&
            ((title != null && l.title == title) || (task != null && l.task == task)),
      )
      .firstOrNull;
  if (duplicate != null) {
    return '已有同名旁聊「${duplicate.title}」在跑，没有重复开。';
  }
  final runningCount = links.where((l) => l.status == SideChatStatus.running).length;
  if (runningCount >= 5) {
    throw StateError('同时在跑的旁聊已达 5 个上限，等一个跑完再开');
  }
  final conn = container.read(activeConnectionProvider).value;
  if (conn == null || !conn.hasDsh) throw StateError('当前主机不可用');
  final id = await container.read(sessionsProvider.notifier).create(agentPreset: opt('agentPreset'));
  if (title != null) await container.read(sessionsProvider.notifier).rename(id, title);
  if (provider != null) {
    await conn.client.setModel(id, provider: provider, model: model!, reasoningEffort: opt('reasoningEffort'));
  }
  if (title == null && task == null) return '已新建对话 $id';
  // 结论回带认主对话:设了主对话就汇总回它,没设回派活的对话。
  final mainSession = container.read(mainSessionProvider);
  final link = SideChatLink(
    childId: id,
    parentId: (mainSession != null && mainSession != id) ? mainSession : ownSessionId,
    title: title ?? '旁聊',
    task: task ?? '',
    status: mode == 'goto' ? SideChatStatus.goto : SideChatStatus.running,
    createdAt: DateTime.now(),
  );
  container.read(sideChatLinksProvider.notifier).record(link);
  if (task != null) await conn.client.prompt(id, task);
  if (mode == 'goto') {
    final current = container.read(currentSessionProvider);
    if (current == ownSessionId || current == link.parentId) {
      container.read(currentSessionProvider.notifier).select(id);
      return '已开旁聊「${link.title}」并带你过去${task == null ? '' : '，任务说明已发进去'}';
    }
    // 她不在派活的对话里:不抢屏,降为后台并明说。
    if (task != null) {
      unawaited(
        watchSideChatConclusion(
          client: conn.client,
          link: link.copyWith(status: SideChatStatus.running),
          claimSettled: (status, conclusion) =>
              container.read(sideChatLinksProvider.notifier).trySettle(id, status: status, conclusion: conclusion),
        ),
      );
      container.read(sideChatLinksProvider.notifier).record(link.copyWith(status: SideChatStatus.running));
    }
    return '已开旁聊「${link.title}」，你不在主对话里，没有抢屏切过去${task == null ? '' : '，任务在后台跑，结论汇总回主对话'}';
  }
  if (task != null) {
    unawaited(
      watchSideChatConclusion(
        client: conn.client,
        link: link,
        claimSettled: (status, conclusion) =>
            container.read(sideChatLinksProvider.notifier).trySettle(id, status: status, conclusion: conclusion),
      ),
    );
  }
  return '已开旁聊「${link.title}」${task == null ? '' : '，后台跑，跑完结论汇总回这个对话'}';
}

/// 装插件走现有安装管线(队列/校验/重启提示同一套),授权卡已在任务开始
/// 写清装什么;构建脚本被拦时失败明说,不再另弹一张卡蒙混。
Future<String> _installPlugin(ProviderContainer container, Map<String, Object?> args) async {
  final plugin = args['plugin'];
  if (plugin is! String || plugin.trim().isEmpty || plugin.trim().length > 256) {
    throw StateError('dsh_control 缺参数 plugin');
  }
  final spec = args['spec'] is String && (args['spec'] as String).trim().isNotEmpty
      ? (args['spec'] as String).trim()
      : plugin.trim();
  // 卡面必须露全来源:超长拒,不截断隐藏。
  if (spec.length > 240) throw StateError('插件来源太长，授权卡露不全，已拒绝；请给 240 字内的来源');
  final title = args['title'] is String ? (args['title'] as String).trim() : null;
  if (title != null && title.length > 120) throw StateError('插件标题太长，已拒绝');
  final replaceInstalled = args['replaceInstalled'];
  if (replaceInstalled != null && replaceInstalled is! bool) {
    throw StateError('install_plugin 的 replaceInstalled 需要 true/false');
  }
  ({String version, String integrity})? integrity;
  final rawIntegrity = args['integrity'];
  if (rawIntegrity != null) {
    String? version, value;
    if (rawIntegrity is Map) {
      version = rawIntegrity['version'] is String ? (rawIntegrity['version'] as String).trim() : null;
      value = rawIntegrity['integrity'] is String ? (rawIntegrity['integrity'] as String).trim() : null;
    } else if (rawIntegrity is String) {
      value = rawIntegrity.trim();
      version = args['version'] is String ? (args['version'] as String).trim() : null;
    }
    if (version == null ||
        version.isEmpty ||
        value == null ||
        !RegExp(r'^sha(256|384|512)-[A-Za-z0-9+/=_-]+$').hasMatch(value)) {
      throw StateError('install_plugin 的 integrity 需要 {version, integrity: sha256/384/512-...}');
    }
    integrity = (version: version, integrity: value);
  }
  final job = await container
      .read(pluginInstallsProvider.notifier)
      .install(
        PluginInstallRequest(
          name: plugin.trim(),
          spec: spec,
          title: title,
          replaceInstalled: replaceInstalled == true,
          integrity: integrity,
        ),
      );
  if (job.phase != PluginInstallPhase.succeeded) {
    throw StateError('插件 ${plugin.trim()} 没装成：${job.failure?.title ?? job.phase.name}');
  }
  return '插件 ${plugin.trim()} 已安装${job.needsRestart ? '（重启引擎后生效）' : ''}';
}

/// 同任务多动作:一张卡同意一次,逐步执行;删对话/关引擎/重启/密钥字段
/// 在桥和这里都拒,不进批量。中途失败停下并报已做几步,不装全成。
Future<String> _runTask(
  ProviderContainer container,
  Map<String, Object?> args, {
  required String ownSessionId,
  required Future<bool> Function(ModelSelection selection) setModel,
}) async {
  final raw = args['steps'];
  if (raw is! List || raw.isEmpty || raw.length > 10) throw StateError('dsh_control task 的 steps 需要 1–10 步');
  final steps = <DshControlRequest>[];
  for (final step in raw) {
    if (step is! Map<String, Object?>) throw StateError('dsh_control task 每步需要对象');
    final action = step['action'];
    if (action is! String ||
        const {
          'delete_session',
          'stop_engine',
          'fill_api_key',
          'browser_click',
          'browser_fill',
          'restart_engine',
          'task',
          'create_session',
          'install_plugin',
          'switch_session',
        }.contains(action)) {
      throw StateError('第 ${steps.length + 1} 步 $action 永远逐次确认，不能进同任务批量');
    }
    if (_hasSecretKey(step)) throw StateError('第 ${steps.length + 1} 步含密钥字段，填密钥永远逐次确认，不能进同任务批量');
    if (browserActionDangerous(action, step)) {
      throw StateError('第 ${steps.length + 1} 步是提交类点击/敏感填写，永远逐次确认，不能进同任务批量');
    }
    steps.add(
      DshControlRequest(
        action: action,
        args: step,
        summary: step['summary'] is String ? step['summary'] as String : action,
      ),
    );
  }
  final receipts = <String>[];
  for (final step in steps) {
    try {
      receipts.add(await executeDshControl(container, step, ownSessionId: ownSessionId, setModel: setModel));
    } catch (e) {
      throw StateError('任务做到第 ${receipts.length + 1} 步停下（${step.summary}）：$e；此前 ${receipts.length} 步已执行');
    }
  }
  return '任务 ${steps.length} 步全做完：${receipts.join('；')}';
}

bool _hasSecretKey(Object? value) {
  if (value is String) {
    return RegExp(
      r'^(api[-_]?key|secret|token|password|passwd|credential|private[-_]?key)$',
      caseSensitive: false,
    ).hasMatch(value.trim());
  }
  if (value is Map) {
    return value.entries.any(
      (e) =>
          RegExp(
            r'(api[-_]?key|secret|token|password|passwd|credential|private[-_]?key)',
            caseSensitive: false,
          ).hasMatch('${e.key}') ||
          _hasSecretKey(e.value),
    );
  }
  if (value is List) return value.any(_hasSecretKey);
  return false;
}

/// 同任务多处改动一次调用:changes 数组;单处改动就是参数本身。
/// 一张授权卡写清全部、同意一次全执行,不一个字段一张卡。
List<Map<String, Object?>> _changesOf(Map<String, Object?> args) {
  final raw = args['changes'];
  if (raw == null) return [args];
  if (raw is! List || raw.isEmpty || raw.length > 20 || raw.any((c) => c is! Map<String, Object?>)) {
    throw StateError('dsh_control changes 需要 1–20 处改动');
  }
  return [for (final c in raw) c as Map<String, Object?>];
}

/// 先全部校验(参数存在、不是密钥类)再逐处写,免得改一半才发现后一处不许改。
Future<String> _setEngineSettings(ProviderContainer container, List<Map<String, Object?>> changes) async {
  final settings = await container.read(engineSettingsProvider.future);
  if (settings == null) throw StateError('引擎参数还没加载好');
  final planned = <(FieldRef, Object?)>[];
  for (final change in changes) {
    final namespace = change['namespace'];
    final rawPath = change['path'];
    if (namespace is! String || namespace.trim().isEmpty) throw StateError('dsh_control 缺参数 namespace');
    if (rawPath is! List || rawPath.isEmpty || rawPath.any((s) => s is! String || s.isEmpty)) {
      throw StateError('dsh_control 缺参数 path');
    }
    if (!change.containsKey('value')) throw StateError('dsh_control 缺参数 value');
    final field = FieldRef(namespace.trim(), [for (final s in rawPath) s as String]);
    final node = settings.nodeOf(field);
    if (node == null) throw StateError('没有这个参数 ${field.ns}.${field.path.join('.')}');
    if (node.isSecret || node.effective.isSecret) throw StateError('密钥类参数不许 AI 改');
    planned.add((field, change['value']));
  }
  final receipts = <String>[];
  for (final (field, value) in planned) {
    final ok = await container.read(engineSettingsProvider.notifier).set(field, value);
    if (!ok) throw StateError('${field.ns}.${field.path.join('.')} 没写进去(此前 ${receipts.length} 处已改)');
    receipts.add('${field.ns}.${field.path.join('.')} 已改成 ${jsonEncode(value)}');
  }
  return receipts.join(';');
}

/// 壳设置白名单:字段 → 写入口。密钥、自动批准命令不在名单里,AI 点不了也写不了;
/// 桥里有一份同样的名单,两边都拦。值类型逐字段校验,先全校验再写。
Future<String> _setShellSettings(ProviderContainer container, List<Map<String, Object?>> changes) async {
  final controller = container.read(settingsProvider.notifier);
  bool boolValue(Map<String, Object?> change, String field) {
    final value = change['value'];
    if (value is! bool) throw StateError('$field 需要 true/false');
    return value;
  }

  final planned = <(String, Future<void> Function())>[];
  for (final change in changes) {
    final field = change['field'];
    switch (field) {
      case 'autoStartLocal':
        final v = boolValue(change, field as String);
        planned.add(('打开应用时自动启动引擎已改成 $v', () => controller.setAutoStartLocal(v)));
      case 'foldCompletedTurns':
        final v = boolValue(change, field as String);
        planned.add(('已完成的回合折叠成一行已改成 $v', () => controller.setFoldCompletedTurns(v)));
      case 'visualReplies':
        final v = boolValue(change, field as String);
        planned.add(('允许 AI 用图文卡片回复已改成 $v', () => controller.setVisualReplies(v)));
      case 'hardwareEnterSends':
        final v = boolValue(change, field as String);
        planned.add(('硬件键盘回车发送已改成 $v', () => controller.setHardwareEnterSends(v)));
      case 'webPhoneLayout':
        final v = boolValue(change, field as String);
        planned.add(('网页版适配手机已改成 $v', () => controller.setWebPhoneLayout(v)));
      case 'phoneStorage':
        final v = boolValue(change, field as String);
        planned.add(('把手机存储挂进 Linux 环境已改成 $v', () => controller.setPhoneStorage(v)));
      case 'automaticDiagnostics':
        final v = boolValue(change, field as String);
        planned.add(('自动发送故障诊断已改成 $v', () => controller.setAutomaticDiagnostics(v)));
      case 'hiveAcross':
        final v = boolValue(change, field as String);
        planned.add(('设备间 Agent 互通已改成 $v', () => controller.setHiveAcross(v)));
      case 'themeMode':
        final mode = ThemeMode.values.where((m) => m.name == change['value']).firstOrNull;
        if (mode == null) throw StateError('themeMode 需要 system/light/dark');
        planned.add(('主题已改成 ${mode.name}', () => controller.setThemeMode(mode)));
      case 'chatTextScale':
        final value = change['value'];
        if (value is! num || !ChatTextSize.isValidScale(value.toDouble())) {
          throw StateError('chatTextScale 需要 0.5–2 的数字');
        }
        final scale = value.toDouble();
        planned.add(('聊天字号倍数已改成 $scale', () => controller.setChatTextScale(scale)));
      default:
        throw StateError('壳设置 $field 不许 AI 改');
    }
  }
  final receipts = <String>[];
  for (final (receipt, apply) in planned) {
    await apply();
    receipts.add(receipt);
  }
  return receipts.join(';');
}

/// 启动恢复旁聊盯梢:App 被杀后 running 旁聊没人盯结论,连接就绪后
/// 重新挂上,已结束的补发汇报(trySettle 去重,和原盯梢不会双发)。
class SideChatRecoveryController extends Notifier<void> {
  final _watching = <String>{};

  @override
  void build() {
    final conn = ref.watch(activeConnectionProvider.select((c) => c.value));
    final links = ref.watch(sideChatLinksProvider);
    if (conn == null || !conn.hasDsh) return;
    final fresh = links.values.where((l) => l.status == SideChatStatus.running && _watching.add(l.childId)).toList();
    if (fresh.isEmpty) return;
    recoverSideChatWatches(
      client: conn.client,
      links: fresh,
      claimSettled: (childId, status, conclusion) =>
          ref.read(sideChatLinksProvider.notifier).trySettle(childId, status: status, conclusion: conclusion),
    );
  }
}

final sideChatRecoveryProvider = NotifierProvider<SideChatRecoveryController, void>(SideChatRecoveryController.new);
