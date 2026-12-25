import 'package:dsh_app/remote/ssh/ssh_host_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('screenUrl survives json round trip and copyWith clearing', () {
    const config = SshHostConfig(
      id: 'ssh-1',
      name: 'VPS',
      host: 'example.com',
      user: 'me',
      screenUrl: 'http://example.com:6080/vnc.html',
    );
    final back = SshHostConfig.fromJson(config.toJson());
    expect(back, config);
    expect(back!.screenUrl, 'http://example.com:6080/vnc.html');
    expect(config.copyWith(screenUrl: () => null).screenUrl, isNull);
    expect(config.copyWith(name: 'x').screenUrl, config.screenUrl);
  });

  test('old json without screenUrl still loads, blank screenUrl drops', () {
    final old = SshHostConfig.fromJson({'id': 'ssh-1', 'host': 'h', 'user': 'me'});
    expect(old!.screenUrl, isNull);
    final blank = SshHostConfig.fromJson({'id': 'ssh-1', 'host': 'h', 'user': 'me', 'screenUrl': '  '});
    expect(blank!.screenUrl, isNull);
  });
}
