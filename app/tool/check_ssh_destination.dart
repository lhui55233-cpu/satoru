import '../lib/remote/ssh/ssh_destination.dart';

void main() {
  const example = (host: 'my-agent.on.pc.place', user: 'pc', port: 22178);
  for (final input in ['ssh -p 22178 pc@my-agent.on.pc.place', 'ssh pc@my-agent.on.pc.place -p22178']) {
    if (parseSshDestination(input) != example) throw StateError(input);
  }
  if (parseSshDestination('ssh dev@[::1]') != (host: '::1', user: 'dev', port: 22)) throw StateError('IPv6');
  for (final input in [
    'ssh pc@host echo test',
    'ssh -p 0 pc@host',
    'ssh -p 65536 pc@host',
    'ssh pc@host;id',
    'ssh -o ProxyCommand=foo pc@host',
    'ssh pc@host\nwhoami',
    'ssh -p 22 pc@host -p 23',
    'ssh a:secret@host',
    'ssh pc@-bad',
    'ssh pc@a..b',
    'ssh pc@host:123',
  ]) {
    if (parseSshDestination(input) != null) throw StateError('Unexpectedly accepted $input');
  }
  print('PASS PC.Place SSH syntax, IPv6, port bounds, unsafe options and trailing commands');
}
