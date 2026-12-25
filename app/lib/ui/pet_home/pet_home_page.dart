import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/pet_home.dart';
import '../shell/page_frame.dart';
import 'cartridge_carousel.dart';

/// 一张卡带 = 一只宠物 + 它在屏幕里的四种表情(待机/喂食/摸摸/玩耍).
class PetCartridge {
  const PetCartridge(this.id, this.name, this.color, this.frames);
  final String id;
  final String name;
  final Color color;
  final List<String> frames; // idle, feed, pet, play
}

const petCartridges = <PetCartridge>[
  PetCartridge('gojo', '悟鱼烧', Color(0xFFBFD9E8), [
    'assets/pets/gojo-playful-large-fix/idle.png',
    'assets/pets/gojo-playful-large-fix/snack.png',
    'assets/pets/gojo-playful-large-fix/tickle.png',
    'assets/pets/gojo-playful-large-fix/hop.png',
  ]),
  PetCartridge('pink-fish', '小粉鱼', Color(0xFFF6CBD8), [
    'assets/pets/pink-fish/idle.png',
    'assets/pets/pink-fish/happy.png',
    'assets/pets/pink-fish/poke.png',
    'assets/pets/pink-fish/swim.png',
  ]),
  PetCartridge('whale-girl', '鲸娘', Color(0xFFC9DCEB), [
    'assets/pets/whale-girl/idle.png',
    'assets/pets/whale-girl/happy.png',
    'assets/pets/whale-girl/tickle.png',
    'assets/pets/whale-girl/swim.png',
  ]),
];

/// 拓麻歌子页:机器本体 + 屏幕里的宠物 + 三颗真按键,下方卡带横排切换.
class PetHomePage extends ConsumerStatefulWidget {
  const PetHomePage({super.key});

  @override
  ConsumerState<PetHomePage> createState() => _PetHomePageState();
}

class _PetHomePageState extends ConsumerState<PetHomePage> {
  int _frame = 0;
  Timer? _backToIdle;

  @override
  void dispose() {
    _backToIdle?.cancel();
    super.dispose();
  }

  void _act(PetCartridge cart, int action) {
    unawaited(ref.read(petHomeProvider.notifier).interact(cart.id, action));
    setState(() => _frame = action + 1);
    _backToIdle?.cancel();
    _backToIdle = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _frame = 0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(petHomeProvider).value ?? const PetHomeState();
    final cart = petCartridges.firstWhere((c) => c.id == state.cartridge, orElse: () => petCartridges.first);
    final counts = state.countsFor(cart.id);
    final labels = [l10n.petHomeFeed, l10n.petHomePet, l10n.petHomePlay];

    return AppPage.list(
      title: l10n.petAdopt,
      children: [
        // 机器本体:蛋形外壳、屏幕、三颗按键.
        Center(
          child: Container(
            key: const ValueKey('pet_home_device'),
            width: 300,
            padding: const EdgeInsets.fromLTRB(28, 36, 28, 28),
            decoration: BoxDecoration(
              color: cart.color,
              borderRadius: const BorderRadius.vertical(
                top: Radius.elliptical(150, 190),
                bottom: Radius.elliptical(150, 120),
              ),
              border: Border.all(color: const Color(0xFF4A3F35), width: 3),
              boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 10))],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  key: const ValueKey('pet_home_screen'),
                  width: 220,
                  height: 220,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF7F3DF),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFF4A3F35), width: 3),
                  ),
                  child: Stack(
                    children: [
                      Positioned(
                        top: 10,
                        left: 14,
                        child: Text(
                          cart.name,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF4A3F35)),
                        ),
                      ),
                      Center(
                        child: AnimatedScale(
                          scale: _frame == 0 ? 1 : 1.12,
                          duration: const Duration(milliseconds: 320),
                          curve: Curves.elasticOut,
                          child: Image.asset(
                            cart.frames[_frame],
                            key: ValueKey('pet_home_frame_$_frame'),
                            width: 150,
                            height: 150,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  '${labels[0]} ${counts[0]} · ${labels[1]} ${counts[1]} · ${labels[2]} ${counts[2]}',
                  key: const ValueKey('pet_home_counts'),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF4A3F35)),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Material(
                            color: const Color(0xFFFFFBF2),
                            shape: const CircleBorder(side: BorderSide(color: Color(0xFF4A3F35), width: 2.5)),
                            child: InkWell(
                              key: ValueKey('pet_home_button_$i'),
                              customBorder: const CircleBorder(),
                              onTap: () => _act(cart, i),
                              child: const SizedBox(width: 52, height: 52),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            labels[i],
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF4A3F35)),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        // 卡带排:厚壳轮播横拖挑选,点选插卡切换.
        CartridgeCarousel(
          cartridges: petCartridges,
          selectedId: cart.id,
          onSelect: (id) {
            setState(() => _frame = 0);
            unawaited(ref.read(petHomeProvider.notifier).selectCartridge(id));
          },
        ),
      ],
    );
  }
}
