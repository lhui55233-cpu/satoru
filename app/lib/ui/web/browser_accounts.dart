// Accounts for the built-in browser page (browser_page.dart): each account
// is one AndroidX WebView profile, so cookies, localStorage, IndexedDB and
// cache stay apart per account where the device's WebView supports
// MULTI_PROFILE (see WebProfilePlugin.kt). Where it does not, every account
// shares the default profile — the page still opens, accounts just do not
// isolate there. Only the account list (name/note) is stored here; profile
// data itself lives in the WebView profile, never in prefs or logs.

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../state/archive_guard.dart';

class BrowserAccount {
  const BrowserAccount({
    required this.id,
    required this.name,
    this.note = '',
    this.platform = '',
    this.lastOpenedAt = 0,
    this.signedIn = false,
    this.encrypted = false,
  });

  final String id;

  /// Empty for the first account until renamed; the UI shows 「默认」 then.
  final String name;
  final String note;

  /// Platform this account belongs to (ChatGPT, 小红书…); empty groups
  /// under 网页. Free text from the add-account page, never inferred.
  final String platform;

  /// Epoch millis of the last time its window opened; 0 = never.
  final int lastOpenedAt;

  /// A page finished loading in this account's window at least once, so
  /// its profile holds whatever sign-in she did there. False reads
  /// 待确认 in the list: not opened yet, sign-in state unknown.
  final bool signedIn;

  /// 无痕 mode (stored key stays `encrypted` for old data): history and
  /// last address are never persisted for this account. It is not
  /// encryption at rest and the UI must not claim it is.
  final bool encrypted;

  /// The AndroidX profile this account's WebViews run in.
  String get profileName => 'satoru-browser-$id';

  BrowserAccount copyWith({
    String? name,
    String? note,
    String? platform,
    int? lastOpenedAt,
    bool? signedIn,
    bool? encrypted,
  }) => BrowserAccount(
    id: id,
    name: name ?? this.name,
    note: note ?? this.note,
    platform: platform ?? this.platform,
    lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
    signedIn: signedIn ?? this.signedIn,
    encrypted: encrypted ?? this.encrypted,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'note': note,
    'platform': platform,
    'lastOpenedAt': lastOpenedAt,
    'signedIn': signedIn,
    'encrypted': encrypted,
  };

  static BrowserAccount? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    return BrowserAccount(
      id: id,
      name: raw['name'] is String ? raw['name'] as String : '',
      note: raw['note'] is String ? raw['note'] as String : '',
      platform: raw['platform'] is String ? raw['platform'] as String : '',
      lastOpenedAt: raw['lastOpenedAt'] is int ? raw['lastOpenedAt'] as int : 0,
      signedIn: raw['signedIn'] == true,
      encrypted: raw['encrypted'] == true,
    );
  }
}

class BrowserAccounts {
  const BrowserAccounts({required this.accounts, required this.activeId});

  final List<BrowserAccount> accounts;
  final String activeId;

  BrowserAccount get active => accounts.firstWhere((a) => a.id == activeId, orElse: () => accounts.first);

  BrowserAccounts select(String id) =>
      accounts.any((a) => a.id == id) ? BrowserAccounts(accounts: accounts, activeId: id) : this;

  BrowserAccounts add(BrowserAccount account) =>
      BrowserAccounts(accounts: [...accounts, account], activeId: account.id);

  BrowserAccounts update(String id, {required String name, required String note, String platform = ''}) =>
      BrowserAccounts(
        accounts: [for (final a in accounts) a.id == id ? a.copyWith(name: name, note: note, platform: platform) : a],
        activeId: activeId,
      );

  /// Marks [id] opened now; [signedIn] once a page finished loading there.
  BrowserAccounts touch(String id, {bool signedIn = false}) => BrowserAccounts(
    accounts: [
      for (final a in accounts)
        a.id == id
            ? a.copyWith(lastOpenedAt: DateTime.now().millisecondsSinceEpoch, signedIn: signedIn || a.signedIn)
            : a,
    ],
    activeId: activeId,
  );

  /// 登录数据清掉后回到待确认:profile 已删,旧的已登录标记不再成立。
  BrowserAccounts markSignedOut(String id) => BrowserAccounts(
    accounts: [for (final a in accounts) a.id == id ? a.copyWith(signedIn: false) : a],
    activeId: activeId,
  );

  /// Removing the last account leaves a fresh default one, so the page
  /// always has an account to open in. Removing the active account falls
  /// back to the first remaining one.
  BrowserAccounts remove(String id, {required String fallbackId}) {
    final rest = [
      for (final a in accounts)
        if (a.id != id) a,
    ];
    if (rest.isEmpty) {
      final fresh = BrowserAccount(id: fallbackId, name: '');
      return BrowserAccounts(accounts: [fresh], activeId: fresh.id);
    }
    return BrowserAccounts(accounts: rest, activeId: activeId == id ? rest.first.id : activeId);
  }
}

class BrowserAccountStore {
  static const _key = 'browser.accounts.v1';
  static const _legacyLastUrlKey = 'browser.lastUrl.v1';
  static const _legacyHistoryKey = 'browser.history.v1';

  // 历史和上次地址按账号分开存:切账号看不到别人的记录。无痕账号不落盘。
  String _lastUrlKey(String accountId) => 'browser.lastUrl.v2.$accountId';
  String _historyKey(String accountId) => 'browser.history.v2.$accountId';

  Future<Uri?> loadLastUrl(BrowserAccount account) async {
    if (account.encrypted) return null;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_lastUrlKey(account.id));
    final uri = raw == null ? null : Uri.tryParse(raw);
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https') ? uri : null;
  }

  Future<void> saveLastUrl(BrowserAccount account, Uri url) async {
    if (account.encrypted || (url.scheme != 'http' && url.scheme != 'https')) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastUrlKey(account.id), url.toString());
  }

  /// Real visited addresses for [account], newest first, capped.
  Future<List<String>> loadHistory(BrowserAccount account) async {
    if (account.encrypted) return const [];
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_historyKey(account.id)) ?? const [];
  }

  Future<void> recordHistory(BrowserAccount account, Uri url) async {
    if (account.encrypted || (url.scheme != 'http' && url.scheme != 'https')) return;
    final prefs = await SharedPreferences.getInstance();
    final key = _historyKey(account.id);
    final old = prefs.getStringList(key) ?? const <String>[];
    final history = [
      url.toString(),
      for (final h in old)
        if (h != url.toString()) h,
    ];
    await prefs.setStringList(key, history.take(50).toList());
  }

  Future<void> clearHistory(BrowserAccount account) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyKey(account.id));
  }

  Future<void> removeHistory(BrowserAccount account, String url) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _historyKey(account.id);
    final old = prefs.getStringList(key) ?? const <String>[];
    await prefs.setStringList(key, [
      for (final h in old)
        if (h != url) h,
    ]);
  }

  /// Account deleted: its history and last address go with it.
  Future<void> purgeAccount(String accountId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyKey(accountId));
    await prefs.remove(_lastUrlKey(accountId));
  }

  static String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  /// The account list inside the stored map; null is the wrong shape.
  static List<Object?>? _entriesOf(Object? decoded) {
    if (decoded is! Map) return null;
    final list = decoded['accounts'];
    return list is List ? list : null;
  }

  Future<BrowserAccounts> load() async {
    final prefs = await SharedPreferences.getInstance();
    // 旧版全局历史分不清是哪个账号的:直接删,不串给任何账号。
    await prefs.remove(_legacyHistoryKey);
    await prefs.remove(_legacyLastUrlKey);
    final String? raw;
    try {
      raw = prefs.getString(_key);
    } catch (_) {
      // Not even a string: something is stored, so no fresh account may be
      // persisted over it. The page still opens on the fallback account.
      return _fallback;
    }
    final decoded = decodeArchive(raw, _entriesOf, BrowserAccount.fromJson);
    if (decoded.absent) {
      // First run: create the default account and persist it.
      final fresh = BrowserAccount(id: newId(), name: '');
      final state = BrowserAccounts(accounts: [fresh], activeId: fresh.id);
      await save(state);
      return state;
    }
    if (decoded.corrupt) {
      // The stored ids are the only keys to the WebView profiles holding
      // each account's sign-in. Quarantine the damaged value and open on an
      // in-memory fallback; never generate-and-save a replacement list over
      // it (save refuses too, for callers that save right after loading).
      await quarantinePrefsArchive(prefs, _key, raw!);
      return _fallback;
    }
    if (decoded.entries.isEmpty) {
      // A readable but empty list: still no auto-save from load — the
      // fallback lives in memory until a real save persists it.
      return _fallback;
    }
    final top = jsonDecode(raw!) as Map;
    final activeId = top['activeId'];
    return BrowserAccounts(
      accounts: decoded.entries,
      activeId: decoded.entries.any((a) => a.id == activeId) ? activeId as String : decoded.entries.first.id,
    );
  }

  /// Stable id, so the fallback account keeps one WebView profile across
  /// opens while the stored list is unreadable or empty.
  static const _fallback = BrowserAccounts(
    accounts: [BrowserAccount(id: 'default', name: '')],
    activeId: 'default',
  );

  Future<void> save(BrowserAccounts state) async {
    final prefs = await SharedPreferences.getInstance();
    // Re-checks the stored value: corrupt stays untouched, and entries that
    // did not decode ride along verbatim instead of being dropped.
    final invalidRaw = await guardPrefsArchiveSave(prefs, _key, _entriesOf, BrowserAccount.fromJson);
    if (invalidRaw == null) return;
    await prefs.setString(
      _key,
      jsonEncode({
        'accounts': [for (final a in state.accounts) a.toJson(), ...invalidRaw],
        'activeId': state.activeId,
      }),
    );
  }
}

/// 删 profile 的结果,分清原因:提示文案要准确,不笼统吓人。
enum ProfileDeleteResult {
  /// profile 和它的 cookie/localStorage/IndexedDB/缓存都已删。
  deleted,

  /// 设备 WebView 不支持 MULTI_PROFILE,各账号共用默认 profile,
  /// 单个账号的登录数据没法单独清(清共用数据会连别的账号一起登出)。
  unsupported,

  /// 还有 WebView 在用这个 profile(AndroidX 拒绝删除使用中的 profile),
  /// 关掉那些 WebView 后重试能成。
  inUse,

  /// 原生侧其它失败,或这台设备根本没有原生实现(iOS/鸿蒙)。
  failed,
}

/// The native side (WebProfilePlugin.kt): puts a fresh WebView into an
/// account's profile before its first load, and deletes a profile when its
/// account goes. Where MULTI_PROFILE is unsupported the WebView keeps the
/// shared default profile.
class WebProfileChannel {
  static const _channel = MethodChannel('dsh/web_profile');

  static Future<bool> setProfile(int webViewId, String profileName) async {
    try {
      return await _channel.invokeMethod<bool>('setProfile', {'id': webViewId, 'profile': profileName}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// [clearSharedIfUnsupported]:删的是最后一个账号时才传 true——不支持
  /// 隔离的设备上登录数据在共用 profile 里,没别的账号会被连带登出,
  /// 可以把共用 cookie/存储一并清掉。
  static Future<ProfileDeleteResult> deleteProfile(String profileName, {bool clearSharedIfUnsupported = false}) async {
    try {
      final raw = await _channel.invokeMethod<String>('deleteProfile', {
        'profile': profileName,
        'clearSharedIfUnsupported': clearSharedIfUnsupported,
      });
      return switch (raw) {
        'deleted' => ProfileDeleteResult.deleted,
        'unsupported' => ProfileDeleteResult.unsupported,
        'inUse' => ProfileDeleteResult.inUse,
        _ => ProfileDeleteResult.failed,
      };
    } on MissingPluginException {
      return ProfileDeleteResult.failed;
    } on PlatformException {
      return ProfileDeleteResult.failed;
    }
  }

  /// 使用中多半是刚关掉的 WebView 还没销毁完(销毁排在帧后),
  /// 等一等重试几次;不支持隔离重试也没用,直接报。
  static Future<ProfileDeleteResult> deleteProfileWithRetry(
    String profileName, {
    bool clearSharedIfUnsupported = false,
    int attempts = 6,
    Duration delay = const Duration(milliseconds: 350),
  }) async {
    var result = ProfileDeleteResult.failed;
    for (var i = 0; i < attempts; i++) {
      if (i > 0) await Future<void>.delayed(delay);
      result = await deleteProfile(profileName, clearSharedIfUnsupported: clearSharedIfUnsupported);
      if (result != ProfileDeleteResult.inUse) return result;
    }
    return result;
  }
}

/// 内置常用站点快捷:起始页和账号页空状态都有,点开在当前环境打开。
const browserShortcuts = <(String, String)>[
  ('Google', 'https://www.google.com'),
  ('GitHub', 'https://github.com'),
  ('X', 'https://x.com'),
  ('ChatGPT', 'https://chatgpt.com'),
];
