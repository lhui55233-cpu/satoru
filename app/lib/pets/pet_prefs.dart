// 宠物设置 (docs/design/pets.md §2.1, §7), kept in SharedPreferences like the
// other appearance settings: which pet (or none), its size, quiet mode, where
// it stands, and 「藏起来 1 小时」. The overlay keeps its own switches natively.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../performance/performance_state.dart';
import 'pet_library.dart';
import 'pet_state.dart';

/// The pets that ship with the app, in picker order.
const builtInPets = ['gojo-playful-large-fix', 'whale-girl'];

/// The default pet.
const defaultPetId = 'gojo-playful-large-fix';

/// Explicit choice for the existing Android overlay. Pixel remains the default.
enum PetOverlayRenderer {
  pixel,
  character;

  /// 'companion' is the name older saves wrote for [character].
  static PetOverlayRenderer fromName(String? value) =>
      value == 'companion' ? character : values.asNameMap()[value] ?? pixel;
}

/// 「取景」 for the companion in the overlay, as the stage reads `floatZoom`
/// and `floatY` (app/assets/companion/stage.js): her model stands 2 tall
/// around 0, the camera looks at `y` and magnifies by `zoom`.
enum PetOverlayFraming {
  /// The whole of her, with a little room around ([PetPrefs]' defaults).
  full(zoom: 0.9, y: 0),

  /// Twice as close and looking half-way up: her upper half fills what the
  /// whole of her did. A first guess from the numbers above, not tuned on a phone.
  half(zoom: 1.8, y: 0.5);

  const PetOverlayFraming({required this.zoom, required this.y});

  final double zoom;
  final double y;

  /// The preset [prefs] holds; anything else (set some other way) reads as [full].
  static PetOverlayFraming of(PetPrefs prefs) => prefs.floatZoom == half.zoom && prefs.floatY == half.y ? half : full;
}

@immutable
class PetPrefs {
  const PetPrefs({
    this.packId = defaultPetId,
    this.packExplicit = true,
    this.identityPackId,
    this.identityName,
    this.customName,
    this.customAvatarPath,
    this.size = PetSize.medium,
    this.customHeight = 44,
    this.quiet = false,
    this.position = defaultPosition,
    this.hiddenUntil,
    this.overlayRenderer = PetOverlayRenderer.pixel,
    this.floatZoom = 0.9,
    this.floatY = 0,
    this.fade = true,
    this.loaded = false,
  });

  /// Where a new pet stands: a quarter along its perch, clear of the
  /// jump-to-bottom key on the right.
  static const defaultPosition = 0.25;

  /// The chosen pet, or [noPetId] (「不显示」).
  final String packId;
  final bool packExplicit;

  /// Agent 身份的形象包:上次选的非「无宠物」包。关桌宠/隐藏/精简模式
  /// 都不清它;从未选过为 null(身份退回 Satoru)。
  final String? identityPackId;

  /// 身份名字快照:包加载失败时保留名字,不悄悄变 S。
  final String? identityName;

  /// 用户给当前 Agent 改的名字/头像(个人页点头像/名字改):盖过形象包的,
  /// 与桌宠解耦——换桌宠、关桌宠都不动它,清空才回形象包的。
  final String? customName;
  final String? customAvatarPath;
  final PetSize size;

  /// 自定义's body height, dp, within [PetSize.customMin]–[PetSize.customMax].
  /// Kept while a preset is chosen, so going back to 自定义 finds it again.
  final double customHeight;

  /// The body height to draw at, dp.
  double get bodyHeight => size == PetSize.custom ? customHeight : size.bodyHeight;

  /// 「安静模式」: moves only, no bubbles.
  final bool quiet;

  /// Where its foot stands along its perch, as a share of the perch's width.
  final double position;

  /// 「藏起来 1 小时」 until then.
  final DateTime? hiddenUntil;
  final PetOverlayRenderer overlayRenderer;
  final double floatZoom;
  final double floatY;

  /// 「闲着时变淡」: out of the app, the pet (or her float) fades back when nothing goes on.
  final bool fade;
  final bool loaded;

  bool get enabled => packId != noPetId;

  bool hiddenAt(DateTime now) => hiddenUntil != null && hiddenUntil!.isAfter(now);

  PetPrefs copyWith({
    String? packId,
    bool? packExplicit,
    String? identityPackId,
    String? identityName,
    String? customName,
    bool clearCustomName = false,
    String? customAvatarPath,
    bool clearCustomAvatar = false,
    PetSize? size,
    double? customHeight,
    bool? quiet,
    double? position,
    DateTime? hiddenUntil,
    bool clearHidden = false,
    PetOverlayRenderer? overlayRenderer,
    double? floatZoom,
    double? floatY,
    bool? fade,
    bool? loaded,
  }) => PetPrefs(
    packId: packId ?? this.packId,
    packExplicit: packExplicit ?? this.packExplicit,
    identityPackId: identityPackId ?? this.identityPackId,
    identityName: identityName ?? this.identityName,
    customName: clearCustomName ? null : (customName ?? this.customName),
    customAvatarPath: clearCustomAvatar ? null : (customAvatarPath ?? this.customAvatarPath),
    size: size ?? this.size,
    customHeight: customHeight ?? this.customHeight,
    quiet: quiet ?? this.quiet,
    position: position ?? this.position,
    hiddenUntil: clearHidden ? null : (hiddenUntil ?? this.hiddenUntil),
    overlayRenderer: overlayRenderer ?? this.overlayRenderer,
    floatZoom: floatZoom ?? this.floatZoom,
    floatY: floatY ?? this.floatY,
    fade: fade ?? this.fade,
    loaded: loaded ?? this.loaded,
  );

  @override
  bool operator ==(Object other) =>
      other is PetPrefs &&
      other.packId == packId &&
      other.packExplicit == packExplicit &&
      other.identityPackId == identityPackId &&
      other.identityName == identityName &&
      other.customName == customName &&
      other.customAvatarPath == customAvatarPath &&
      other.size == size &&
      other.customHeight == customHeight &&
      other.quiet == quiet &&
      other.position == position &&
      other.hiddenUntil == hiddenUntil &&
      other.overlayRenderer == overlayRenderer &&
      other.floatZoom == floatZoom &&
      other.floatY == floatY &&
      other.fade == fade &&
      other.loaded == loaded;

  @override
  int get hashCode => Object.hash(
    packId,
    packExplicit,
    identityPackId,
    identityName,
    customName,
    customAvatarPath,
    size,
    customHeight,
    quiet,
    position,
    hiddenUntil,
    overlayRenderer,
    floatZoom,
    floatY,
    fade,
    loaded,
  );
}

class PetPrefsController extends Notifier<PetPrefs> {
  static const keys = (
    pack: 'pet.pack',
    identityPack: 'pet.identity_pack',
    identityName: 'pet.identity_name',
    customName: 'pet.custom_name',
    customAvatar: 'pet.custom_avatar',
    size: 'pet.size',
    customHeight: 'pet.custom_height',
    quiet: 'pet.quiet',
    position: 'pet.position',
    hidden: 'pet.hidden_until',
    renderer: 'pet.overlay_renderer',
    framing: 'pet.overlay_framing',
    fade: 'pet.overlay_fade',
  );

  late Future<void> _loaded;

  @override
  PetPrefs build() {
    ref.listen(performanceDefaultsProvider.select((p) => p.petEnabled), (_, next) {
      if (!state.packExplicit) state = state.copyWith(packId: next ? defaultPetId : noPetId);
    });
    _loaded = _load();
    return const PetPrefs(packExplicit: false);
  }

  // Some preference stores return whole numbers as int, even for double settings.
  static double? _readDouble(SharedPreferences prefs, String key) => switch (prefs.get(key)) {
    num value => value.toDouble(),
    _ => null,
  };

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      await performanceReady(ref);
      if (!ref.mounted) return;
      final pack = prefs.getString(keys.pack);
      // A brought pet stays chosen; removing it here picks the default
      // (UserPetsController.remove). A stored id that no longer ships
      // (deepy-whale, the old default) is not explicit either, so those
      // saves land on the current default instead of a missing pack.
      final explicit = pack == noPetId || builtInPets.contains(pack) || (pack != null && isUserPet(pack));
      final hidden = prefs.getInt(keys.hidden);
      var zoom = 0.9, y = 0.0;
      try {
        final framing = jsonDecode(prefs.getString(keys.framing) ?? '{}');
        if (framing is Map) {
          final z = framing['zoom'], offset = framing['y'];
          if (z is num && z.isFinite && z > 0 && z <= 4) zoom = z.toDouble();
          if (offset is num && offset.isFinite && offset >= -1 && offset <= 1) y = offset.toDouble();
        }
      } on FormatException {
        // A corrupt framing preference cannot change the renderer default.
      }
      final chosenPack = explicit
          ? pack!
          : ref.read(performanceDefaultsProvider).petEnabled
          ? defaultPetId
          : noPetId;
      final storedIdentity = prefs.getString(keys.identityPack);
      final identityValid =
          storedIdentity != null &&
          storedIdentity != noPetId &&
          (builtInPets.contains(storedIdentity) || isUserPet(storedIdentity));
      state = PetPrefs(
        packId: chosenPack,
        packExplicit: explicit,
        identityPackId: identityValid
            ? storedIdentity
            : chosenPack != noPetId
            ? chosenPack
            : null,
        identityName: prefs.getString(keys.identityName),
        customName: prefs.getString(keys.customName),
        customAvatarPath: prefs.getString(keys.customAvatar),
        size: PetSize.fromName(prefs.getString(keys.size)),
        customHeight: _customHeight(_readDouble(prefs, keys.customHeight)),
        quiet: prefs.getBool(keys.quiet) ?? false,
        position: (_readDouble(prefs, keys.position) ?? PetPrefs.defaultPosition).clamp(0.0, 1.0),
        hiddenUntil: hidden == null ? null : DateTime.fromMillisecondsSinceEpoch(hidden),
        // The companion room is gone and the overlay offers no renderer
        // choice, so a stored character choice lands back on the pixel pet
        // instead of stranding the window on a renderer nobody can undo.
        overlayRenderer: PetOverlayRenderer.pixel,
        floatZoom: zoom,
        floatY: y,
        fade: prefs.getBool(keys.fade) ?? true,
        loaded: true,
      );
    } catch (_) {
      // No preferences backend (tests): defaults.
      if (ref.mounted) state = state.copyWith(loaded: true);
    }
  }

  /// Applies once the stored values are in, so a late load can't undo a change.
  Future<void> _save(PetPrefs Function(PetPrefs) apply, Future<void> Function(SharedPreferences) write) async {
    await _loaded;
    if (!ref.mounted) return;
    state = apply(state);
    try {
      await write(await SharedPreferences.getInstance());
    } catch (_) {
      // Kept for this run only.
    }
  }

  /// A pet, or [noPetId]. Choosing one also brings a hidden pet back.
  Future<void> setPack(String id, {String? name}) => _save(
    (s) => s.copyWith(
      packId: id,
      packExplicit: true,
      clearHidden: true,
      identityPackId: id == noPetId ? s.identityPackId : id,
      identityName: id == noPetId ? s.identityName : name,
    ),
    (p) async {
      await p.setString(keys.pack, id);
      await p.remove(keys.hidden);
      if (id != noPetId) {
        await p.setString(keys.identityPack, id);
        if (name != null) await p.setString(keys.identityName, name);
      }
    },
  );

  /// The pet changed for the person, not by them (theirs is being removed):
  /// unlike [setPack], 「藏起来 1 小时」 stays as it was.
  Future<void> replacePack(String id) => _save(
    (s) => s.copyWith(packId: id, packExplicit: true, identityPackId: id == noPetId ? s.identityPackId : id),
    (p) async {
      await p.setString(keys.pack, id);
      if (id != noPetId) await p.setString(keys.identityPack, id);
    },
  );

  /// First run's 「桌宠与悬浮窗」 was picked: the default pet, unless a pet
  /// (or 「不显示」) was chosen already. Without it a light phone, whose
  /// default is no pet, would turn on 「App 外显示」 with nothing to show.
  Future<void> adoptDefault() async {
    await _loaded;
    if (!ref.mounted || state.packExplicit) return;
    await setPack(defaultPetId);
  }

  /// 改 Agent 名字;null/空回形象包的名字。
  Future<void> setCustomName(String? name) {
    final trimmed = name?.trim();
    final value = trimmed == null || trimmed.isEmpty ? null : trimmed;
    return _save(
      (s) => s.copyWith(customName: value, clearCustomName: value == null),
      (p) => value == null ? p.remove(keys.customName) : p.setString(keys.customName, value),
    );
  }

  /// 换 Agent 头像(图片已拷进 App 私有目录);null 回形象包头像。
  Future<void> setCustomAvatar(String? path) => _save(
    (s) => s.copyWith(customAvatarPath: path, clearCustomAvatar: path == null),
    (p) => path == null ? p.remove(keys.customAvatar) : p.setString(keys.customAvatar, path),
  );

  Future<void> setSize(PetSize v) => _save((s) => s.copyWith(size: v), (p) => p.setString(keys.size, v.name));

  /// 自定义's height, dp; clamped to its range.
  Future<void> setCustomHeight(double dp) {
    final h = _customHeight(dp);
    return _save((s) => s.copyWith(customHeight: h), (p) => p.setDouble(keys.customHeight, h));
  }

  static double _customHeight(double? dp) =>
      dp == null || !dp.isFinite ? 44 : dp.clamp(PetSize.customMin, PetSize.customMax).toDouble();
  Future<void> setQuiet(bool v) => _save((s) => s.copyWith(quiet: v), (p) => p.setBool(keys.quiet, v));
  Future<void> setFade(bool v) => _save((s) => s.copyWith(fade: v), (p) => p.setBool(keys.fade, v));
  Future<void> setOverlayRenderer(PetOverlayRenderer value) =>
      _save((s) => s.copyWith(overlayRenderer: value), (p) => p.setString(keys.renderer, value.name));

  /// Model-relative framing, kept together in one preference. The default is
  /// full-body; it does not inherit the room's camera or gestures.
  Future<void> setOverlayFraming({required double zoom, required double y}) {
    if (!zoom.isFinite || zoom <= 0 || zoom > 4 || !y.isFinite || y < -1 || y > 1) {
      throw ArgumentError('Invalid companion framing');
    }
    return _save(
      (s) => s.copyWith(floatZoom: zoom, floatY: y),
      (p) => p.setString(keys.framing, jsonEncode({'zoom': zoom, 'y': y})),
    );
  }

  Future<void> setPosition(double v) {
    final x = v.clamp(0.0, 1.0);
    return _save((s) => s.copyWith(position: x), (p) => p.setDouble(keys.position, x));
  }

  /// 「藏起来 1 小时」.
  Future<void> hideUntil(DateTime until) =>
      _save((s) => s.copyWith(hiddenUntil: until), (p) => p.setInt(keys.hidden, until.millisecondsSinceEpoch));

  Future<void> unhide() => _save((s) => s.copyWith(clearHidden: true), (p) => p.remove(keys.hidden));
}

final petPrefsProvider = NotifierProvider<PetPrefsController, PetPrefs>(PetPrefsController.new);
