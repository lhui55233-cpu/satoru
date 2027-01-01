import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../pets/pet_prefs.dart' show petPrefsProvider;
import '../../pets/pet_signals.dart' show petPackProvider;
import '../../pets/pet_state.dart' show PetStateName;
import '../../state/pet_home.dart';
import '../common/visible_timers.dart';
import '../pets/pet_picker.dart' show PetNoneImportRow;
import '../pets/pet_sprite.dart' show PetSprite;
import '../shell/page_frame.dart';
import 'cartridge_carousel.dart';
import 'pet_room_painter.dart';

/// 一张卡带 = 一只宠物包 + 屏内四种动画(待机/喂食/摸摸/玩耍).
/// 动画名对应 pack.json 里的精灵条,走 PetSprite 裁帧播放,
/// 不能把整条精灵图当一张图塞(会被压成一条线).
class PetCartridge {
  const PetCartridge(this.id, this.packId, this.name, this.color, this.anims, this.sleepAnim, this.walkAnim);
  final String id;
  final String packId;
  final String name;
  final Color color;
  final List<String> anims; // idle, feed, pet, play
  final String sleepAnim;
  final String walkAnim;
}

const petCartridges = <PetCartridge>[
  PetCartridge(
    'gojo',
    'gojo-playful-large-fix',
    '悟鱼烧',
    Color(0xFFBFD9E8),
    ['idle', 'snack', 'tickle', 'hop'],
    'sleep',
    'walk',
  ),
  PetCartridge(
    'whale-girl',
    'whale-girl',
    '鲸娘',
    Color(0xFFC9DCEB),
    ['idle', 'happy', 'tickle', 'swim'],
    'sleeping',
    'swim',
  ),
];

/// 卡带宠物精灵:按动画名播 pack 里的精灵条,身体约 [size] 高.
class PetCartridgeSprite extends ConsumerWidget {
  const PetCartridgeSprite({super.key, required this.cart, required this.anim, required this.size, this.still = false});

  final PetCartridge cart;
  final String anim;
  final double size;
  final bool still;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pack = ref.watch(petPackProvider(cart.packId)).value;
    if (pack == null) return SizedBox(width: size, height: size);
    final animation = pack.animations[anim] ?? pack.animFor(PetStateName.idle);
    return SizedBox(
      width: size,
      height: size,
      child: FittedBox(
        fit: BoxFit.contain,
        child: PetSprite(pack: pack, anim: animation, scale: size / pack.contentBox.height, still: still),
      ),
    );
  }
}

/// 拓麻歌子页:机器本体 + 屏幕里的宠物 + 三颗真按键,下方卡带横排切换.
class PetHomePage extends StatelessWidget {
  const PetHomePage({super.key, this.clock});

  /// 测试注入时钟(黄昏/夜里睡觉按它算);不传用真实时间.
  final DateTime Function()? clock;

  @override
  Widget build(BuildContext context) => AppPage.list(
    title: context.l10n.petAdopt,
    children: [PetHomeBody(clock: clock)],
  );
}

enum _TamView { pet, menu, feedIng, feedBowl, rename }

enum _PetAction { idle, feed, play, pat }

/// 拓麻歌子本体:照小手机现成的移植(js/07 renderBody/tamScreenInner/tamNav
/// + js/82 黄昏金光与夜里睡觉 + js/88 房间背景静态层),不另做一套。
/// 粉色圆胖机身 340×372、230 方形银边屏、屏顶三状态条+金币、三圆钮
/// ‹ ✓ › 导航屏幕菜单(喂食选食材选碗/玩耍/摸摸/改名/返回)、爱心天线/
/// 链子/11 颗爱心。屏内有走动、追球、吃食、摸摸与夜间睡觉。下方厚壳卡带轮播选宠并同步桌宠,不显示/导入
/// 留在卡带下方。
class PetHomeBody extends ConsumerStatefulWidget {
  const PetHomeBody({super.key, this.clock});

  final DateTime Function()? clock;

  @override
  ConsumerState<PetHomeBody> createState() => _PetHomeBodyState();
}

class _PetHomeBodyState extends ConsumerState<PetHomeBody> with TickerProviderStateMixin, VisibleTimers {
  _TamView _view = _TamView.pet;
  int _sel = 0;
  int _frame = 0;
  String? _bubble;
  late DateTime _nameUntil;
  DateTime _wakeUntil = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _backToIdle;
  Timer? _bubbleTimer;
  Timer? _tick;
  Timer? _wanderTimer;
  late final AnimationController _zzz;
  late final AnimationController _actionCtrl;
  late final AnimationController _bootCtrl;
  _PetAction _action = _PetAction.idle;
  int _wanderStep = 0;
  int _feedIngredient = 0;
  bool _booting = false;
  String _bootName = '';
  final _renameController = TextEditingController();
  final _random = math.Random();

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _nameUntil = _now().add(const Duration(milliseconds: 2600));
    _zzz = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
    _actionCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
    _bootCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  }

  @override
  void pauseTimers() {
    _tick?.cancel();
    _tick = null;
    _wanderTimer?.cancel();
    _wanderTimer = null;
    _zzz.stop();
  }

  void _syncRoomClock(DateTime now, bool sleeping, bool reduced) {
    if (!timersEnabled) return;
    if (sleeping || reduced || _view != _TamView.pet || _action != _PetAction.idle || _booting) {
      _wanderTimer?.cancel();
      _wanderTimer = null;
    } else {
      _wanderTimer ??= Timer.periodic(const Duration(milliseconds: 3200), (_) => setState(() => _wanderStep++));
    }
    // The background only changes by the minute during dusk. Day and night
    // need just the next phase boundary, or the end of a brief wake-up.
    final hour = now.hour;
    final next = hour < 6 || hour >= 22
        ? DateTime(now.year, now.month, now.day + (hour >= 22 ? 1 : 0), 6)
        : hour < 17
        ? DateTime(now.year, now.month, now.day, 17)
        : DateTime(now.year, now.month, now.day, hour, now.minute + 1);
    var until = next;
    for (final deadline in [_wakeUntil, _nameUntil]) {
      if (deadline.isAfter(now) && deadline.isBefore(until)) until = deadline;
    }
    _tick?.cancel();
    _tick = Timer(until.difference(now), () => setState(() {}));
  }

  @override
  void dispose() {
    _backToIdle?.cancel();
    _bubbleTimer?.cancel();
    pauseTimers();
    _zzz.dispose();
    _actionCtrl.dispose();
    _bootCtrl.dispose();
    _renameController.dispose();
    super.dispose();
  }

  void _say(String text) {
    setState(() => _bubble = text);
    _bubbleTimer?.cancel();
    _bubbleTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _bubble = null);
    });
  }

  void _showFrame(int frame) {
    setState(() => _frame = frame);
    _backToIdle?.cancel();
    _backToIdle = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _frame = 0);
    });
  }

  List<String> _items(L10n l10n) => switch (_view) {
    _TamView.menu => [l10n.petHomeFeed, l10n.petHomePlay, l10n.petHomePet, l10n.petHomeRename, l10n.commonBack],
    _TamView.feedIng => [l10n.petHomeMilk, l10n.petHomeBread, l10n.petHomeCake, l10n.commonCancel],
    _TamView.feedBowl => [l10n.petHomeCeramicBowl, l10n.petHomeFishPlate, l10n.petHomeGoblet, l10n.commonCancel],
    _ => const [],
  };

  /// 三圆钮导航,照小手机 tamNav:宠物画面按任意钮开菜单,左右选、中间确认;
  /// 改名视图中间保存、左右回菜单不保存.
  Future<void> _nav(int act, PetCartridge cart, String displayName) async {
    final l10n = context.l10n;
    if (act == 1) {
      Feel.press();
    } else {
      Feel.tick();
    }
    if (_view == _TamView.pet) {
      setState(() {
        _view = _TamView.menu;
        _sel = 0;
      });
      return;
    }
    if (_view == _TamView.rename) {
      if (act == 1) {
        final ok = await ref.read(petHomeProvider.notifier).rename(cart.id, _renameController.text);
        if (!mounted) return;
        if (ok) {
          final name = ref.read(petHomeProvider).value?.nameFor(cart.id) ?? _renameController.text.trim();
          setState(() {
            _view = _TamView.pet;
            _nameUntil = _now().add(const Duration(seconds: 6));
          });
          Feel.moment(Haptic.success, Cue.approval);
          _say(l10n.petHomeBubbleRenamed(name));
        } else {
          setState(() {
            _view = _TamView.menu;
            _sel = 3;
          });
        }
      } else {
        setState(() {
          _view = _TamView.menu;
          _sel = 3;
        });
      }
      return;
    }
    final items = _items(l10n);
    if (act == 0) {
      setState(() => _sel = (_sel + items.length - 1) % items.length);
      return;
    }
    if (act == 2) {
      setState(() => _sel = (_sel + 1) % items.length);
      return;
    }
    // 确认
    switch (_view) {
      case _TamView.menu:
        switch (_sel) {
          case 0:
            setState(() {
              _view = _TamView.feedIng;
              _sel = 0;
            });
          case 1:
            await _play(cart);
          case 2:
            await _pat(cart);
          case 3:
            _renameController.text = displayName;
            setState(() => _view = _TamView.rename);
          default:
            setState(() => _view = _TamView.pet);
        }
      case _TamView.feedIng:
        if (_sel == 3) {
          setState(() => _view = _TamView.pet);
        } else {
          setState(() {
            _feedIngredient = _sel;
            _view = _TamView.feedBowl;
            _sel = 0;
          });
        }
      case _TamView.feedBowl:
        if (_sel == 3) {
          setState(() => _view = _TamView.pet);
        } else {
          await _feed(cart);
        }
      case _TamView.pet || _TamView.rename:
        break;
    }
  }

  void _wake() => _wakeUntil = _now().add(const Duration(seconds: 9));

  void _startAction(_PetAction action, Duration duration) {
    setState(() => _action = action);
    _actionCtrl.duration = duration;
    _actionCtrl.forward(from: 0).whenComplete(() {
      if (mounted) setState(() => _action = _PetAction.idle);
    });
  }

  void _boot(String name) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    setState(() {
      _booting = true;
      _bootName = name;
    });
    _bootCtrl.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      setState(() => _booting = false);
      Feel.moment(Haptic.success, Cue.settle);
    });
  }

  Future<void> _feed(PetCartridge cart) async {
    final l10n = context.l10n;
    final fed = await ref.read(petHomeProvider.notifier).interact(cart.id, 0);
    if (!mounted) return;
    if (!fed) {
      // 饱腹 ≥98 吃不下:留在选碗页,气泡说一句(照 tamDoFeed).
      Feel.moment(Haptic.thud, Cue.error);
      _say(l10n.petHomeBubbleFull);
      return;
    }
    _wake();
    setState(() => _view = _TamView.pet);
    _showFrame(1);
    _startAction(_PetAction.feed, const Duration(milliseconds: 2600));
    Feel.moment(Haptic.on, Cue.done);
    _say(l10n.petHomeBubbleFeedDone);
  }

  Future<void> _pat(PetCartridge cart) async {
    final l10n = context.l10n;
    await ref.read(petHomeProvider.notifier).interact(cart.id, 1);
    if (!mounted) return;
    _wake();
    setState(() => _view = _TamView.pet);
    _showFrame(2);
    _startAction(_PetAction.pat, const Duration(milliseconds: 1600));
    Feel.moment(Haptic.on, Cue.approval);
    _say([l10n.petHomeBubblePat1, l10n.petHomeBubblePat2, l10n.petHomeBubblePat3][_random.nextInt(3)]);
  }

  Future<void> _play(PetCartridge cart) async {
    final l10n = context.l10n;
    await ref.read(petHomeProvider.notifier).interact(cart.id, 2);
    if (!mounted) return;
    _wake();
    setState(() => _view = _TamView.pet);
    _showFrame(3);
    _startAction(_PetAction.play, const Duration(milliseconds: 3600));
    Feel.moment(Haptic.on, Cue.done);
    _say([l10n.petHomeBubblePlay1, l10n.petHomeBubblePlay2, l10n.petHomeBubblePlay3][_random.nextInt(3)]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(petHomeProvider).value ?? const PetHomeState();
    final cart = petCartridges.firstWhere((c) => c.id == state.cartridge, orElse: () => petCartridges.first);
    final displayName = state.nameFor(cart.id) ?? cart.name;
    final now = _now();
    final phase = petRoomPhaseFor(now);
    final sleeping = phase.sleeping && !now.isBefore(_wakeUntil);
    final reduced = MediaQuery.disableAnimationsOf(context);
    _syncRoomClock(now, sleeping, reduced);
    // Zzz 只在睡着时飘(且尊重减少动态效果),醒着不跑动画.
    final animateZzz = timersEnabled && sleeping && !reduced && _view == _TamView.pet;
    if (animateZzz && !_zzz.isAnimating) {
      _zzz.repeat();
    } else if (!animateZzz && _zzz.isAnimating) {
      _zzz.stop();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: 356,
              height: 402,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(left: 8, top: 14, child: _device(l10n, state, cart, displayName, phase, sleeping)),
                  // 左上爱心天线
                  Positioned(
                    left: 32,
                    top: 0,
                    child: SizedBox(
                      width: 30,
                      height: 38,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: 13,
                            top: 14,
                            child: Transform.rotate(
                              angle: -0.17,
                              child: Container(
                                width: 3,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFe5a3b1),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                          const Positioned(left: 3, top: 0, child: _Heart(size: 24, color: Color(0xFFf27d9d))),
                        ],
                      ),
                    ),
                  ),
                  // 右侧金属链子 + 小猫挂件
                  const Positioned(
                    left: 322,
                    top: 62,
                    child: CustomPaint(size: Size(26, 126), painter: _ChainPainter()),
                  ),
                  // 机身下方卡槽
                  Positioned(
                    left: 139,
                    top: 378,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 240),
                      width: _booting ? 96 : 78,
                      height: 7,
                      decoration: BoxDecoration(
                        color: _booting ? const Color(0xFFf7c948) : const Color(0xFFd89aa7),
                        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(6)),
                        boxShadow: _booting
                            ? const [BoxShadow(color: Color(0x99f7c948), blurRadius: 12, spreadRadius: 2)]
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        // 卡带排:厚壳轮播横拖挑选,点选插卡切换.
        CartridgeCarousel(
          cartridges: petCartridges,
          selectedId: cart.id,
          onSelect: (id) {
            Feel.thud();
            final pickedName = state.nameFor(id) ?? petCartridges.where((c) => c.id == id).firstOrNull?.name ?? id;
            _boot(pickedName);
            setState(() {
              _frame = 0;
              _view = _TamView.pet;
              _bubble = null;
              _nameUntil = _now().add(const Duration(milliseconds: 2600));
            });
            unawaited(ref.read(petHomeProvider.notifier).selectCartridge(id));
            // 卡带切换同步桌宠:同一只宠物,不再两边各选各的。
            final picked = petCartridges.where((c) => c.id == id).firstOrNull;
            if (picked != null) {
              unawaited(ref.read(petPrefsProvider.notifier).setPack(picked.packId, name: picked.name));
            }
          },
        ),
        const SizedBox(height: 4),
        const PetNoneImportRow(),
      ],
    );
  }

  Widget _device(
    L10n l10n,
    PetHomeState state,
    PetCartridge cart,
    String displayName,
    ({PetRoomPhase phase, double golden, double night, bool sleeping}) phase,
    bool sleeping,
  ) {
    return Container(
      key: const ValueKey('pet_home_device'),
      width: 340,
      height: 372,
      padding: const EdgeInsets.fromLTRB(55, 54, 55, 1),
      decoration: BoxDecoration(
        gradient: const RadialGradient(
          center: Alignment(-0.55, -0.75),
          radius: 1.35,
          colors: [Color(0xFFfff2f3), Color(0xFFfce4e8), Color(0xFFf7cdd6), Color(0xFFf0b9c6)],
          stops: [0, 0.3, 0.62, 1],
        ),
        borderRadius: const BorderRadius.vertical(
          top: Radius.elliptical(170, 186),
          bottom: Radius.elliptical(160, 174),
        ),
        border: Border.all(color: const Color(0xFF2E2226), width: 2.6),
        boxShadow: const [
          BoxShadow(color: Color(0xFF2E2226), offset: Offset(5, 7)),
          BoxShadow(color: Color(0x61be7882), blurRadius: 44, offset: Offset(0, 26)),
        ],
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 机身 11 颗爱心(位置照小手机 tamBodyHearts,相对机身换算到内容区)
          for (final h in _bodyHearts)
            Positioned(
              left: h.$1 - 55,
              top: h.$2 - 54,
              child: Transform.rotate(
                angle: h.$4 * math.pi / 180,
                child: _Heart(size: h.$3, color: h.$5),
              ),
            ),
          Column(
            children: [
              _screen(l10n, state, cart, displayName, phase, sleeping),
              const SizedBox(height: 44),
              _buttons(cart, displayName),
            ],
          ),
        ],
      ),
    );
  }

  // (left, top, size, rotateDeg, color) 相对 340×372 机身;bottom 的已换算.
  static const _bodyHearts = <(double, double, double, double, Color)>[
    (96, 1, 13, -12, Color(0xFFd14d6e)),
    (150, 0, 13, 6, Color(0xFFef8ba6)),
    (4, 48, 13, -8, Color(0xFFd14d6e)),
    (4, 130, 14, 8, Color(0xFFef8ba6)),
    (4, 215, 13, -6, Color(0xFFf6b8c6)),
    (323, 190, 13, 6, Color(0xFFd14d6e)),
    (323, 250, 13, -10, Color(0xFFef8ba6)),
    (22, 357, 14, -8, Color(0xFFd14d6e)),
    (304, 357, 14, 10, Color(0xFFd14d6e)),
    (52, 359, 13, 6, Color(0xFFef8ba6)),
    (275, 359, 13, -6, Color(0xFFf6b8c6)),
  ];

  Widget _screen(
    L10n l10n,
    PetHomeState state,
    PetCartridge cart,
    String displayName,
    ({PetRoomPhase phase, double golden, double night, bool sleeping}) phase,
    bool sleeping,
  ) {
    return SizedBox(
      key: const ValueKey('pet_home_screen'),
      width: 230,
      height: 230,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          const Positioned.fill(child: CustomPaint(painter: _BezelPainter())),
          Positioned(
            left: 12,
            top: 12,
            width: 206,
            height: 206,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                children: [
                  ColoredBox(
                    color: const Color(0xFFfffdf4),
                    child: switch (_view) {
                      _TamView.pet => _petView(l10n, state, cart, displayName, phase, sleeping),
                      _TamView.rename => _renameView(l10n),
                      _ => _menuView(l10n),
                    },
                  ),
                  const Positioned.fill(
                    child: IgnorePointer(child: CustomPaint(painter: _LcdGridPainter())),
                  ),
                  if (_booting)
                    Positioned.fill(
                      child: AnimatedBuilder(
                        animation: _bootCtrl,
                        builder: (context, _) {
                          final t = _bootCtrl.value;
                          return Opacity(
                            opacity: t < 0.82 ? 1 : (1 - (t - 0.82) / 0.18).clamp(0.0, 1.0),
                            child: ColoredBox(
                              key: const ValueKey('pet_home_boot'),
                              color: const Color(0xFF173F3A),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const _Heart(size: 26, color: Color(0xFFf7c948)),
                                  const SizedBox(height: 10),
                                  Text(
                                    '正在唤醒 $_bootName',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFFfff6d8),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  SizedBox(
                                    width: 128,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(999),
                                      child: LinearProgressIndicator(
                                        value: t,
                                        minHeight: 7,
                                        color: const Color(0xFFf7c948),
                                        backgroundColor: const Color(0x33ffffff),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          // 屏幕右下角小猫摆件
          Positioned(
            right: -8,
            bottom: -8,
            child: Transform.rotate(
              angle: 0.14,
              child: const CustomPaint(size: Size(32, 32), painter: _CatCharmPainter(eyes: true)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _petView(
    L10n l10n,
    PetHomeState state,
    PetCartridge cart,
    String displayName,
    ({PetRoomPhase phase, double golden, double night, bool sleeping}) phase,
    bool sleeping,
  ) {
    final vitals = state.vitalsFor(cart.id);
    final status = sleeping
        ? l10n.petHomeStatusSleeping
        : vitals[0] < 25
        ? l10n.petHomeStatusHungry
        : vitals[1] < 30
        ? l10n.petHomeStatusSad
        : vitals[2] > 30
        ? l10n.petHomeStatusLove
        : l10n.petHomeStatusHello;
    final showName = _now().isBefore(_nameUntil);
    return Stack(
      children: [
        Positioned.fill(child: CustomPaint(painter: PetRoomPainter(phase.phase))),
        if (phase.golden > 0)
          Positioned.fill(child: ColoredBox(color: Color.fromRGBO(255, 181, 71, 0.14 * phase.golden))),
        if (phase.night > 0) Positioned.fill(child: ColoredBox(color: Color.fromRGBO(62, 54, 80, 0.25 * phase.night))),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            children: [
              _statusTop(l10n, vitals, state.coins),
              Expanded(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(child: _roomPet(cart, sleeping)),
                    if (sleeping)
                      Positioned(
                        left: 30,
                        top: 6,
                        child: AnimatedBuilder(
                          animation: _zzz,
                          builder: (context, _) => Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (var i = 0; i < 3; i++)
                                Opacity(
                                  opacity: _zzzOpacity(i),
                                  child: Transform.translate(
                                    offset: Offset(0, 6 - 20 * _zzzProgress(i)),
                                    child: Text(
                                      i == 0 ? 'Z' : 'z',
                                      style: TextStyle(
                                        fontSize: 15.0 - i * 2.5,
                                        fontWeight: FontWeight.w700,
                                        color: const Color(0xFFfffdf4),
                                        shadows: const [Shadow(color: Color(0x993e3650), blurRadius: 3)],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (showName)
                Text(
                  displayName,
                  key: const ValueKey('pet_home_name'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Color(0xFF2b2a28)),
                ),
              if (_bubble != null && !sleeping)
                Container(
                  key: const ValueKey('pet_home_bubble'),
                  margin: const EdgeInsets.only(top: 2),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: const Color(0xFFf0e6dc)),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: const [BoxShadow(color: Color(0x145a4b3c), blurRadius: 14, offset: Offset(0, 4))],
                  ),
                  child: Text(_bubble!, style: const TextStyle(fontSize: 13, color: Color(0xFF2b2a28))),
                )
              else
                Text(
                  status,
                  key: const ValueKey('pet_home_status'),
                  style: const TextStyle(fontSize: 14, color: Color(0xFF8a8580)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 房间行为层:待机走动呼吸、喂食碗落下走过去吃、玩耍追球、
  /// 摸摸爱心粒子压扁、睡觉盖被。点宠物直接摸,长按开菜单。
  Widget _roomPet(PetCartridge cart, bool sleeping) {
    const wander = [
      Alignment(0, 0.58),
      Alignment(-0.55, 0.54),
      Alignment(0.5, 0.6),
      Alignment(-0.25, 0.66),
      Alignment(0.28, 0.52),
    ];
    return AnimatedBuilder(
      animation: _actionCtrl,
      builder: (context, _) {
        final t = _actionCtrl.value;
        final alignment = switch (_action) {
          _PetAction.feed => const Alignment(-0.18, 0.58),
          _PetAction.play => Alignment(
            math.sin(t * math.pi * 2) * 0.62,
            0.58 - (math.sin(t * math.pi * 4)).abs() * 0.16,
          ),
          _PetAction.pat => const Alignment(0, 0.58),
          _PetAction.idle => sleeping ? const Alignment(-0.62, 0.5) : wander[_wanderStep % wander.length],
        };
        final bob = switch (_action) {
          _PetAction.feed => t > 0.3 ? math.sin((t - 0.3) * math.pi * 8) * 3 : 0.0,
          _PetAction.pat => -math.sin(t * math.pi) * 4,
          _ => 0.0,
        };
        final squashY = _action == _PetAction.pat ? 1 - math.sin(t * math.pi) * 0.12 : 1.0;
        final flip = _action == _PetAction.idle && !sleeping && _wanderStep.isOdd ? -1.0 : 1.0;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            if (_action == _PetAction.feed)
              Align(
                alignment: Alignment(0.48, -1.1 + Curves.bounceOut.transform((t * 2).clamp(0.0, 1.0)) * 1.96),
                child: _bowl(),
              ),
            if (_action == _PetAction.play)
              Align(
                alignment: Alignment(
                  math.sin(t * math.pi * 2 + 0.7) * 0.78,
                  0.88 - (math.sin(t * math.pi * 6)).abs() * 0.5,
                ),
                child: Transform.rotate(
                  angle: t * math.pi * 6,
                  child: Container(
                    key: const ValueKey('pet_home_ball'),
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const RadialGradient(
                        center: Alignment(-0.4, -0.4),
                        colors: [Color(0xFFffffff), Color(0xFFf27d9d), Color(0xFFd14d6e)],
                      ),
                      border: Border.all(color: const Color(0xFF2E2226), width: 1.6),
                    ),
                    child: const Center(child: _Heart(size: 10, color: Colors.white)),
                  ),
                ),
              ),
            if (_action == _PetAction.pat)
              for (var i = 0; i < 5; i++)
                Align(
                  alignment: Alignment(-0.42 + i * 0.21, 0.42 - t * 0.58 + (i.isOdd ? 0.09 : 0)),
                  child: Opacity(
                    opacity: math.sin(t * math.pi).clamp(0.0, 1.0),
                    child: _Heart(
                      key: i == 0 ? const ValueKey('pet_home_hearts') : null,
                      size: 12.0 + i * 1.6,
                      color: i.isOdd ? const Color(0xFFef8ba6) : const Color(0xFFd14d6e),
                    ),
                  ),
                ),
            AnimatedAlign(
              alignment: alignment,
              duration: Duration(milliseconds: _action == _PetAction.idle ? 1100 : 140),
              curve: Curves.easeInOut,
              child: GestureDetector(
                key: const ValueKey('pet_home_pet_tap'),
                // Sprite frames and their transparent padding may skip hit testing.
                behavior: HitTestBehavior.opaque,
                onTap: () => unawaited(_pat(cart)),
                onLongPress: () {
                  Feel.press();
                  setState(() {
                    _view = _TamView.menu;
                    _sel = 0;
                  });
                },
                child: Transform.translate(
                  offset: Offset(0, bob),
                  child: Transform(
                    alignment: Alignment.bottomCenter,
                    transform: Matrix4.diagonal3Values(flip, squashY, 1),
                    child: Transform.rotate(
                      angle: 0,
                      child: AnimatedScale(
                        scale: _frame == 0 ? (_wanderStep.isEven ? 1.0 : 1.05) : 1.12,
                        duration: const Duration(milliseconds: 900),
                        curve: Curves.easeInOut,
                        child: Stack(
                          clipBehavior: Clip.none,
                          alignment: Alignment.center,
                          children: [
                            Positioned(
                              bottom: -3,
                              child: Container(
                                width: 52,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: const Color(0x2E5a4b3c),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                            PetCartridgeSprite(
                              key: ValueKey('pet_home_frame_$_frame'),
                              cart: cart,
                              anim: sleeping
                                  ? cart.sleepAnim
                                  : _frame == 0 && _wanderStep > 0
                                  ? cart.walkAnim
                                  : cart.anims[_frame],
                              size: 70,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (sleeping)
              Align(
                alignment: const Alignment(-0.62, 0.82),
                child: Container(
                  key: const ValueKey('pet_home_blanket'),
                  width: 82,
                  height: 27,
                  decoration: BoxDecoration(
                    color: const Color(0xFFf6b8c6),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(16), bottom: Radius.circular(7)),
                    border: Border.all(color: const Color(0xFF2E2226), width: 1.6),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _Heart(size: 10, color: Colors.white),
                      _Heart(size: 10, color: Color(0xFFd14d6e)),
                      _Heart(size: 10, color: Colors.white),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _bowl() {
    final food = [
      const Color(0xFFffffff),
      const Color(0xFFe8b06c),
      const Color(0xFFf27d9d),
    ][_feedIngredient.clamp(0, 2)];
    return SizedBox(
      key: const ValueKey('pet_home_bowl'),
      width: 46,
      height: 30,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Positioned(
            top: 0,
            child: Container(
              width: 38,
              height: 13,
              decoration: BoxDecoration(
                color: food,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFF2E2226), width: 1.5),
              ),
            ),
          ),
          Positioned(
            top: 9,
            child: Container(
              width: 46,
              height: 20,
              decoration: const BoxDecoration(
                color: Color(0xFF8ec8e8),
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(22)),
                border: Border.fromBorderSide(BorderSide(color: Color(0xFF2E2226), width: 1.6)),
              ),
              child: const Center(child: _Heart(size: 10, color: Colors.white)),
            ),
          ),
        ],
      ),
    );
  }

  double _zzzProgress(int i) => (_zzz.value + i * 0.1875) % 1;
  double _zzzOpacity(int i) {
    final t = _zzzProgress(i);
    return t < 0.25 ? t / 0.25 : (t > 0.7 ? (1 - t) / 0.3 : 1);
  }

  Widget _statusTop(L10n l10n, List<int> vitals, int coins) {
    Widget bar(String label, int pct, Color color) => SizedBox(
      height: 11,
      child: Row(
        children: [
          SizedBox(
            width: 32,
            child: Text(label, style: const TextStyle(fontSize: 10, height: 1.1, color: Color(0xFF9a958f))),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: SizedBox(
                height: 5,
                child: Stack(
                  children: [
                    const Positioned.fill(child: ColoredBox(color: Color(0x1F784650))),
                    FractionallySizedBox(
                      widthFactor: pct.clamp(0, 100) / 100,
                      child: ColoredBox(color: color),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return Row(
      key: const ValueKey('pet_home_bars'),
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              bar(l10n.petHomeSatiety, vitals[0], const Color(0xFFe8a04c)),
              const SizedBox(height: 2),
              bar(l10n.petHomeMood, vitals[1], const Color(0xFFe78fb3)),
              const SizedBox(height: 2),
              bar(l10n.petHomeAffection, vitals[2], const Color(0xFF9db98a)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          width: 15,
          height: 15,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFFf7c948),
            border: Border.all(color: const Color(0xFFd99a00), width: 1.5),
          ),
          child: Center(
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFd99a00), width: 1.2),
              ),
            ),
          ),
        ),
        const SizedBox(width: 3),
        Text(
          '$coins',
          key: const ValueKey('pet_home_coins'),
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF8a6d1f)),
        ),
      ],
    );
  }

  Widget _menuView(L10n l10n) {
    final title = switch (_view) {
      _TamView.menu => l10n.petHomeMenu,
      _TamView.feedIng => l10n.petHomeSelectIngredient,
      _ => l10n.petHomeSelectBowl,
    };
    final items = _items(l10n);
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, maxLines: 1, style: const TextStyle(fontSize: 12, height: 1.2, color: Color(0xFFa08a90))),
          const SizedBox(height: 2),
          for (var i = 0; i < items.length; i++)
            Container(
              key: ValueKey('pet_home_menu_item_$i'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: i == _sel ? const Color(0xFFfdeef1) : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 15,
                    child: Text(i == _sel ? '▶' : '', style: const TextStyle(fontSize: 11, color: Color(0xFF7a3b47))),
                  ),
                  Text(
                    items[i],
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.2,
                      color: i == _sel ? const Color(0xFF7a3b47) : const Color(0xFF5a4a52),
                      fontWeight: i == _sel ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          Text(
            l10n.petHomeNavHint,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, height: 1.2, color: Color(0xFFa08a90)),
          ),
          if (_bubble != null)
            Container(
              key: const ValueKey('pet_home_bubble'),
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: const Color(0xFFf0e6dc)),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(_bubble!, style: const TextStyle(fontSize: 13, color: Color(0xFF2b2a28))),
            ),
        ],
      ),
    );
  }

  Widget _renameView(L10n l10n) {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(l10n.petHomeRenameTitle, style: const TextStyle(fontSize: 13, color: Color(0xFFa08a90))),
          const SizedBox(height: 8),
          SizedBox(
            width: 170,
            child: TextField(
              key: const ValueKey('pet_home_rename_input'),
              controller: _renameController,
              maxLength: 20,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Color(0xFF2b2a28)),
              decoration: InputDecoration(
                counterText: '',
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFFeec3cd)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFFe87a95)),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            l10n.petHomeRenameHint,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Color(0xFFa08a90)),
          ),
        ],
      ),
    );
  }

  Widget _buttons(PetCartridge cart, String displayName) {
    const glyphs = [Icons.chevron_left, Icons.check, Icons.chevron_right];
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // 左/中钮之间一颗小粉爱心
        const Positioned(left: 80, top: 12, child: _Heart(size: 11, color: Color(0xFFe87a95))),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 22),
              Material(
                color: Colors.transparent,
                shape: const CircleBorder(),
                child: InkWell(
                  key: ValueKey('pet_home_button_$i'),
                  customBorder: const CircleBorder(),
                  onTap: () => unawaited(_nav(i, cart, displayName)),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const RadialGradient(
                        center: Alignment(-0.3, -0.44),
                        colors: [Colors.white, Color(0xFFf7f8fa), Color(0xFFe3e6ea), Color(0xFFcfd3d9)],
                        stops: [0, 0.45, 0.78, 1],
                      ),
                      border: Border.all(color: const Color(0xFFc3c8cf)),
                      boxShadow: const [
                        BoxShadow(color: Color(0xFFb0b5bd), offset: Offset(0, 2)),
                        BoxShadow(color: Color(0x40784650), blurRadius: 7, offset: Offset(0, 3)),
                      ],
                    ),
                    child: Icon(glyphs[i], size: 16, color: i == 1 ? const Color(0xFFe87a95) : const Color(0xFF9aa0ab)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// 爱心(小手机的 heart path,24 格).
class _Heart extends StatelessWidget {
  const _Heart({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _HeartPainter(color));
}

class _HeartPainter extends CustomPainter {
  const _HeartPainter(this.color);

  final Color color;

  static Path heartPath(Size size) {
    final s = size.width / 24;
    return Path()
      ..moveTo(12 * s, 21.35 * s)
      ..lineTo(10.55 * s, 20.03 * s)
      ..cubicTo(5.4 * s, 15.36 * s, 2 * s, 12.28 * s, 2 * s, 8.5 * s)
      ..cubicTo(2 * s, 5.42 * s, 4.42 * s, 3 * s, 7.5 * s, 3 * s)
      ..cubicTo(9.24 * s, 3 * s, 10.91 * s, 3.81 * s, 12 * s, 5.09 * s)
      ..cubicTo(13.09 * s, 3.81 * s, 14.76 * s, 3 * s, 16.5 * s, 3 * s)
      ..cubicTo(19.58 * s, 3 * s, 22 * s, 5.42 * s, 22 * s, 8.5 * s)
      ..cubicTo(22 * s, 12.28 * s, 18.6 * s, 15.36 * s, 13.45 * s, 20.04 * s)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(heartPath(size), Paint()..color = color);

  @override
  bool shouldRepaint(_HeartPainter old) => old.color != color;
}

/// 银色金属屏边:上下沿中央各一个浅尖角缺口 + 内圈细深线(照小手机 SVG).
class _BezelPainter extends CustomPainter {
  const _BezelPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 230;
    Path outer() => Path()
      ..moveTo(22 * s, 0)
      ..lineTo(109 * s, 0)
      ..lineTo(115 * s, 6 * s)
      ..lineTo(121 * s, 0)
      ..lineTo(208 * s, 0)
      ..arcToPoint(Offset(230 * s, 22 * s), radius: Radius.circular(22 * s))
      ..lineTo(230 * s, 208 * s)
      ..arcToPoint(Offset(208 * s, 230 * s), radius: Radius.circular(22 * s))
      ..lineTo(121 * s, 230 * s)
      ..lineTo(115 * s, 224 * s)
      ..lineTo(109 * s, 230 * s)
      ..lineTo(22 * s, 230 * s)
      ..arcToPoint(Offset(0, 208 * s), radius: Radius.circular(22 * s))
      ..lineTo(0, 22 * s)
      ..arcToPoint(Offset(22 * s, 0), radius: Radius.circular(22 * s))
      ..close();
    final inner = Path()
      ..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(12 * s, 12 * s, 206 * s, 206 * s), Radius.circular(12 * s)));
    final frame = Path.combine(PathOperation.difference, outer(), inner);
    canvas.drawShadow(frame, const Color(0x47784650), 8, false);
    canvas.drawPath(
      frame,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFf2f4f6), Color(0xFFd3d7dc), Color(0xFFa8adb6)],
          stops: [0, 0.45, 1],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0xFF8a8f99),
    );
    canvas.drawPath(
      outer(),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x735a5f69),
    );
  }

  @override
  bool shouldRepaint(_BezelPainter old) => false;
}

/// 右侧金属链子:挂环 + 6 节交错椭圆链节 + 小猫挂件(照小手机 SVG).
class _ChainPainter extends CustomPainter {
  const _ChainPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final metal = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..shader = const LinearGradient(
        colors: [Colors.white, Color(0xFFe2e6ea), Color(0xFFbcc1c9), Color(0xFF969ca6)],
        stops: [0, 0.35, 0.7, 1],
      ).createShader(Offset.zero & size);
    canvas.drawCircle(const Offset(13, 7), 5.5, metal..strokeWidth = 2.6);
    for (var i = 0; i < 6; i++) {
      final cy = 21.0 + i * 13;
      canvas.save();
      canvas.translate(13, cy);
      canvas.rotate((i.isEven ? 28 : -28) * math.pi / 180);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 13, height: 19),
        Paint()..color = const Color(0x47ffffff),
      );
      canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 13, height: 19), metal..strokeWidth = 2.4);
      canvas.restore();
      canvas.save();
      canvas.translate(i.isEven ? 9 : 17, cy - 6);
      canvas.rotate((i.isEven ? -30 : 30) * math.pi / 180);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 3.4, height: 2),
        Paint()..color = const Color(0xD9ffffff),
      );
      canvas.restore();
    }
    // 小猫挂件
    canvas.save();
    canvas.translate(3, 102);
    _CatCharmPainter.paintCat(canvas, const Size(20, 19), eyes: false);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ChainPainter old) => false;
}

/// 小猫摆件/挂件(照小手机的猫头 path,22×20 格).
class _CatCharmPainter extends CustomPainter {
  const _CatCharmPainter({required this.eyes});

  final bool eyes;

  static void paintCat(Canvas canvas, Size size, {required bool eyes}) {
    final sx = size.width / 22;
    final sy = size.height / 20;
    final path = Path()
      ..moveTo(4 * sx, 9 * sy)
      ..lineTo(5.5 * sx, 2.5 * sy)
      ..lineTo(10 * sx, 5.5 * sy)
      ..lineTo(12 * sx, 5.5 * sy)
      ..lineTo(16.5 * sx, 2.5 * sy)
      ..lineTo(18 * sx, 9 * sy)
      ..cubicTo(18 * sx, 14 * sy, 15.5 * sx, 17.5 * sy, 11 * sx, 17.5 * sy)
      ..cubicTo(6.5 * sx, 17.5 * sy, 4 * sx, 14 * sy, 4 * sx, 9 * sy)
      ..close();
    canvas.drawShadow(path, const Color(0x4dbe7882), 2, false);
    canvas.drawPath(path, Paint()..color = const Color(0xFFfffdf8));
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0xFFe5a3b1),
    );
    if (eyes) {
      final eye = Paint()..color = const Color(0xFF7a3b47);
      canvas.drawCircle(Offset(8 * sx, 10.5 * sy), sx, eye);
      canvas.drawCircle(Offset(14 * sx, 10.5 * sy), sx, eye);
    }
  }

  @override
  void paint(Canvas canvas, Size size) => paintCat(canvas, size, eyes: eyes);

  @override
  bool shouldRepaint(_CatCharmPainter old) => old.eyes != eyes;
}

/// 复古 LCD 网格底纹(Gemini 视觉:淡青网格 + 纸感),只作叠层不挡交互。
class _LcdGridPainter extends CustomPainter {
  const _LcdGridPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x147a9a8a)
      ..strokeWidth = 1;
    for (double x = 0; x <= size.width; x += 8) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y <= size.height; y += 8) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_LcdGridPainter old) => false;
}
