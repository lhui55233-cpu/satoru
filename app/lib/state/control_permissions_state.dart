// 设置 › 权限 › 操控权限: the five control switches on one page. Four of
// them already live where their feature reads them (手机操控 and its
// policies natively, 悬浮窗 natively) and the page only aggregates those;
// the one switch with no home before, 后台浏览器操作, is kept here.
//
// 后台浏览器操作 defaults on, which is how it behaved before the switch
// existed; turning it off blocks browser_* at the executor
// (browser_agent_state.executeBrowserAction) and changes nothing about the
// approval cards: sensitive steps still ask one by one either way.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The persisted 后台浏览器操作 switch (`browser_agent_enabled`).
const browserAgentEnabledKey = 'browser_agent_enabled';

/// What the executor checks before a browser_* action: the saved switch,
/// on when never saved. An unreadable store reads as on, the pre-switch
/// behaviour; the approval card still stands in front of every action.
Future<bool> browserAgentEnabledInPrefs() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(browserAgentEnabledKey) ?? true;
  } catch (_) {
    return true;
  }
}

final browserAgentEnabledProvider = AsyncNotifierProvider<BrowserAgentEnabled, bool>(BrowserAgentEnabled.new);

class BrowserAgentEnabled extends AsyncNotifier<bool> {
  @override
  Future<bool> build() => browserAgentEnabledInPrefs();

  var _latest = 0;

  /// Shown at once and saved; a failed write rolls back unless a later
  /// flip replaced it (the phone-operator model pick's pattern).
  Future<void> set(bool enabled) async {
    final previous = await future;
    final flip = ++_latest;
    if (ref.mounted) state = AsyncData(enabled);
    var saved = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      saved = await prefs.setBool(browserAgentEnabledKey, enabled);
    } finally {
      if (!saved && flip == _latest && ref.mounted) state = AsyncData(previous);
    }
    if (!saved) throw StateError('browser agent switch was not saved');
  }
}
