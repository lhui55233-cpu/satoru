final _pcHost = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.on\.pc\.place$', caseSensitive: false);
final _authority = RegExp(r'^https?://(\[[0-9a-f:.]+\]|[a-z0-9_.-]+)(?::[0-9]+)?(?:[/?#]|$)', caseSensitive: false);
final _secret = RegExp(
  r'(?:^|[?&#;])(?:user(?:name)?|password|passwd|pwd|pass|vncpassword|(?:access[_-]?|auth[_-]?)?token|auth|api[_-]?key|secret)=',
  caseSensitive: false,
);

/// A saved override is authoritative, including an invalid one. Never guess a
/// web endpoint from a generic SSH server, port, username or connection string.
Uri? desktopAddress(String sshHost, String? screenUrl) {
  final value = screenUrl?.trim() ?? '';
  if (value.isEmpty) {
    final host = sshHost.trim();
    return _pcHost.hasMatch(host) ? Uri.https(host, '') : null;
  }
  // Check before parsing: Uri normalizes backslashes, empty userinfo and ports.
  if (!_authority.hasMatch(value) || RegExp(r'[\s\x00-\x1f\x7f\\]|%(?![0-9a-fA-F]{2})').hasMatch(value)) return null;
  // Dart defers numeric port parsing until uri.port is read.
  try {
    final uri = Uri.parse(value);
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty || uri.port < 1 || uri.port > 65535) return null;
    if (uri.host.startsWith('.') || uri.host.contains('..')) return null;
    // noVNC also accepts credentials in the fragment, stored with the URL.
    if (_secret.hasMatch(Uri.decodeComponent(uri.query)) || _secret.hasMatch(Uri.decodeComponent(uri.fragment))) {
      return null;
    }
    return uri;
  } on FormatException {
    return null;
  }
}

bool desktopAllowsNavigation(Uri root, String url) {
  final target = desktopAddress('', url);
  return target != null && target.origin == root.origin;
}
