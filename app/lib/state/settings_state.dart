import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../desktop/platform.dart';
import '../performance/performance_state.dart';
import '../secrets/secure_storage.dart';
import 'provider_keys.dart';
import 'read_list_epoch.dart';

enum SideChatVisibility { unset, visible, private }

const sideChatVisibilityKey = 'side_chat_ai_visibility';

/// User settings: the DeepSeek API key (and custom-provider keys, see
/// [ProviderKeyVault]) live in the Android Keystore-backed secure storage;
/// plain preferences go to SharedPreferences.
class AppSettings {
  const AppSettings({
    this.apiKey = '',
    this.themeMode = ThemeMode.system,
    this.autoStartLocal = true,
    this.autoStartLocalExplicit = true,
    this.autoApproveCommands = false,
    this.sideChatAutoAllow = true,
    this.sideChatVisibility = SideChatVisibility.unset,
    this.browserAutoAllow = true,
    this.readWebAutoAllow = false,
    this.imageGenerateAutoAllow = false,
    this.fileDropAutoAllow = false,
    this.sessionManageAutoAllow = false,
    this.automaticDiagnostics = false,
    this.phoneStorage = false,
    this.webPhoneLayout = true,
    this.hardwareEnterSends = false,
    this.chatTextScale = 1.0,
    this.foldCompletedTurns = true,
    this.visualReplies = true,
    this.hiveAcross = true,
    this.hiveSeen = false,
    this.customProviderIds = const {},
    this.loaded = false,
  });

  final String apiKey;
  final ThemeMode themeMode;

  /// Start the local DSH automatically when the app opens.
  final bool autoStartLocal;

  /// A stored user choice. Policy defaults never create this preference.
  final bool autoStartLocalExplicit;

  /// New local sessions use DSH's `danger-full-access` preset (commands run without asking).
  /// Off by default: there is no sandbox on Android, so each command escalation asks first.
  final bool autoApproveCommands;

  /// AI 开旁聊默认直接执行不弹授权卡;关掉后每次开旁聊先问。
  final bool sideChatAutoAllow;
  final SideChatVisibility sideChatVisibility;

  /// AI 操作内置浏览器(打开/点击/填写)默认直接执行;提交类点击与
  /// 敏感填写永远逐次确认,不受此开关影响。关掉后先弹卡,同意后同一次
  /// 浏览器会话内免问。
  final bool browserAutoAllow;

  /// AI 读内置浏览器当前页(read_web)免卡。当前页可能是她登录着的
  /// 页面,默认关,她在权限页自己打开才免问。
  final bool readWebAutoAllow;

  /// AI 生成图片免卡。生成会产生费用,默认关,她自己打开才免问。
  final bool imageGenerateAutoAllow;

  /// AI 读写素材箱(file_push/file_pull)免卡。箱子锁死专属目录,
  /// 默认关,她自己打开才免问。
  final bool fileDropAutoAllow;

  /// AI 改名/切换对话免卡。默认关,她自己打开才免问;删对话永远逐次。
  final bool sessionManageAutoAllow;

  /// 通用工具的常驻授权(权限页开关):只覆盖这几类,其余照旧分级。
  bool aiToolAutoAllowed(String toolName) => switch (toolName) {
    'read_web' => readWebAutoAllow,
    'image_generate' || 'generate_image' => imageGenerateAutoAllow,
    'file_push' || 'file_pull' => fileDropAutoAllow,
    _ => false,
  };

  /// Explicit opt-in to sending content-free local failure facts to the model.
  final bool automaticDiagnostics;

  /// Mount the phone's shared storage at /sdcard in the Linux environment.
  final bool phoneStorage;

  /// Fit the embedded DSH Web to a phone (`assets/web/`). Off shows the
  /// official layout untouched, e.g. to check a plugin that restyles it.
  final bool webPhoneLayout;

  /// Hardware Enter sends; Shift+Enter and the software keyboard still insert newlines.
  final bool hardwareEnterSends;

  /// Applied after system scaling to chat content only, not the header or composer.
  final double chatTextScale;

  /// A normally finished turn folds its thinking, tool calls and interim
  /// messages into one summary line above the answer (DSH Web's default).
  final bool foldCompletedTurns;

  /// Tell the local DSH it may answer with ```dsh-ui views (charts, cards,
  /// options): a section of the managed AGENTS.md, written at engine start.
  /// Off only drops the instructions; views that arrive are still drawn.
  final bool visualReplies;

  /// Agents on the person's devices may talk to each other. They do it through this phone,
  /// which is linked to all of them, so this is where it is decided.
  final bool hiveAcross;

  /// The person has been to the hive: from then on every conversation has the way back to it.
  final bool hiveSeen;

  /// Custom providers created on the local engine whose key is kept on the
  /// phone ([ProviderKeyVault]). Known at launch, before the engine runs, so
  /// the first-run gate can tell "has a model to talk to" without it.
  final Set<String> customProviderIds;
  final bool loaded;

  bool get hasApiKey => apiKey.trim().isNotEmpty;

  /// A DeepSeek key or a custom provider on the local engine.
  bool get hasModelAccess => hasApiKey || customProviderIds.isNotEmpty;

  AppSettings copyWith({
    String? apiKey,
    ThemeMode? themeMode,
    bool? autoStartLocal,
    bool? autoStartLocalExplicit,
    bool? autoApproveCommands,
    bool? sideChatAutoAllow,
    SideChatVisibility? sideChatVisibility,
    bool? browserAutoAllow,
    bool? readWebAutoAllow,
    bool? imageGenerateAutoAllow,
    bool? fileDropAutoAllow,
    bool? sessionManageAutoAllow,
    bool? automaticDiagnostics,
    bool? phoneStorage,
    bool? webPhoneLayout,
    bool? hardwareEnterSends,
    double? chatTextScale,
    bool? foldCompletedTurns,
    bool? visualReplies,
    bool? hiveAcross,
    bool? hiveSeen,
    Set<String>? customProviderIds,
    bool? loaded,
  }) => AppSettings(
    apiKey: apiKey ?? this.apiKey,
    themeMode: themeMode ?? this.themeMode,
    autoStartLocal: autoStartLocal ?? this.autoStartLocal,
    autoStartLocalExplicit: autoStartLocalExplicit ?? this.autoStartLocalExplicit,
    autoApproveCommands: autoApproveCommands ?? this.autoApproveCommands,
    sideChatAutoAllow: sideChatAutoAllow ?? this.sideChatAutoAllow,
    sideChatVisibility: sideChatVisibility ?? this.sideChatVisibility,
    browserAutoAllow: browserAutoAllow ?? this.browserAutoAllow,
    readWebAutoAllow: readWebAutoAllow ?? this.readWebAutoAllow,
    imageGenerateAutoAllow: imageGenerateAutoAllow ?? this.imageGenerateAutoAllow,
    fileDropAutoAllow: fileDropAutoAllow ?? this.fileDropAutoAllow,
    sessionManageAutoAllow: sessionManageAutoAllow ?? this.sessionManageAutoAllow,
    automaticDiagnostics: automaticDiagnostics ?? this.automaticDiagnostics,
    phoneStorage: phoneStorage ?? this.phoneStorage,
    webPhoneLayout: webPhoneLayout ?? this.webPhoneLayout,
    hardwareEnterSends: hardwareEnterSends ?? this.hardwareEnterSends,
    chatTextScale: chatTextScale ?? this.chatTextScale,
    foldCompletedTurns: foldCompletedTurns ?? this.foldCompletedTurns,
    visualReplies: visualReplies ?? this.visualReplies,
    hiveAcross: hiveAcross ?? this.hiveAcross,
    hiveSeen: hiveSeen ?? this.hiveSeen,
    customProviderIds: customProviderIds ?? this.customProviderIds,
    loaded: loaded ?? this.loaded,
  );
}

/// Settings show the logical bodyLarge size; preferences keep the original ratio.
abstract final class ChatTextSize {
  static const base = 16.0;
  static const min = 8;
  static const max = 32;

  static bool isValidScale(double scale) => scale.isFinite && scale >= min / base && scale <= max / base;
}

typedef _Credentials = ({String apiKey, Set<String> providerIds});

class SettingsController extends Notifier<AppSettings> {
  static const _apiKeyKey = 'deepseek_api_key';
  static const _themeKey = 'theme_mode';
  static const _autoStartKey = 'auto_start_local';
  static const _autoApproveKey = 'auto_approve_commands';
  static const _sideChatAutoAllowKey = 'side_chat_auto_allow';
  static const _browserAutoAllowKey = 'browser_auto_allow';
  static const _readWebAutoAllowKey = 'read_web_auto_allow';
  static const _imageGenerateAutoAllowKey = 'image_generate_auto_allow';
  static const _fileDropAutoAllowKey = 'file_drop_auto_allow';
  static const _sessionManageAutoAllowKey = 'session_manage_auto_allow';
  static const _automaticDiagnosticsKey = 'automatic_diagnostics';
  static const _phoneStorageKey = 'phone_storage';
  static const _webPhoneLayoutKey = 'web_phone_layout';
  static const _hardwareEnterKey = 'hardware_enter_sends';
  static const _chatTextScaleKey = 'chat_text_scale';
  static const _foldTurnsKey = 'fold_completed_turns';
  static const _visualRepliesKey = 'visual_replies';
  static const _hiveAcrossKey = 'hive_across';
  static const _hiveSeenKey = 'hive_seen';
  static const _secure = AppSecureStorage();
  late Future<void> _loaded;

  @override
  AppSettings build() {
    ref.listen(performanceDefaultsProvider.select((p) => p.autoStartLocal), (_, next) {
      if (!state.autoStartLocalExplicit) state = state.copyWith(autoStartLocal: next);
    });
    _loaded = _load();
    return const AppSettings(autoStartLocalExplicit: false);
  }

  Future<_Credentials> _readCredentials(ProviderKeyVault vault) async {
    if (vault is SecureProviderKeyVault && vault.sharesAppSecureStorage) {
      try {
        final all = await _secure.readAll();
        final keys = SecureProviderKeyVault.extractProviderKeys(all);
        return (apiKey: all[_apiKeyKey] ?? '', providerIds: keys.keys.toSet());
      } catch (_) {
        // Keystore `readAll` failed (e.g. a corrupted entry); still try the
        // primary API key alone so the user does not lose access unnecessarily.
        var apiKey = '';
        try {
          apiKey = await _secure.read(key: _apiKeyKey) ?? '';
        } catch (_) {
          // Keystore unavailable or corrupted; the user can re-enter the key.
        }
        return (apiKey: apiKey, providerIds: const <String>{});
      }
    }
    Future<String?> read(String key) => _secure.read(key: key).then<String?>((v) => v, onError: (Object _) => null);
    final (apiKey, keys) = await (
      read(_apiKeyKey),
      vault.readAll().catchError((Object _) => const <String, String>{}),
    ).wait;
    return (apiKey: apiKey ?? '', providerIds: keys.keys.toSet());
  }

  Future<void> _load() async {
    final vault = ref.read(providerKeyVaultProvider);
    final credsFuture = _readCredentials(vault);
    final perfFuture = performanceReady(ref).catchError((Object _) {});
    final prefsFuture = SharedPreferences.getInstance().then<SharedPreferences?>(
      (p) => p,
      // Preferences unavailable or corrupted; defaults still let the app finish startup.
      onError: (Object _) => null,
    );
    final results = await Future.wait<Object?>([credsFuture, prefsFuture, perfFuture]);
    if (!ref.mounted) return;
    final creds = results[0]! as _Credentials;
    final prefs = results[1] as SharedPreferences?;
    final explicitAutoStart = prefs?.containsKey(_autoStartKey) ?? false;
    final scale = prefs?.get(_chatTextScaleKey);
    state = AppSettings(
      apiKey: creds.apiKey,
      themeMode: ThemeMode.values.firstWhere(
        (m) => m.name == prefs?.getString(_themeKey),
        orElse: () => ThemeMode.system,
      ),
      autoStartLocal: prefs?.getBool(_autoStartKey) ?? ref.read(performanceDefaultsProvider).autoStartLocal,
      autoStartLocalExplicit: explicitAutoStart,
      autoApproveCommands: prefs?.getBool(_autoApproveKey) ?? false,
      sideChatVisibility: switch (prefs?.getBool(sideChatVisibilityKey)) {
        true => SideChatVisibility.visible,
        false => SideChatVisibility.private,
        null => SideChatVisibility.unset,
      },
      sideChatAutoAllow: prefs?.getBool(_sideChatAutoAllowKey) ?? true,
      browserAutoAllow: prefs?.getBool(_browserAutoAllowKey) ?? true,
      readWebAutoAllow: prefs?.getBool(_readWebAutoAllowKey) ?? false,
      imageGenerateAutoAllow: prefs?.getBool(_imageGenerateAutoAllowKey) ?? false,
      fileDropAutoAllow: prefs?.getBool(_fileDropAutoAllowKey) ?? false,
      sessionManageAutoAllow: prefs?.getBool(_sessionManageAutoAllowKey) ?? false,
      automaticDiagnostics: prefs?.getBool(_automaticDiagnosticsKey) ?? false,
      phoneStorage: prefs?.getBool(_phoneStorageKey) ?? false,
      webPhoneLayout: prefs?.getBool(_webPhoneLayoutKey) ?? true,
      // A computer's keyboard: Enter sends, Shift+Enter breaks the line.
      hardwareEnterSends: prefs?.getBool(_hardwareEnterKey) ?? isDesktop,
      chatTextScale: scale is double && ChatTextSize.isValidScale(scale) ? scale : 1.0,
      foldCompletedTurns: prefs?.getBool(_foldTurnsKey) ?? true,
      visualReplies: prefs?.getBool(_visualRepliesKey) ?? true,
      hiveAcross: prefs?.getBool(_hiveAcrossKey) ?? true,
      hiveSeen: prefs?.getBool(_hiveSeenKey) ?? false,
      customProviderIds: creds.providerIds,
      loaded: true,
    );
  }

  /// Takes the keys in again once the saved credentials were cleared
  /// (credential_recovery.dart). Only the keys: invalidating this provider would
  /// drop [AppSettings.loaded] and the whole app back to the splash.
  Future<void> reloadCredentials() async {
    await _loaded;
    if (!ref.mounted) return;
    final creds = await _readCredentials(ref.read(providerKeyVaultProvider));
    if (!ref.mounted) return;
    state = state.copyWith(apiKey: creds.apiKey, customProviderIds: creds.providerIds);
  }

  /// Keeps [key] for the local engine's custom provider [id] (see
  /// [ProviderKeyVault]).
  Future<void> saveProviderKey(String id, String key) async {
    ref.read(readListCredentialEpochProvider.notifier).advance();
    await ref.read(providerKeyVaultProvider).write(id, key);
    state = state.copyWith(customProviderIds: {...state.customProviderIds, id});
  }

  Future<void> removeProviderKey(String id) async {
    ref.read(readListCredentialEpochProvider.notifier).advance();
    await ref.read(providerKeyVaultProvider).delete(id);
    state = state.copyWith(customProviderIds: {...state.customProviderIds}..remove(id));
  }

  Future<void> setApiKey(String key) async {
    ref.read(readListCredentialEpochProvider.notifier).advance();
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      await _secure.delete(key: _apiKeyKey);
    } else {
      await _secure.write(key: _apiKeyKey, value: trimmed);
    }
    state = state.copyWith(apiKey: trimmed);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeKey, mode.name);
    state = state.copyWith(themeMode: mode);
  }

  Future<void> setAutoApproveCommands(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoApproveKey, value);
    state = state.copyWith(autoApproveCommands: value);
  }

  Future<void> setSideChatAutoAllow(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_sideChatAutoAllowKey, value);
    state = state.copyWith(sideChatAutoAllow: value);
  }

  Future<void> setSideChatVisibility(SideChatVisibility choice) async {
    final prefs = await SharedPreferences.getInstance();
    if (choice == SideChatVisibility.unset) {
      await prefs.remove(sideChatVisibilityKey);
    } else {
      await prefs.setBool(sideChatVisibilityKey, choice == SideChatVisibility.visible);
    }
    state = state.copyWith(sideChatVisibility: choice);
  }

  Future<void> setBrowserAutoAllow(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_browserAutoAllowKey, value);
    state = state.copyWith(browserAutoAllow: value);
  }

  Future<void> setReadWebAutoAllow(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_readWebAutoAllowKey, value);
    state = state.copyWith(readWebAutoAllow: value);
  }

  Future<void> setImageGenerateAutoAllow(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_imageGenerateAutoAllowKey, value);
    state = state.copyWith(imageGenerateAutoAllow: value);
  }

  Future<void> setFileDropAutoAllow(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_fileDropAutoAllowKey, value);
    state = state.copyWith(fileDropAutoAllow: value);
  }

  Future<void> setSessionManageAutoAllow(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_sessionManageAutoAllowKey, value);
    state = state.copyWith(sessionManageAutoAllow: value);
  }

  Future<void> setAutomaticDiagnostics(bool value) async {
    await _loaded;
    if (!ref.mounted) return;
    // Revocation is immediate; enabling must not start a paid request before
    // its opt-in is durably saved. Storage exceptions fail closed too.
    if (!value) state = state.copyWith(automaticDiagnostics: false);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(_automaticDiagnosticsKey, value)) {
        throw StateError('automatic_diagnostics_store_failed');
      }
      if (ref.mounted && value) state = state.copyWith(automaticDiagnostics: true);
    } catch (_) {
      if (ref.mounted) state = state.copyWith(automaticDiagnostics: false);
      rethrow;
    }
  }

  Future<void> setPhoneStorage(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_phoneStorageKey, value);
    state = state.copyWith(phoneStorage: value);
  }

  Future<void> setChatTextScale(double value) async {
    if (!ChatTextSize.isValidScale(value)) return;
    if (!state.loaded) await _loaded;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_chatTextScaleKey, value);
    if (ref.mounted) state = state.copyWith(chatTextScale: value);
  }

  Future<void> setFoldCompletedTurns(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_foldTurnsKey, value);
    state = state.copyWith(foldCompletedTurns: value);
  }

  /// Takes effect at the next engine start (the instructions live in the
  /// managed AGENTS.md, written before DSH starts).
  Future<void> setVisualReplies(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_visualRepliesKey, value);
    state = state.copyWith(visualReplies: value);
  }

  Future<void> setHiveAcross(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hiveAcrossKey, value);
    state = state.copyWith(hiveAcross: value);
  }

  Future<void> markHiveSeen() async {
    if (state.hiveSeen) return;
    state = state.copyWith(hiveSeen: true);
    await (await SharedPreferences.getInstance()).setBool(_hiveSeenKey, true);
  }

  Future<void> setWebPhoneLayout(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_webPhoneLayoutKey, value);
    state = state.copyWith(webPhoneLayout: value);
  }

  Future<void> setHardwareEnterSends(bool value) async {
    await _loaded;
    if (!ref.mounted) return;
    state = state.copyWith(hardwareEnterSends: value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hardwareEnterKey, value);
  }

  Future<void> setAutoStartLocal(bool value) async {
    await _loaded;
    if (!ref.mounted) return;
    state = state.copyWith(autoStartLocal: value, autoStartLocalExplicit: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoStartKey, value);
  }
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(SettingsController.new);
