// 通知整理与剪贴板助手:本机分类与识别,内容只在她点开/点摘要时才进对话。
// 通知走既有 dsh/companion 通道(NoticeListener,默认关、逐应用授权);
// 剪贴板只在前台、开关打开后读(Android 后台本就读不到)。

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum NoticeImportance { urgent, normal, low }

class NoticeItem {
  const NoticeItem({required this.pkg, required this.appName, required this.text, required this.atMs});

  final String pkg;
  final String appName;
  final String text;
  final int atMs;

  NoticeImportance get importance => classifyNotice(text);
}

const _urgentWords = [
  '验证码', '银行', '转账', '到账', '扣款', '还款', '逾期', '会议', '开会', '航班', '高铁',
  '快递已', '取件', '签收', '报警', '紧急', '截止', '缴费', '挂号', '就诊',
];
const _lowWords = ['优惠', '促销', '折扣', '红包', '抽奖', '推荐', '广告', '直播', '上新', '会员日', '积分'];

NoticeImportance classifyNotice(String text) {
  if (_urgentWords.any(text.contains)) return NoticeImportance.urgent;
  if (_lowWords.any(text.contains)) return NoticeImportance.low;
  return NoticeImportance.normal;
}

Map<NoticeImportance, List<NoticeItem>> groupNotices(List<NoticeItem> items) {
  final sorted = [...items]..sort((a, b) => b.atMs.compareTo(a.atMs));
  return {
    for (final level in NoticeImportance.values)
      level: [for (final i in sorted) if (i.importance == level) i],
  };
}

enum ClipboardKind { link, code, address, phone }

class ClipboardHit {
  const ClipboardHit(this.kind, this.value);
  final ClipboardKind kind;
  final String value;
}

final _linkRe = RegExp(r'https?://[^\s<>"）)]+');
final _codeRe = RegExp(r'(?:验证码|校验码|动态码|code)[^\d]{0,12}(\d{4,8})', caseSensitive: false);
final _phoneRe = RegExp(r'(?<!\d)1[3-9]\d{9}(?!\d)');
final _addressRe = RegExp(r'[\u4e00-\u9fa5]{2,}(?:省|市|区|县|镇|街道|路|街|巷|号楼|小区|大厦)[\u4e00-\u9fa5\d\-号室层单元栋]{0,30}');

/// 复制内容里值得一键处理的东西;没有就 null,不打扰。
ClipboardHit? detectClipboard(String text) {
  final t = text.trim();
  if (t.isEmpty || t.length > 2000) return null;
  final code = _codeRe.firstMatch(t);
  if (code != null) return ClipboardHit(ClipboardKind.code, code.group(1)!);
  final link = _linkRe.firstMatch(t);
  if (link != null) return ClipboardHit(ClipboardKind.link, link.group(0)!);
  final phone = _phoneRe.firstMatch(t);
  if (phone != null && t.length < 60) return ClipboardHit(ClipboardKind.phone, phone.group(0)!);
  final address = _addressRe.firstMatch(t);
  if (address != null && address.group(0)!.length >= 6) {
    return ClipboardHit(ClipboardKind.address, address.group(0)!);
  }
  return null;
}

class AssistPrefs {
  const AssistPrefs({this.clipboardOn = false, this.clipboardSeen = false, this.noticeSeen = false, this.loaded = false});
  final bool clipboardOn;
  final bool clipboardSeen;
  final bool noticeSeen;
  final bool loaded;

  AssistPrefs copyWith({bool? clipboardOn, bool? clipboardSeen, bool? noticeSeen, bool? loaded}) => AssistPrefs(
    clipboardOn: clipboardOn ?? this.clipboardOn,
    clipboardSeen: clipboardSeen ?? this.clipboardSeen,
    noticeSeen: noticeSeen ?? this.noticeSeen,
    loaded: loaded ?? this.loaded,
  );
}

class AssistPrefsNotifier extends Notifier<AssistPrefs> {
  static const _clipOn = 'assist_clipboard_on';
  static const _clipSeen = 'assist_clipboard_seen';
  static const _noticeSeen = 'assist_notice_seen';

  @override
  AssistPrefs build() {
    _load();
    return const AssistPrefs();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state = AssistPrefs(
      clipboardOn: prefs.getBool(_clipOn) ?? false,
      clipboardSeen: prefs.getBool(_clipSeen) ?? false,
      noticeSeen: prefs.getBool(_noticeSeen) ?? false,
      loaded: true,
    );
  }

  Future<void> setClipboardOn(bool on) async {
    state = state.copyWith(clipboardOn: on, clipboardSeen: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_clipOn, on);
    await prefs.setBool(_clipSeen, true);
  }

  Future<void> markNoticeSeen() async {
    state = state.copyWith(noticeSeen: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_noticeSeen, true);
  }
}

final assistPrefsProvider = NotifierProvider<AssistPrefsNotifier, AssistPrefs>(AssistPrefsNotifier.new);

/// 通知监听的原生面:状态、开关、逐应用级别、当前快照(非破坏性读)。
class NoticeBridge {
  static const _channel = MethodChannel('dsh/companion');

  Future<Map<String, Object?>> status() async =>
      await _channel.invokeMapMethod<String, Object?>('notices.status') ?? const {};

  Future<Map<String, Object?>> setEnabled(bool enabled) async =>
      await _channel.invokeMapMethod<String, Object?>('notices.setEnabled', {'enabled': enabled}) ?? const {};

  Future<void> setLevel(String pkg, String level) =>
      _channel.invokeMethod('notices.setLevel', {'pkg': pkg, 'level': level});

  Future<List<Map<String, Object?>>> recentApps() async {
    final raw = await _channel.invokeListMethod<Object?>('notices.recentApps') ?? const [];
    return [for (final e in raw) if (e is Map) e.cast<String, Object?>()];
  }

  Future<List<NoticeItem>> snapshot() async {
    final raw = await _channel.invokeListMethod<Object?>('notices.snapshot') ?? const [];
    return [
      for (final e in raw)
        if (e is Map)
          NoticeItem(
            pkg: '${e['pkg']}',
            appName: '${e['appName']}',
            text: '${e['text']}',
            atMs: (e['atMs'] as num?)?.toInt() ?? 0,
          ),
    ];
  }
}

final noticeBridgeProvider = Provider<NoticeBridge>((ref) => NoticeBridge());
