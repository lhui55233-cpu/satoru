import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 宠物机(拓麻歌子)本地状态:选中的卡带、每只宠物的互动计数与数值
/// (饱腹/心情/亲密度,照小手机 js/07 的口径)、改名与金币.
/// 独立 key,不碰桌宠 prefs.旧存档只有 cartridge+counts,新字段缺省补齐.
const String kPetHomePrefsKey = 'petHome.state.v1';

/// 小手机默认数值:饱腹 70 / 心情 70 / 亲密度 0.
const List<int> kPetHomeDefaultVitals = [70, 70, 0];

int _clamp100(int v) => v < 0 ? 0 : (v > 100 ? 100 : v);

@immutable
class PetHomeState {
  const PetHomeState({
    this.cartridge = 'gojo',
    this.counts = const {},
    this.vitals = const {},
    this.names = const {},
    this.coins = 0,
    this.lastSeenMs,
  });

  final String cartridge;

  /// petId -> [feed, pet, play]
  final Map<String, List<int>> counts;

  /// petId -> [satiety, mood, affection], each 0..100.
  final Map<String, List<int>> vitals;

  /// petId -> 改名后的名字(没改过就没有这一项,用卡带名).
  final Map<String, String> names;

  /// 金币(小手机里来自共享猫;这里只存只显,拓麻歌子本身不收不发).
  final int coins;

  /// 上次保存时刻(epoch ms),离线衰减按它算;旧存档没有则不衰减.
  final int? lastSeenMs;

  List<int> countsFor(String petId) => counts[petId] ?? const [0, 0, 0];

  List<int> vitalsFor(String petId) => vitals[petId] ?? kPetHomeDefaultVitals;

  String? nameFor(String petId) => names[petId];

  PetHomeState copyWith({
    String? cartridge,
    Map<String, List<int>>? counts,
    Map<String, List<int>>? vitals,
    Map<String, String>? names,
    int? coins,
    int? lastSeenMs,
  }) => PetHomeState(
    cartridge: cartridge ?? this.cartridge,
    counts: counts ?? this.counts,
    vitals: vitals ?? this.vitals,
    names: names ?? this.names,
    coins: coins ?? this.coins,
    lastSeenMs: lastSeenMs ?? this.lastSeenMs,
  );

  String encode() => jsonEncode({
    'cartridge': cartridge,
    'counts': counts,
    'vitals': vitals,
    'names': names,
    'coins': coins,
    'lastSeenMs': lastSeenMs,
  });

  static Map<String, List<int>> _intTriples(Object? raw, {bool clamp = false}) {
    final out = <String, List<int>>{};
    if (raw is Map) {
      raw.forEach((key, value) {
        if (value is List) {
          out[key.toString()] = [
            for (var i = 0; i < 3; i++)
              clamp
                  ? _clamp100(
                      i < value.length && value[i] is num ? (value[i] as num).toInt() : kPetHomeDefaultVitals[i],
                    )
                  : (i < value.length && value[i] is num ? (value[i] as num).toInt() : 0),
          ];
        }
      });
    }
    return out;
  }

  /// [now] 只为衰减与测试注入;离线衰减照小手机 catTick:饱腹 -3/h、
  /// 心情 -1/h、亲密度 -1/h,最多算 8 小时.
  static PetHomeState decode(String? raw, {DateTime? now}) {
    if (raw == null || raw.isEmpty) return const PetHomeState();
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return const PetHomeState();
      final names = <String, String>{};
      final rawNames = map['names'];
      if (rawNames is Map) {
        rawNames.forEach((key, value) {
          if (value is String && value.trim().isNotEmpty) names[key.toString()] = value;
        });
      }
      var vitals = _intTriples(map['vitals'], clamp: true);
      final lastSeenMs = map['lastSeenMs'] is num ? (map['lastSeenMs'] as num).toInt() : null;
      final at = now ?? DateTime.now();
      if (lastSeenMs != null && vitals.isNotEmpty) {
        final hours = ((at.millisecondsSinceEpoch - lastSeenMs) / 3600000).clamp(0.0, 8.0);
        if (hours >= 1) {
          final whole = hours.floor();
          vitals = {
            for (final e in vitals.entries)
              e.key: [_clamp100(e.value[0] - 3 * whole), _clamp100(e.value[1] - whole), _clamp100(e.value[2] - whole)],
          };
        }
      }
      return PetHomeState(
        cartridge: const {'gojo', 'whale-girl'}.contains(map['cartridge']) ? map['cartridge'].toString() : 'gojo',
        counts: _intTriples(map['counts']),
        vitals: vitals,
        names: names,
        coins: map['coins'] is num ? (map['coins'] as num).toInt() : 0,
        lastSeenMs: lastSeenMs,
      );
    } on FormatException {
      return const PetHomeState();
    }
  }
}

final petHomeProvider = AsyncNotifierProvider<PetHomeNotifier, PetHomeState>(PetHomeNotifier.new);

class PetHomeNotifier extends AsyncNotifier<PetHomeState> {
  @override
  Future<PetHomeState> build() async {
    final prefs = await SharedPreferences.getInstance();
    return PetHomeState.decode(prefs.getString(kPetHomePrefsKey));
  }

  Future<void> _save(PetHomeState next) async {
    final stamped = next.copyWith(lastSeenMs: DateTime.now().millisecondsSinceEpoch);
    state = AsyncData(stamped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kPetHomePrefsKey, stamped.encode());
  }

  Future<void> selectCartridge(String id) async {
    final current = state.value ?? await future;
    await _save(current.copyWith(cartridge: id));
  }

  /// action: 0 喂食 1 摸摸 2 玩耍.数值照小手机:喂食 饱腹+25/亲密度+2
  /// (饱腹 ≥98 吃不下,返回 false 且数值不动);摸摸 心情+8/亲密度+3;
  /// 玩耍 心情+12/饱腹-5/亲密度+2.
  Future<bool> interact(String petId, int action) async {
    final current = state.value ?? await future;
    final v = List<int>.from(current.vitalsFor(petId));
    if (action == 0 && v[0] >= 98) return false;
    switch (action) {
      case 0:
        v[0] = _clamp100(v[0] + 25);
        v[2] = _clamp100(v[2] + 2);
      case 1:
        v[1] = _clamp100(v[1] + 8);
        v[2] = _clamp100(v[2] + 3);
      default:
        v[1] = _clamp100(v[1] + 12);
        v[0] = _clamp100(v[0] - 5);
        v[2] = _clamp100(v[2] + 2);
    }
    final nextCounts = Map<String, List<int>>.from(current.counts);
    final list = List<int>.from(current.countsFor(petId));
    list[action] += 1;
    nextCounts[petId] = list;
    final nextVitals = Map<String, List<int>>.from(current.vitals)..[petId] = v;
    await _save(current.copyWith(counts: nextCounts, vitals: nextVitals));
    return true;
  }

  /// 改名最多 20 字;空名字不保存(照小手机 tamNav 的 rename 分支).
  Future<bool> rename(String petId, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    final current = state.value ?? await future;
    final next = Map<String, String>.from(current.names)
      ..[petId] = trimmed.length > 20 ? trimmed.substring(0, 20) : trimmed;
    await _save(current.copyWith(names: next));
    return true;
  }
}
