import 'package:dsh_app/themes/theme_contrast_guard.dart';
import 'package:dsh_app/themes/theme_pack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('纯白 pure-white built-in theme', () {
    test('is registered in builtIns and resolvable by id', () {
      expect(ThemePack.builtIns, contains(ThemePack.pureWhite));
      expect(ThemePack.builtInById('pure-white'), ThemePack.pureWhite);
      expect(isValidThemeId(ThemePack.pureWhite.id), isTrue);
      final ids = ThemePack.builtIns.map((p) => p.id).toList();
      expect(ids.toSet().length, ids.length, reason: 'built-in ids stay unique');
    });

    test('light mode is a clean white page, not gray-blue', () {
      final light = ThemePack.pureWhite.palette.light;
      expect(light.backdropTop, 0xFFFFFFFF);
      expect(light.surface, 0xFFFFFFFF);
      expect(ThemePack.pureWhite.palette.glowOpacity, 0.0);
      expect(ThemePack.pureWhite.surfaces.pattern, ThemeBackdropPattern.none);
    });

    test('text colors pass WCAG contrast on white', () {
      final light = ThemePack.pureWhite.palette.light;
      for (final fg in [light.onSurface, light.onSurfaceVariant, light.textTertiary, light.link]) {
        expect(fg, isNotNull);
        expect(themeContrastRatio(fg!, 0xFFFFFFFF), greaterThanOrEqualTo(themeMinTextContrast));
      }
      expect(themeContrastRatio(light.onUserBubble!, light.userBubble!), greaterThanOrEqualTo(themeMinTextContrast));
    });

    test('survives the contrast guard unchanged in identity', () {
      final safe = sanitizeThemePackContrast(ThemePack.pureWhite);
      expect(safe.id, 'pure-white');
      expect(safe.palette.light.backdropTop, 0xFFFFFFFF);
    });
  });
}
