// 授权分级:只读默认免问;同一任务(同会话同目录)批量授权一次,
// 一小时内同目录同类步骤不再弹;真正危险(删系统、联网外发、改权限、碰凭据)
// 永远逐次弹,批量授权不覆盖。
//
// 分类只看工具名与参数,不执行任何东西。拿不准的命令按「任务」级处理:
// 弹一次,可批量授权;只有明确只读才免问,明确危险才永弹。

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ApprovalRisk { read, task, danger }

class ApprovalClass {
  const ApprovalClass({required this.risk, required this.category, required this.summary, this.scope});

  final ApprovalRisk risk;

  /// read / write / extract / network / delete / other / danger
  final String category;

  /// 中文一句话摘要,弹窗与卡片只露这个,完整命令折叠。
  final String summary;

  /// 任务范围目录(插件安装目录等);同目录子树内的步骤算同一任务。
  final String? scope;

  bool get autoAllow => risk == ApprovalRisk.read;

  /// 批量只给有明确任务目录的写文件/解压,且只覆盖同一类别。
  /// 脚本与未知命令实际能做任意事,不受目录约束,逐次弹;删除、联网同理。
  bool get grantable =>
      risk == ApprovalRisk.task &&
      scope != null &&
      _grantableScope(scope!) &&
      const {'write', 'extract'}.contains(category);

  static bool _grantableScope(String scope) {
    const broad = {'/', '/root', '/home', '/tmp', '/sdcard', '/data', '/etc', '/usr', '/var'};
    return !broad.contains(scope) && scope.split('/').where((e) => e.isNotEmpty).length >= 2;
  }
}

const _readTools = {'read', 'view', 'glob', 'grep', 'ls', 'list_files', 'search_files', 'read_file', 'job_output'};
const _readVerbs = {
  'ls',
  'cat',
  'head',
  'tail',
  'grep',
  'rg',
  'stat',
  'file',
  'du',
  'df',
  'pwd',
  'which',
  'type',
  'wc',
  'sort',
  'uniq',
  'cut',
  'tr',
  'basename',
  'dirname',
  'realpath',
  'readlink',
  'date',
  'whoami',
  'echo',
  'printf',
  'true',
  'test',
  '[',
  'md5sum',
  'sha256sum',
  'diff',
  'cmp',
  'jq',
  'tree',
};
const _writeVerbs = {'cp', 'mv', 'mkdir', 'touch', 'tee', 'install', 'ln', 'rename', 'patch'};
const _dangerVerbs = {
  'sudo',
  'su',
  'chmod',
  'chown',
  'chgrp',
  'dd',
  'mkfs',
  'reboot',
  'shutdown',
  'poweroff',
  'killall',
  'nc',
  'ncat',
  'socat',
  'scp',
  'sftp',
  'ftp',
  'telnet',
  'mount',
  'umount',
  'fdisk',
  'iptables',
  'setprop',
  'pm',
  'am',
};
const _networkVerbs = {'curl', 'wget', 'ssh', 'ping', 'nslookup', 'dig', 'host'};

ApprovalClass classifyApproval(String toolName, Map<String, Object?>? args) {
  final name = toolName.trim();
  if (_readTools.contains(name)) {
    // 只读工具也要看读什么:参数形态认不全、路径不在自动放行范围
    // (工作区/插件/附件/下载/临时目录)一律弹卡,不默认免问。
    final paths = _readPathArgs(args);
    if (paths == null) {
      return const ApprovalClass(risk: ApprovalRisk.task, category: 'read', summary: '读取文件');
    }
    if (paths.any(_isDangerPath)) {
      return ApprovalClass(
        risk: ApprovalRisk.danger,
        category: 'danger',
        summary: '读取凭据或系统文件',
        scope: _scopeOf(paths.first, file: true),
      );
    }
    if (!paths.every(_isAutoReadPath)) {
      return ApprovalClass(
        risk: ApprovalRisk.task,
        category: 'read',
        summary: '读取文件',
        scope: _scopeOf(paths.first, file: true),
      );
    }
    return ApprovalClass(
      risk: ApprovalRisk.read,
      category: 'read',
      summary: '读取文件',
      scope: _scopeOf(paths.first, file: true),
    );
  }
  switch (name) {
    case 'write':
      final path = _pathArg(args);
      return _pathClass('write', '写入 ${_base(path)}', path);
    case 'edit' || 'str_replace_editor':
      final path = _pathArg(args);
      return _pathClass('write', '修改 ${_base(path)}', path);
    case 'web_fetch':
      return const ApprovalClass(risk: ApprovalRisk.task, category: 'network', summary: '打开网页');
    case 'web_search':
      return const ApprovalClass(risk: ApprovalRisk.task, category: 'network', summary: '联网搜索');
    case 'bash' || 'pwsh':
      final command = args?['command'];
      if (command is String && command.trim().isNotEmpty) return classifyCommand(command);
      return const ApprovalClass(risk: ApprovalRisk.task, category: 'other', summary: '运行命令');
    case 'file_push':
      // 素材交换箱锁死专属目录,桥侧拒绝对/.. /符号链接越界;这里只说人话。
      return ApprovalClass(
        risk: ApprovalRisk.task,
        category: 'file-drop',
        summary: '存入素材箱 ${_base(args?['name'] is String ? args!['name'] as String : null)}',
      );
    case 'file_pull':
      return const ApprovalClass(risk: ApprovalRisk.task, category: 'file-drop-read', summary: '从素材箱取素材');
    case 'dsh_control':
      // 有自己的授权与免问逻辑,不进通用批量。
      return const ApprovalClass(risk: ApprovalRisk.danger, category: 'danger', summary: '操作 DSH');
    case 'image_generate':
    case 'generate_image':
      // 生成要花钱:逐次问,不免问、不批量。
      return const ApprovalClass(risk: ApprovalRisk.danger, category: 'image-generate', summary: '生成图片');
    case 'read_web':
      // 当前页可能是她登录着的页面:逐次问,不免问、不批量、本对话都允许也不覆盖。
      return const ApprovalClass(risk: ApprovalRisk.danger, category: 'read-web', summary: '读取内置浏览器当前页');
    default:
      if (name.startsWith('mcp__phone__')) return _phoneClass(name.substring('mcp__phone__'.length), args);
      return ApprovalClass(risk: ApprovalRisk.task, category: 'other:$name', summary: '执行这一步');
  }
}

/// 手机操作只说人话:打开哪个应用、点哪里,不露工具名。
ApprovalClass _phoneClass(String action, Map<String, Object?>? args) {
  String? text(List<String> keys) {
    for (final key in keys) {
      final v = args?[key];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    return null;
  }

  final target = text(const ['name', 'app', 'app_name', 'package', 'target', 'label']);
  final summary = switch (action) {
    'open' => target == null ? '打开应用' : '打开$target',
    'apps' => '查看已装应用',
    'screen' || 'collect' => '看当前屏幕',
    'tap' || 'tap_xy' => '点一下屏幕',
    'type' => '输入文字',
    'scroll' => '滑动屏幕',
    'key' => '按一个键',
    'intent' => target == null ? '打开系统页面' : '打开$target',
    'notify' => '发一条通知',
    'clipboard' => '读写剪贴板',
    'handoff' => '交给你操作',
    _ => '操作手机',
  };
  return ApprovalClass(risk: ApprovalRisk.task, category: 'phone:$action', summary: summary);
}

ApprovalClass _pathClass(String category, String summary, String? path) {
  if (path != null && _isDangerPath(path)) {
    return ApprovalClass(
      risk: ApprovalRisk.danger,
      category: 'danger',
      summary: summary,
      scope: _scopeOf(path, file: true),
    );
  }
  return ApprovalClass(
    risk: ApprovalRisk.task,
    category: category,
    summary: summary,
    scope: _scopeOf(path, file: true),
  );
}

String? _pathArg(Map<String, Object?>? args) {
  for (final key in const ['file_path', 'path', 'filepath', 'filename']) {
    final value = args?[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

/// 只读工具的路径参数:认全部已知键;有认不出的字符串参数或一个路径
/// 都没有时返回 null(未知形态弹卡,不猜)。
List<String>? _readPathArgs(Map<String, Object?>? args) {
  if (args == null || args.isEmpty) return null;
  const pathKeys = {'file_path', 'path', 'filepath', 'filename', 'root', 'dir', 'directory', 'cwd', 'pattern'};
  const plainKeys = {'query', 'offset', 'limit', 'max_results', 'maxResults', 'job_id', 'jobId', 'id'};
  final paths = <String>[];
  for (final entry in args.entries) {
    if (pathKeys.contains(entry.key)) {
      final value = entry.value;
      if (value is String && value.trim().isNotEmpty) {
        paths.add(value.trim());
      } else if (value is List) {
        for (final item in value) {
          if (item is! String || item.trim().isEmpty) return null;
          paths.add(item.trim());
        }
      } else {
        return null;
      }
    } else if (!plainKeys.contains(entry.key) && entry.value is String) {
      return null;
    }
  }
  return paths.isEmpty ? null : paths;
}

/// 自动免问的读取范围:相对路径(不带 `..`)与明确的工作目录。
/// 隐藏配置目录、目录外绝对路径都弹卡;凭据类另按危险处理。
bool _isAutoReadPath(String path) {
  var p = path.trim().replaceAll('\\', '/');
  if (p.contains('://')) return false;
  if (p.startsWith('~/')) p = '/root/${p.substring(2)}';
  p = p.replaceFirst(RegExp(r'^\$\{?HOME\}?/'), '/root/');
  // glob 通配只看通配前的目录部分。
  final glob = p.indexOf(RegExp(r'[*?[]'));
  if (glob >= 0) p = p.substring(0, glob);
  if (!p.startsWith('/')) {
    final parts = p.split('/');
    if (parts.contains('..')) return false;
    return !parts.any((part) => part.startsWith('.') && part.length > 1 && part != '.dsh');
  }
  const roots = [
    '/root/workspace/',
    '/root/.dsh/plugins/',
    '/root/.dsh/attachments/',
    '/root/.dsh/workspace/',
    '/tmp/',
    '/sdcard/Download/',
  ];
  if (!roots.any((root) => p.startsWith(root) || p == root.substring(0, root.length - 1))) return false;
  final rest = p.split('/').where((part) => part.isNotEmpty);
  return !rest.any((part) => part.startsWith('.') && part.length > 1 && part != '.dsh');
}

String _base(String? path) {
  if (path == null || path.isEmpty) return '文件';
  final parts = path.replaceAll('\\', '/').split('/').where((s) => s.isNotEmpty).toList();
  return parts.isEmpty ? path : parts.last;
}

bool _isDangerPath(String path) {
  final p = path.replaceAll('\\', '/');
  if (RegExp(
    r'(^|/)\.(ssh|aws|gnupg|docker|kube)(/|$)|(^|/)\.(netrc|npmrc|pypirc|git-credentials)$|'
    r'(^|/)\.config/(gh|gcloud|op)(/|$)|(^|/)\.git/config$|id_(rsa|ed25519|ecdsa)|'
    r'\.(keystore|pem|key|p12|kdbx|wallet)$|(^|/)(credentials?|secrets?|tokens?)(\.|/|$)|'
    r'(^|/)\.env(\.|$)|(^|/)(cookies|login data|web data|keychain[^/]*)$|\.(sqlite3?|db)$',
    caseSensitive: false,
  ).hasMatch(p)) {
    return true;
  }
  return RegExp(r'^/(etc|usr|var|system|proc|sys|dev|boot)(/|$)').hasMatch(p);
}

/// 路径归到任务目录:插件目录取到插件名那层;[file] 时先去掉文件名
/// (不按扩展名猜,带点的目录名和无扩展名文件都不会算错)。`.`/`..`
/// 先词法归一,免得 `my/../other` 借前缀混进已授权目录。
String? _scopeOf(String? path, {bool file = false}) {
  if (path == null || path.trim().isEmpty) return null;
  var p = path.trim().replaceAll('\\', '/');
  if (p.contains('://')) return null;
  if (p.startsWith('~/')) p = '/root/${p.substring(2)}';
  p = p.replaceFirst(RegExp(r'^\$\{?HOME\}?/'), '/root/');
  final absolute = p.startsWith('/');
  final parts = <String>[];
  for (final part in p.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (parts.isNotEmpty && parts.last != '..') {
        parts.removeLast();
      } else if (!absolute) {
        parts.add(part);
      }
      continue;
    }
    parts.add(part);
  }
  if (file && parts.isNotEmpty) parts.removeLast();
  if (parts.isEmpty) return absolute ? '/' : null;
  p = '${absolute ? '/' : ''}${parts.join('/')}';
  final plugin = RegExp(r'^(.*/plugins/[^/]+)').firstMatch(p);
  if (plugin != null) return plugin.group(1);
  return p;
}

ApprovalClass classifyCommand(String command) {
  // 命令替换/进程替换里藏的命令分段看不见:不当只读,整条按任务级弹。
  if (command.contains(r'$(') || command.contains('`') || command.contains('<(') || command.contains('>(')) {
    return const ApprovalClass(risk: ApprovalRisk.task, category: 'other', summary: '运行带替换的命令');
  }
  if (RegExp(r'\|\s*(sh|bash|zsh)\b').hasMatch(command.toLowerCase())) {
    return const ApprovalClass(risk: ApprovalRisk.danger, category: 'danger', summary: '下载并直接执行脚本');
  }
  final segments = _segments(command);
  ApprovalClass? worst;
  String? cwd;
  for (final segment in segments) {
    final tokens = _effectiveTokens(_tokens(segment));
    if (tokens.isEmpty) continue;
    final verb = tokens.first.split('/').last;
    if (verb == 'cd' && tokens.length > 1) {
      cwd = _scopeOf(tokens[1]) ?? tokens[1];
      worst ??= ApprovalClass(risk: ApprovalRisk.read, category: 'read', summary: '查看目录', scope: cwd);
      continue;
    }
    final cls = _classifySegment(segment, tokens, verb, cwd);
    if (worst == null || _rank(cls) > _rank(worst)) {
      worst = cls.scope == null && cwd != null
          ? ApprovalClass(risk: cls.risk, category: cls.category, summary: cls.summary, scope: cwd)
          : cls;
    }
    if (worst.risk == ApprovalRisk.danger) return worst;
  }
  return worst ?? const ApprovalClass(risk: ApprovalRisk.task, category: 'other', summary: '运行命令');
}

int _rank(ApprovalClass c) => switch (c.risk) {
  ApprovalRisk.danger => 100,
  ApprovalRisk.task => switch (c.category) {
    'network' => 50,
    'delete' => 40,
    'extract' => 30,
    'write' => 20,
    _ => 10,
  },
  ApprovalRisk.read => 0,
};

/// 剥掉包装器看真命令:`FOO=1 env command timeout 5 rm …` 不能因为
/// 第一个词不认识就降成可批量的任务级。xargs 后面拼的参数看不全,
/// 保留 xargs 本身按任务级处理。
List<String> _effectiveTokens(List<String> tokens) {
  var i = 0;
  while (i < tokens.length) {
    final token = tokens[i];
    final verb = token.split('/').last;
    if (RegExp(r'^[A-Za-z_][A-Za-z0-9_]*=').hasMatch(token)) {
      i++;
    } else if (const {'env', 'command', 'builtin', 'exec', 'nohup'}.contains(verb)) {
      i++;
      while (i < tokens.length && (tokens[i].startsWith('-') || tokens[i].contains('='))) {
        i++;
      }
    } else if (verb == 'nice' || verb == 'stdbuf') {
      i++;
      while (i < tokens.length && tokens[i].startsWith('-')) {
        i += (tokens[i] == '-n' || tokens[i] == '-o' || tokens[i] == '-e' || tokens[i] == '-i') ? 2 : 1;
      }
    } else if (verb == 'timeout') {
      i++;
      while (i < tokens.length && tokens[i].startsWith('-')) {
        i++;
      }
      if (i < tokens.length) i++; // 时长
    } else {
      break;
    }
  }
  return i >= tokens.length ? tokens : tokens.sublist(i);
}

/// scope 取目的地,不取最后一个像路径的词:curl 的 URL、cp 的源文件
/// 都不是任务目录。相对路径拼上 cwd 再归一。
String? _destinationScope(String verb, List<String> tokens, List<String> paths, String? cwd) {
  String? afterFlag(List<String> flags) {
    for (var i = 1; i < tokens.length - 1; i++) {
      if (flags.contains(tokens[i])) return tokens[i + 1];
    }
    return null;
  }

  String? join(String? path, {bool file = false}) {
    if (path == null) return null;
    final joined = !path.startsWith('/') && !path.startsWith('~/') && cwd != null ? '$cwd/$path' : path;
    return _scopeOf(joined, file: file);
  }

  final flagged = switch (verb) {
    'unzip' => afterFlag(const ['-d']),
    'tar' || '7z' || '7za' => afterFlag(const ['-C', '-o']),
    'curl' => afterFlag(const ['-o', '--output']),
    'wget' => afterFlag(const ['-O', '--output-document']),
    'npm' || 'pnpm' || 'yarn' || 'bun' => afterFlag(const ['--prefix']),
    _ => null,
  };
  if (flagged != null) return join(flagged, file: verb == 'curl' || verb == 'wget');
  // 解压没给目的地就是解到当前目录,不是压缩包所在目录。
  if (const {'unzip', 'tar', '7z', '7za'}.contains(verb)) return cwd;
  if (const {'cp', 'mv', 'install', 'ln', 'rename'}.contains(verb)) {
    return join(paths.lastOrNull);
  }
  if (verb == 'mkdir' || verb == 'touch' || verb == 'tee') return join(paths.lastOrNull, file: verb != 'mkdir');
  // 其余取第一个绝对路径所在的目录(读/删/解压的源),没有就用 cwd。
  final absolute = paths.where((t) => t.startsWith('/') || t.startsWith('~/')).firstOrNull;
  return absolute == null ? null : join(absolute, file: true);
}

/// 参数级白名单:选项必须逐个在允许集合里,短选项按组合/粘连规则拆
/// (`-ro<file>` 里的 o 也算),未知选项返回 false 由调用方弹卡。
/// [valueShort]/[valueLong] 是带值的选项,值粘连或占下一个 token。
bool _optionsAllowed(
  List<String> tokens, {
  Set<String> short = const {},
  Set<String> long = const {},
  Set<String> valueShort = const {},
  Set<String> valueLong = const {},
}) {
  for (var i = 1; i < tokens.length; i++) {
    final token = tokens[i];
    if (token == '--') return true;
    if (token.startsWith('--')) {
      final eq = token.indexOf('=');
      final name = eq < 0 ? token.substring(2) : token.substring(2, eq);
      if (long.contains(name)) continue;
      if (valueLong.contains(name)) {
        if (eq < 0) i++;
        continue;
      }
      return false;
    }
    if (token.startsWith('-') && token.length > 1 && !RegExp(r'^-\d').hasMatch(token)) {
      final chars = token.substring(1).split('');
      for (var j = 0; j < chars.length; j++) {
        if (valueShort.contains(chars[j])) {
          if (j == chars.length - 1) i++;
          break;
        }
        if (!short.contains(chars[j])) return false;
      }
    }
  }
  return true;
}

/// 只读命令碰的路径也要在自动放行范围内;相对路径拼 cwd 再判。
bool _readPathsAllowed(List<String> paths, String? cwd) => paths.every((path) {
  final joined = !path.startsWith('/') && !path.startsWith('~/') && cwd != null ? '$cwd/$path' : path;
  return _isAutoReadPath(joined);
});

/// sed 简单只读形态:选项只有 -n/-E/-r/--quiet/--silent/--regexp-extended,
/// 脚本每段是 [地址]p、[地址]d 或 s<分隔符>…<分隔符>…<分隔符>[gp0-9IiMm]*。
/// -i/-e/-f、e/w 命令与修饰符、解析不了的脚本一律不只读。
bool _sedReadOnly(List<String> tokens) {
  var i = 1;
  while (i < tokens.length && tokens[i].startsWith('-') && tokens[i] != '-') {
    if (!const {'-n', '-E', '-r', '--quiet', '--silent', '--regexp-extended', '-s', '--separate'}.contains(tokens[i]) &&
        !RegExp(r'^-[nErs]+$').hasMatch(tokens[i])) {
      return false;
    }
    i++;
  }
  if (i >= tokens.length) return false;
  final script = tokens[i];
  for (final part in script.split(';')) {
    final s = part.trim();
    if (s.isEmpty) continue;
    // 地址:行号、$、/正则/、起止范围,可带 !。
    final addr = RegExp(r'^(\d+|\$|/([^/\\]|\\.)*/)(,(\d+|\$|/([^/\\]|\\.)*/))?!?');
    final rest = s.substring(addr.firstMatch(s)?.end ?? 0).trim();
    if (rest == 'p' || rest == 'd') continue;
    final sub = RegExp(r'^s([^A-Za-z0-9\s\\])').firstMatch(rest);
    if (sub == null) return false;
    final delim = RegExp.escape(sub.group(1)!);
    if (!RegExp('^s$delim([^$delim\\\\]|\\\\.)*$delim([^$delim\\\\]|\\\\.)*$delim[gp0-9IiMm]*\$').hasMatch(rest)) {
      return false;
    }
  }
  return true;
}

ApprovalClass _classifySegment(String segment, List<String> tokens, String verb, String? cwd) {
  final lower = segment.toLowerCase();
  final paths = [
    for (final t in tokens.skip(1))
      if (_looksPath(t) && !t.contains('://')) t,
  ];
  // 重定向写文件(2>file 也算;2>&1、>/dev/null 不算)。
  final redirect = RegExp(r'(?:^|\s)(?:[0-9]*)>>?\s*([^\s;|&]+)').firstMatch(segment);
  final redirectTarget = redirect?.group(1);
  final writesRedirect = redirectTarget != null && redirectTarget != '/dev/null' && !redirectTarget.startsWith('&');
  final scope =
      _destinationScope(verb, tokens, paths, cwd) ??
      (writesRedirect ? _scopeOf(redirectTarget, file: true) : null) ??
      cwd;

  ApprovalClass danger(String summary) =>
      ApprovalClass(risk: ApprovalRisk.danger, category: 'danger', summary: summary, scope: scope);
  ApprovalClass task(String category, String summary) =>
      ApprovalClass(risk: ApprovalRisk.task, category: category, summary: summary, scope: scope);
  ApprovalClass read(String summary) => writesRedirect
      ? ApprovalClass(
          risk: ApprovalRisk.task,
          category: 'write',
          summary: '写入 ${_base(redirectTarget)}',
          scope: _scopeOf(redirectTarget, file: true) ?? scope,
        )
      : ApprovalClass(risk: ApprovalRisk.read, category: 'read', summary: summary, scope: scope);

  // 联网外发与管道执行:永远弹。
  if (RegExp(r'\|\s*(sh|bash|zsh)\b').hasMatch(lower)) return danger('下载并直接执行脚本');
  if (_dangerVerbs.contains(verb)) return danger('危险操作:$verb');
  if ((verb == 'curl' || verb == 'wget') &&
      RegExp(r'(^|\s)(-d|--data|--data-binary|--data-raw|-F|--form|-T|--upload-file|--json)(\s|=|$)')
          .hasMatch(segment)) {
    return danger('联网发送数据');
  }
  if (verb == 'rsync' && segment.contains('@')) return danger('联网发送文件');
  if (paths.any(_isDangerPath) || (redirectTarget != null && _isDangerPath(redirectTarget))) {
    return danger('碰系统或凭据文件');
  }
  if (const {'eval', 'source', '.', 'xargs'}.contains(verb)) return task('other', '运行 $verb');
  if (const {'bash', 'sh', 'zsh'}.contains(verb)) {
    // 内层命令能看清就按内层判,看不清按任务级弹,不当只读。
    final inner = tokens.length > 2 && tokens[1] == '-c' ? tokens[2] : null;
    return inner == null ? task('other', '运行脚本') : classifyCommand(inner);
  }
  if (RegExp(r'>\s*/dev/(?!null)').hasMatch(segment)) return danger('写设备文件');

  if (verb == 'rm' || verb == 'rmdir' || verb == 'shred') {
    final targets = tokens.skip(1).where((t) => !t.startsWith('-')).toList();
    final system = targets.any(
      (t) =>
          t == '/' ||
          t == '~' ||
          t == r'$HOME' ||
          t == '/*' ||
          RegExp(r'^/(etc|usr|var|system|data|root|home|sdcard)(/?|\*|/\*)$').hasMatch(t) ||
          _isDangerPath(t),
    );
    if (system || targets.isEmpty) return danger('删除系统文件');
    return task('delete', '删除 ${_base(targets.last)}');
  }

  if (_networkVerbs.contains(verb)) return task('network', verb == 'ssh' ? '远程连接' : '联网下载');
  if (verb == 'git') {
    // 子命令本身读写混合(branch/remote),必须参数级白名单:
    // 删分支、改远端、--output 写文件、-c 注入配置都不免问。
    if (tokens.length == 2 && const {'--version', '-v'}.contains(tokens[1])) return read('查看仓库状态');
    final sub = tokens.length > 1 ? tokens[1] : '';
    final rest = tokens.length > 1 ? [sub, ...tokens.skip(2)] : tokens;
    final readOnly = switch (sub) {
      'status' => _optionsAllowed(
        rest,
        short: const {'s', 'b', 'u', 'z'},
        long: const {'short', 'branch', 'porcelain', 'ignored', 'ahead-behind', 'no-ahead-behind'},
        valueLong: const {'untracked-files', 'ignored', 'porcelain'},
      ),
      'log' || 'show' || 'diff' => _optionsAllowed(
        rest,
        short: const {'p', 'u', 's', 'z', 'w', 'b', 'M', 'C', 'n'},
        long: const {
          'stat',
          'shortstat',
          'name-only',
          'name-status',
          'oneline',
          'graph',
          'decorate',
          'all',
          'cached',
          'staged',
          'check',
          'word-diff',
          'no-ext-diff',
          'no-textconv',
        },
        valueShort: const {'n', 'U', 'G', 'S', 'L'},
        valueLong: const {'format', 'pretty', 'max-count', 'since', 'until', 'author', 'grep', 'unified'},
      ),
      'branch' =>
        _optionsAllowed(
              rest,
              short: const {'a', 'r', 'v', 'l'},
              long: const {'list', 'all', 'remotes', 'verbose', 'show-current'},
              valueLong: const {'contains', 'merged', 'no-merged', 'points-at', 'format'},
            ) &&
            // 无 --list 时位置参数是建分支名,不免问。
            (tokens.length == 2 ||
                tokens.any((t) => t == '--list' || t == '-l' || t.startsWith('--contains') || t == '--show-current')),
      'remote' =>
        tokens.length == 2 ||
            (tokens.length == 3 && const {'-v', '--verbose'}.contains(tokens[2])) ||
            (tokens.length == 4 && tokens[2] == 'get-url'),
      'rev-parse' => _optionsAllowed(
        rest,
        short: const {'q'},
        long: const {
          'show-toplevel',
          'git-dir',
          'git-common-dir',
          'is-inside-work-tree',
          'abbrev-ref',
          'short',
          'verify',
          'symbolic-full-name',
        },
        valueLong: const {'short'},
      ),
      _ => false,
    };
    if (readOnly) return _readPathsAllowed(paths, cwd) ? read('查看仓库状态') : task('read', '查看仓库状态');
    if (const {'clone', 'fetch', 'pull', 'push', 'ls-remote'}.contains(sub)) return task('network', '联网同步仓库');
    return task('write', '改仓库');
  }
  if (const {'npm', 'pnpm', 'yarn', 'bun', 'pip', 'pip3'}.contains(verb)) {
    final sub = tokens.length > 1 ? tokens[1] : '';
    if (const {'install', 'add', 'i', 'ci', 'update', 'upgrade'}.contains(sub)) return task('network', '联网装依赖');
    if (const {'--version', '-v'}.contains(sub) && tokens.length == 2) return read('查看依赖');
    if (const {'list', 'ls', 'show'}.contains(sub) &&
        _optionsAllowed(
          [sub, ...tokens.skip(2)],
          short: const {'g', 'l'},
          long: const {'global', 'json', 'long', 'all', 'depth'},
          valueLong: const {'depth', 'prefix'},
        )) {
      return read('查看依赖');
    }
    return task('other', '运行 $verb $sub');
  }
  if (verb == 'unzip') {
    // -l/-v/-t 只看目录;带 -d/-o/-p 等写/输出选项不算只读。
    final listing = tokens.any((t) => RegExp(r'^-[a-zA-Z]*[lvt]').hasMatch(t));
    final clean = _optionsAllowed(
      tokens,
      short: const {'l', 'v', 't', 'q', 'n', 'j', 'a', 'u', 'o'},
      valueShort: const {'d', 'P', 'x'},
    );
    if (listing && clean && !tokens.any((t) => RegExp(r'^-[a-zA-Z]*[odp]').hasMatch(t))) {
      return _readPathsAllowed(paths, cwd) ? read('查看压缩包目录') : task('read', '查看压缩包目录');
    }
    return task('extract', '解压 ${_base(paths.firstOrNull)}');
  }
  if (verb == 'tar') {
    // 模式字母定性之外还要挡执行类选项:--to-command、
    // --checkpoint-action=exec、-I/--use-compress-program。
    final flags = tokens.length > 1 ? tokens[1].replaceFirst('-', '') : '';
    final clean = _optionsAllowed(
      tokens,
      short: const {'t', 'x', 'c', 'z', 'j', 'J', 'v', 'p', 'k', 'm', 'O'},
      valueShort: const {'f', 'C'},
      long: const {'list', 'extract', 'create', 'gzip', 'bzip2', 'xz', 'verbose', 'to-stdout'},
      valueLong: const {'file', 'directory', 'strip-components'},
    );
    if (!clean) return task('other', '运行 tar');
    if (flags.contains('t')) {
      return _readPathsAllowed(paths, cwd) ? read('查看压缩包目录') : task('read', '查看压缩包目录');
    }
    if (flags.contains('x')) return task('extract', '解压 ${_base(paths.firstOrNull)}');
    return task('write', '打包文件');
  }
  if (verb == '7z' || verb == '7za') {
    final sub = tokens.length > 1 ? tokens[1] : '';
    final clean = _optionsAllowed(tokens, short: const {'r', 'y', 's'}, valueShort: const {'o', 'p', 'x', 'i'});
    if (!clean) return task('other', '运行 $verb');
    if (sub == 'l' || sub == 't') {
      return _readPathsAllowed(paths, cwd) ? read('查看压缩包目录') : task('read', '查看压缩包目录');
    }
    if (sub == 'x' || sub == 'e') return task('extract', '解压 ${_base(paths.firstOrNull)}');
    return task('write', '压缩文件');
  }
  if (verb == 'find') {
    // 谓词白名单:-delete/-exec/-fprintf 等写/执行谓词不在表里,弹卡。
    const predicates = {
      '-maxdepth',
      '-mindepth',
      '-name',
      '-iname',
      '-path',
      '-ipath',
      '-type',
      '-size',
      '-mtime',
      '-mmin',
      '-atime',
      '-ctime',
      '-newer',
      '-empty',
      '-readable',
      '-writable',
      '-executable',
      '-prune',
      '-print',
      '-print0',
      '-ls',
      '-o',
      '-a',
      '-not',
      '-regex',
      '-iregex',
      '-perm',
      '-user',
      '-group',
      '-uid',
      '-gid',
      '-links',
      '-samefile',
      '-inum',
      '-depth',
      '-follow',
      '-xdev',
      '-mount',
      '-daystart',
      '-regextype',
      '-true',
      '-false',
    };
    final unknown = tokens.skip(1).any((t) => t.startsWith('-') && t.length > 1 && !predicates.contains(t));
    if (unknown) return task('delete', '批量处理文件');
    return _readPathsAllowed(paths, cwd) ? read('查找文件') : task('read', '查找文件');
  }
  if (verb == 'sed') {
    // 只放行可解析的简单只读脚本(p/d/s/// 且无 e/w);其余弹卡。
    if (_sedReadOnly(tokens) && _readPathsAllowed(paths, cwd)) return read('读取文件');
    return task('write', '修改文件');
  }
  if (verb.startsWith('python') || verb == 'node' || verb == 'deno' || verb == 'bun') {
    return _classifyScript(tokens, scope, cwd);
  }
  if (_writeVerbs.contains(verb)) return task('write', '写入 ${_base(paths.lastOrNull)}');
  if (_readVerbs.contains(verb)) {
    // 参数级白名单:每个只读命令声明允许的选项,未知选项弹卡。
    // sort -o<file>/-ro/--compress-program、grep --pre、file -C、
    // date -s、jq 读环境/文件都不在表里。
    final allowed = switch (verb) {
      'sort' => _optionsAllowed(
        tokens,
        short: const {'r', 'n', 'u', 'f', 'b', 'd', 'g', 'h', 'M', 'V', 'c', 'm', 's', 'z'},
        valueShort: const {'k', 't', 'S'},
        long: const {
          'reverse',
          'numeric-sort',
          'unique',
          'ignore-case',
          'stable',
          'general-numeric-sort',
          'human-numeric-sort',
          'month-sort',
          'version-sort',
          'check',
          'merge',
          'zero-terminated',
        },
        valueLong: const {'key', 'field-separator', 'buffer-size'},
      ),
      'tree' => _optionsAllowed(
        tokens,
        short: const {'a', 'd', 'f', 'i', 'p', 's', 'h', 'u', 'g', 'D', 'F', 'n', 'C', 'x'},
        valueShort: const {'L', 'P', 'I'},
        long: const {'dirsfirst', 'noreport'},
      ),
      'grep' || 'rg' => _optionsAllowed(
        tokens,
        short: const {
          'r',
          'R',
          'n',
          'i',
          'v',
          'l',
          'L',
          'c',
          'o',
          'w',
          'x',
          'E',
          'F',
          'G',
          'P',
          'q',
          's',
          'h',
          'H',
          'a',
          'I',
          'z',
          'U',
          'b',
          'T',
        },
        valueShort: const {'e', 'f', 'm', 'A', 'B', 'C', 'd', 'g', 't', 'T'},
        long: const {
          'recursive',
          'line-number',
          'ignore-case',
          'invert-match',
          'files-with-matches',
          'count',
          'only-matching',
          'word-regexp',
          'fixed-strings',
          'extended-regexp',
          'hidden',
          'no-ignore',
          'follow',
          'files',
          'json',
          'with-filename',
          'no-filename',
        },
        valueLong: const {
          'regexp',
          'file',
          'max-count',
          'after-context',
          'before-context',
          'context',
          'glob',
          'type',
          'max-depth',
        },
      ),
      'date' => _optionsAllowed(
        tokens,
        short: const {'u', 'R', 'I'},
        long: const {'utc', 'rfc-email', 'iso-8601'},
        valueShort: const {'d', 'r'},
        valueLong: const {'date', 'reference'},
      ),
      'file' => _optionsAllowed(
        tokens,
        short: const {'b', 'i', 'L', 'z', 'k', 'r', 's', 'N', 'p'},
        long: const {'brief', 'mime', 'dereference', 'uncompress'},
        valueShort: const {'m', 'F'},
        valueLong: const {'magic-file', 'separator'},
      ),
      'jq' =>
        !segment.contains('env') &&
            !segment.contains(r'$ENV') &&
            _optionsAllowed(
              tokens,
              short: const {'r', 'c', 'n', 's', 'e', 'j', 'a', 'S', 'R'},
              valueShort: const {'f', 'L'},
              long: const {
                'raw-output',
                'compact-output',
                'null-input',
                'slurp',
                'exit-status',
                'join-output',
                'ascii-output',
                'sort-keys',
                'raw-input',
              },
              valueLong: const {'from-file', 'library-path', 'indent', 'arg', 'argjson'},
            ),
      'uniq' =>
        tokens.skip(1).where((t) => !t.startsWith('-')).length <= 1 &&
            _optionsAllowed(
              tokens,
              short: const {'c', 'd', 'u', 'i', 'z'},
              valueShort: const {'f', 's', 'w'},
              long: const {'count', 'repeated', 'unique', 'ignore-case'},
              valueLong: const {'skip-fields', 'skip-chars', 'check-chars'},
            ),
      'ls' => _optionsAllowed(
        tokens,
        short: const {
          'a',
          'A',
          'l',
          'h',
          'R',
          'r',
          't',
          'S',
          '1',
          'F',
          'd',
          'i',
          's',
          'k',
          'n',
          'o',
          'g',
          'G',
          'Q',
          'U',
          'v',
          'X',
          'Z',
        },
        long: const {'all', 'almost-all', 'recursive', 'reverse', 'human-readable', 'directory', 'inode', 'size'},
        valueLong: const {'color', 'sort', 'time', 'format'},
      ),
      'cat' => _optionsAllowed(
        tokens,
        short: const {'n', 'b', 's', 'v', 'E', 'T', 'A', 'e', 't', 'u'},
        long: const {'number', 'squeeze-blank', 'show-ends', 'show-tabs'},
      ),
      'head' || 'tail' => _optionsAllowed(
        tokens,
        short: const {'q', 'v', 'z', 'f', 'F'},
        valueShort: const {'n', 'c'},
        long: const {'quiet', 'verbose', 'zero-terminated', 'follow'},
        valueLong: const {'lines', 'bytes', 'pid', 'sleep-interval'},
      ),
      'wc' => _optionsAllowed(
        tokens,
        short: const {'l', 'w', 'c', 'm', 'L'},
        long: const {'lines', 'words', 'bytes', 'chars', 'max-line-length'},
      ),
      'du' => _optionsAllowed(
        tokens,
        short: const {'a', 'h', 's', 'k', 'm', 'c', 'L', 'P', 'x', 'b', 'B'},
        valueShort: const {'d'},
        long: const {'all', 'human-readable', 'summarize', 'total', 'dereference', 'one-file-system'},
        valueLong: const {'max-depth', 'exclude'},
      ),
      'df' => _optionsAllowed(
        tokens,
        short: const {'h', 'k', 'm', 'a', 'T', 'i', 'P', 'l'},
        long: const {'human-readable', 'all', 'print-type', 'inodes', 'local'},
        valueShort: const {'B', 't', 'x'},
        valueLong: const {'block-size', 'type', 'exclude-type'},
      ),
      'stat' => _optionsAllowed(
        tokens,
        short: const {'L', 'f', 't'},
        valueShort: const {'c'},
        long: const {'dereference', 'file-system', 'terse'},
        valueLong: const {'format', 'printf'},
      ),
      'cut' => _optionsAllowed(
        tokens,
        short: const {'s', 'z', 'n'},
        valueShort: const {'b', 'c', 'f', 'd', 'D'},
        long: const {'only-delimited', 'zero-terminated'},
        valueLong: const {'bytes', 'characters', 'fields', 'delimiter', 'output-delimiter'},
      ),
      'tr' => _optionsAllowed(
        tokens,
        short: const {'c', 'C', 'd', 's', 't'},
        long: const {'complement', 'delete', 'squeeze-repeats', 'truncate-set1'},
      ),
      'diff' || 'cmp' => _optionsAllowed(
        tokens,
        short: const {'u', 'r', 'q', 'i', 'w', 'b', 'B', 's', 'l', 'y', 'c', 'e', 'n', 'a', 'N', 'p'},
        valueShort: const {'U', 'C', 'x', 'X'},
        long: const {
          'unified',
          'recursive',
          'brief',
          'ignore-case',
          'ignore-all-space',
          'report-identical-files',
          'side-by-side',
          'text',
          'new-file',
        },
        valueLong: const {'unified', 'context', 'exclude', 'exclude-from', 'label'},
      ),
      'md5sum' || 'sha256sum' => _optionsAllowed(
        tokens,
        short: const {'b', 't', 'c', 'w', 'z', 'q', 's'},
        long: const {'binary', 'text', 'check', 'warn', 'zero', 'quiet', 'status', 'tag'},
      ),
      'readlink' || 'realpath' => _optionsAllowed(
        tokens,
        short: const {'f', 'e', 'm', 'n', 'q', 's', 'v', 'z', 'P', 'L'},
        long: const {
          'canonicalize',
          'canonicalize-existing',
          'canonicalize-missing',
          'no-newline',
          'quiet',
          'silent',
          'verbose',
          'zero',
        },
        valueLong: const {'relative-to', 'relative-base'},
      ),
      'basename' || 'dirname' => _optionsAllowed(
        tokens,
        short: const {'a', 'z'},
        valueShort: const {'s'},
        long: const {'multiple', 'zero'},
        valueLong: const {'suffix'},
      ),
      'which' || 'type' => _optionsAllowed(
        tokens,
        short: const {'a', 's', 'p', 'P', 't'},
        long: const {'all', 'skip-alias', 'skip-functions'},
      ),
      'echo' => _optionsAllowed(tokens, short: const {'n', 'e', 'E'}),
      'printf' || 'pwd' || 'whoami' || 'true' || 'test' || '[' => true,
      _ => _optionsAllowed(tokens),
    };
    if (!allowed) return task('other', '运行 $verb');
    if (!_readPathsAllowed(paths, cwd)) return task('read', _readSummary(verb));
    return read(_readSummary(verb));
  }
  if (writesRedirect) return task('write', '写入 ${_base(redirectTarget)}');
  // 不认识的命令:弹一次,可按任务批量授权(装插件的脚本步骤靠这个合并)。
  return task('other', '运行 $verb');
}

ApprovalClass _classifyScript(List<String> tokens, String? scope, String? cwd) {
  // 解释器执行任意代码:关键词证明不了只读,内联与脚本文件一律弹卡,
  // 且不进批量授权(other 类)。只有看版本/帮助免问。
  if (tokens.length == 2 && const {'--version', '-V', '-v', '--help', '-h'}.contains(tokens[1])) {
    return ApprovalClass(risk: ApprovalRisk.read, category: 'read', summary: '查看信息', scope: scope ?? cwd);
  }
  return ApprovalClass(risk: ApprovalRisk.task, category: 'other', summary: '运行脚本', scope: scope ?? cwd);
}

String _readSummary(String verb) => switch (verb) {
  'ls' || 'tree' => '查看目录',
  'grep' || 'rg' => '搜索内容',
  'cat' || 'head' || 'tail' => '读取文件',
  _ => '查看信息',
};

bool _looksPath(String token) =>
    token.startsWith('/') ||
    token.startsWith('~/') ||
    token.startsWith('./') ||
    token.startsWith('../') ||
    token.contains('/');

List<String> _segments(String command) {
  final parts = <String>[];
  final buf = StringBuffer();
  String? quote;
  for (var i = 0; i < command.length; i++) {
    final ch = command[i];
    if (quote != null) {
      buf.write(ch);
      if (ch == quote && (i == 0 || command[i - 1] != r'\')) quote = null;
      continue;
    }
    if (ch == "'" || ch == '"') {
      quote = ch;
      buf.write(ch);
      continue;
    }
    if (ch == '\n' || ch == ';') {
      parts.add(buf.toString());
      buf.clear();
      continue;
    }
    if ((ch == '&' || ch == '|') && i + 1 < command.length && command[i + 1] == ch) {
      parts.add(buf.toString());
      buf.clear();
      i++;
      continue;
    }
    if (ch == '|') {
      parts.add(buf.toString());
      buf.clear();
      continue;
    }
    // 单个 & 是后台运行:`ls & rm …` 后半截不能躲在只读段里。
    // >&、&> 是重定向,不分段。
    if (ch == '&' &&
        (i == 0 || (command[i - 1] != '>' && command[i - 1] != '<')) &&
        (i + 1 >= command.length || command[i + 1] != '>')) {
      parts.add(buf.toString());
      buf.clear();
      continue;
    }
    buf.write(ch);
  }
  parts.add(buf.toString());
  return parts.map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
}

List<String> _tokens(String segment) {
  final tokens = <String>[];
  final buf = StringBuffer();
  String? quote;
  void flush() {
    if (buf.isNotEmpty) tokens.add(buf.toString());
    buf.clear();
  }

  for (var i = 0; i < segment.length; i++) {
    final ch = segment[i];
    if (quote != null) {
      if (ch == quote && (i == 0 || segment[i - 1] != r'\')) {
        quote = null;
      } else {
        buf.write(ch);
      }
      continue;
    }
    if (ch == "'" || ch == '"') {
      quote = ch;
    } else if (ch == ' ' || ch == '\t') {
      flush();
    } else {
      buf.write(ch);
    }
  }
  flush();
  return tokens;
}

/// 本任务批量授权存档:同会话 + 同目录子树(或同类)当天免问。
class ApprovalTaskGrant {
  const ApprovalTaskGrant({required this.sessionId, required this.category, required this.expiresAt, this.scope});

  final String sessionId;
  final String category;
  final String? scope;
  final DateTime expiresAt;

  bool get active => expiresAt.isAfter(DateTime.now());

  bool covers(String session, ApprovalClass cls) {
    if (!active || session != sessionId || !cls.grantable) return false;
    final granted = scope, target = cls.scope;
    if (granted == null || target == null) return false;
    // 只覆盖授权目录本身和子目录,父目录不算(写插件目录外不免问)。
    if (target != granted && !target.startsWith('$granted/')) return false;
    // 只覆盖同一类别,不交叉:批解压不带写文件,批写文件不带解压。
    return category == cls.category;
  }

  Map<String, Object?> toJson() => {
    'sessionId': sessionId,
    'category': category,
    'scope': scope,
    'expiresAt': expiresAt.millisecondsSinceEpoch,
  };

  static ApprovalTaskGrant? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final session = json['sessionId'], category = json['category'], expires = json['expiresAt'];
    if (session is! String || category is! String || expires is! int) return null;
    final scope = json['scope'];
    return ApprovalTaskGrant(
      sessionId: session,
      category: category,
      scope: scope is String ? scope : null,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expires),
    );
  }
}

class ApprovalGrants extends ChangeNotifier {
  ApprovalGrants._();
  static final instance = ApprovalGrants._();
  static const _prefsKey = 'approval_task_grants_v1';

  List<ApprovalTaskGrant> _grants = const [];
  Future<void>? _loading;

  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      _grants = [
        for (final entry in decoded)
          if (ApprovalTaskGrant.fromJson(entry) case final grant? when grant.active) grant,
      ];
    } catch (_) {
      // 存档坏了就当没有授权,逐次弹,不放行。
    }
    notifyListeners();
  }

  bool isGranted(String sessionId, ApprovalClass cls) => cls.autoAllow || _grants.any((g) => g.covers(sessionId, cls));

  /// 当前生效的批量授权(权限页查看/撤销用)。
  List<ApprovalTaskGrant> get activeGrants => [
    for (final g in _grants)
      if (g.active) g,
  ];

  /// 批量授权:一小时内,同会话同目录的同类步骤免问。危险级不收。
  void grant(String sessionId, ApprovalClass cls) {
    if (!cls.grantable) return;
    final endOfDay = DateTime.now().add(const Duration(hours: 1));
    _grants = [
      for (final g in _grants)
        if (g.active && !(g.sessionId == sessionId && g.scope == cls.scope && g.category == cls.category)) g,
      ApprovalTaskGrant(sessionId: sessionId, category: cls.category, scope: cls.scope, expiresAt: endOfDay),
    ];
    notifyListeners();
    unawaited(_save());
  }

  void revoke(ApprovalTaskGrant grant) {
    _grants = [
      for (final g in _grants)
        if (!(g.sessionId == grant.sessionId && g.scope == grant.scope && g.category == grant.category)) g,
    ];
    notifyListeners();
    unawaited(_save());
  }

  void revokeAll() {
    _grants = const [];
    notifyListeners();
    unawaited(_save());
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode([
          for (final g in _grants)
            if (g.active) g.toJson(),
        ]),
      );
    } catch (_) {}
  }
}
