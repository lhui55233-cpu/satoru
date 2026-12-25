// The engine writes Timeline task trees in its locale preference's
// language; unset, it falls back to the engine process locale (English on
// the phone), so the app seeds it from its own language — once, and never
// over a preference somebody already set.

import 'package:dsh_app/state/engine_locale_sync.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

SettingsDescription described({Map<String, Object?>? localeValue, bool writable = true, bool withLocale = true}) {
  return SettingsDescription(
    writable: writable,
    namespaces: {
      if (withLocale)
        'locale': SettingsNamespaceView(
          ns: 'locale',
          schema: SchemaNode.unknown(),
          value: localeValue ?? const {},
          revision: 3,
          writable: writable,
        ),
    },
  );
}

void main() {
  test('unset preference seeds the app language', () {
    expect(engineLocaleToSeed(described(), 'zh'), 'zh');
    expect(engineLocaleToSeed(described(localeValue: const {'preference': ''}), 'zh'), 'zh');
  });

  test('a set preference is left alone', () {
    expect(engineLocaleToSeed(described(localeValue: const {'preference': 'en'}), 'zh'), isNull);
    expect(engineLocaleToSeed(described(localeValue: const {'preference': 'zh'}), 'zh'), isNull);
  });

  test('no locale entry or a read-only profile seeds nothing', () {
    expect(engineLocaleToSeed(described(withLocale: false), 'zh'), isNull);
    expect(engineLocaleToSeed(described(writable: false), 'zh'), isNull);
  });
}
