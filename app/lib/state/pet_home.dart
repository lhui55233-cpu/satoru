import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 宠物机(拓麻歌子)本地状态:选中的卡带与每只宠物的互动计数.
/// 独立 key,不碰桌宠 prefs.
const String kPetHomePrefsKey = 'petHome.state.v1';

@immutable
class PetHomeState {
  const PetHomeState({this.cartridge = 'gojo', this.counts = const {}});

  final String cartridge;

  /// petId -> [feed, pet, play]
  final Map<String, List<int>> counts;

  List<int> countsFor(String petId) => counts[petId] ?? const [0, 0, 0];

  PetHomeState copyWith({String? cartridge, Map<String, List<int>>? counts}) =>
      PetHomeState(cartridge: cartridge ?? this.cartridge, counts: counts ?? this.counts);

  String encode() => jsonEncode({'cartridge': cartridge, 'counts': counts});

  static PetHomeState decode(String? raw) {
    if (raw == null || raw.isEmpty) return const PetHomeState();
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return const PetHomeState();
      final counts = <String, List<int>>{};
      final rawCounts = map['counts'];
      if (rawCounts is Map) {
        rawCounts.forEach((key, value) {
          if (value is List) {
            counts[key.toString()] = [
              for (var i = 0; i < 3; i++) i < value.length && value[i] is num ? (value[i] as num).toInt() : 0,
            ];
          }
        });
      }
      return PetHomeState(cartridge: map['cartridge']?.toString() ?? 'gojo', counts: counts);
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
    state = AsyncData(next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kPetHomePrefsKey, next.encode());
  }

  Future<void> selectCartridge(String id) async {
    final current = state.value ?? await future;
    await _save(current.copyWith(cartridge: id));
  }

  /// action: 0 喂食 1 摸摸 2 玩耍
  Future<void> interact(String petId, int action) async {
    final current = state.value ?? await future;
    final next = Map<String, List<int>>.from(current.counts);
    final list = List<int>.from(current.countsFor(petId));
    list[action] += 1;
    next[petId] = list;
    await _save(current.copyWith(counts: next));
  }
}
