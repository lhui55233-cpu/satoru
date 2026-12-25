import 'package:dsh_app/state/git_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fromJson 与 summary 计数', () {
    final git = GitStatus.fromJson({
      'isRepo': true,
      'branch': 'main',
      'ahead': 2,
      'behind': 0,
      'counts': {'modified': 3, 'added': 1, 'deleted': 0, 'renamed': 0, 'untracked': 2, 'conflicted': 0},
      'total': 6,
      'files': [
        {'status': ' M', 'category': 'modified', 'path': 'a.dart'},
        {'status': '??', 'category': 'untracked', 'path': 'notes.md'},
      ],
      'truncated': false,
    });
    expect(git.branch, 'main');
    expect(git.summary, '改动 3 · 新增 1 · 未跟踪 2');
    expect(git.files.last.label, '未跟踪');
    expect(git.clean, isFalse);
  });

  test('不是仓库与干净', () {
    expect(GitStatus.fromJson({'isRepo': false}).summary, '不是 Git 仓库');
    final clean = GitStatus.fromJson({'isRepo': true, 'branch': 'main', 'total': 0, 'counts': {}, 'files': []});
    expect(clean.clean, isTrue);
    expect(clean.summary, '工作区干净');
  });
}
