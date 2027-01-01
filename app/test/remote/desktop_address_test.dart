import 'package:flutter_test/flutter_test.dart';

import 'desktop_address_check.dart' show desktopAddressCases;

void main() {
  for (final entry in desktopAddressCases.entries) {
    test(entry.key, entry.value);
  }
}
