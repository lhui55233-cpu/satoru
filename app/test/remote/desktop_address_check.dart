import '../../lib/remote/ssh/desktop_address.dart';

// Standalone Dart entry; the Flutter suite registers the same cases.
void main() {
  for (final entry in desktopAddressCases.entries) {
    entry.value();
    print('PASS ${entry.key}');
  }
}

void _check(Object? result, Object? expected, {String? reason}) {
  if (result != expected) throw StateError(reason ?? 'unexpected desktop address');
}

const host = 'my-agent.on.pc.place';
final desktopAddressCases = <String, void Function()>{
  'derive just the HTTPS desktop for one PC.Place label': () {
    _check(desktopAddress(' MY-Agent.ON.pc.place ', null), Uri.parse('https://$host'));
    _check(desktopAddress(host, '  '), Uri.parse('https://$host'));
    for (final bad in [
      '',
      'example.com',
      'on.pc.place',
      'a.$host',
      '$host.evil',
      'pc@$host',
      '$host:22',
      'https://$host',
      '$host/',
      '$host.',
      '-$host',
      'x-.on.pc.place',
      'a_b.on.pc.place',
      '${'x' * 64}.on.pc.place',
    ]) {
      _check(desktopAddress(bad, null), null, reason: bad);
    }
  },
  'keep explicit noVNC address including port, path, query and fragment': () {
    for (final url in [
      'http://192.168.1.2:6080/vnc.html?autoconnect=1&resize=scale#view_only=1',
      'https://[::1]:6080/vnc.html',
      'http://localhost:6080',
      'https://desk.example/#path=ws',
    ]) {
      _check(desktopAddress(host, ' $url '), Uri.parse(url));
    }
  },
  'malformed or credential-bearing overrides do not fall back': () {
    for (final bad in [
      'http://',
      'http:///path',
      'bad',
      'file:///x',
      'javascript:foo',
      'http://a:65536',
      'https://a:0',
      'https://a:',
      'https://a:9999999999999999999999999',
      'https://a/?.=%FF',
      'https://a/?.=%20 x',
      'https://a/?.=x%zz',
      'http://bad host',
      'https://u:p@a/',
      'https://u@a/',
      'https://@a/',
      r'https://a\@evil',
      'https://a/?pass%77ord=x',
      'https://a/#Password=x',
      'http://a/?x=1&token=x',
    ]) {
      _check(desktopAddress(host, bad), null, reason: bad);
    }
  },
  'pin scheme, host and effective port for navigations': () {
    final root = desktopAddress(host, null)!;
    _check(desktopAllowsNavigation(root, 'https://$host:443/login'), true);
    for (final bad in [
      'http://$host/',
      'https://$host:8080/',
      'https://other.on.pc.place',
      'https://$host.evil',
      'https://u@$host',
      'data:,x',
      'intent://go',
    ]) {
      _check(desktopAllowsNavigation(root, bad), false);
    }
  },
};
