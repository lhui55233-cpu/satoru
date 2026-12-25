import 'package:dsh_app/phone/phone_channel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('background preview status', () {
    test('a refused floating window is carried to the page', () {
      final status = PhoneBackgroundStatus.fromMap({
        'preview': {'v': 1, 'enabled': true, 'overlayFailed': true},
      });
      expect(status.previewVersion, 1);
      expect(status.previewEnabled, isTrue);
      expect(status.previewOverlayFailed, isTrue);
    });

    test('older native sides without the flag read as not failed', () {
      final status = PhoneBackgroundStatus.fromMap({
        'preview': {'v': 1, 'enabled': true},
      });
      expect(status.previewEnabled, isTrue);
      expect(status.previewOverlayFailed, isFalse);
    });

    test('no preview map at all stays off', () {
      final status = PhoneBackgroundStatus.fromMap({});
      expect(status.previewEnabled, isFalse);
      expect(status.previewOverlayFailed, isFalse);
    });
  });
}
