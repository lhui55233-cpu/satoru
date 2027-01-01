// Read only the destination of a pasted SSH command. Never pass pasted text
// to a shell. In particular, reject remote commands, extra flags and URIs
// containing credentials instead of silently ignoring the suffix.
import 'dart:io' show InternetAddress, InternetAddressType;

typedef SshDestination = ({String host, String user, int port});

SshDestination? parseSshDestination(String text) {
  final input = text.trim();
  if (input.length > 400 || input.contains(RegExp(r'[\x00-\x1f\x7f]'))) return null;
  final command = RegExp(r'^ssh +(?:-p *([0-9]{1,5}) +)?([^ ]+)(?: +-p *([0-9]{1,5}))?$').firstMatch(input);
  if (command == null || (command[1] != null && command[3] != null)) return null;
  final port = int.tryParse(command[1] ?? command[3] ?? '22');
  if (port == null || port < 1 || port > 65535) return null;
  final split = command[2]!.split('@');
  if (split.length != 2 || !RegExp(r'^[A-Za-z_][A-Za-z0-9._-]{0,63}$').hasMatch(split.first)) return null;
  var host = split.last;
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
    if (InternetAddress.tryParse(host)?.type != InternetAddressType.IPv6 || host.contains('%')) return null;
  } else {
    final label = RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$');
    if (host.length > 253 || !host.split('.').every(label.hasMatch)) return null;
  }
  return (host: host, user: split.first, port: port);
}
