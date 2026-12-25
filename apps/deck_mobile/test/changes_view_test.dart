import 'package:deck_mobile/src/changes_view.dart';
import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses unified diff line numbers', () {
    final lines = parseUnifiedDiff('''
diff --git a/a.txt b/a.txt
--- a/a.txt
+++ b/a.txt
@@ -2,2 +2,2 @@
 old
-gone
+new
''');

    final deletion = lines.firstWhere(
      (line) => line.kind == DiffLineKind.deletion,
    );
    final addition = lines.firstWhere(
      (line) => line.kind == DiffLineKind.addition,
    );
    expect(deletion.oldLine, 3);
    expect(deletion.newLine, isNull);
    expect(addition.oldLine, isNull);
    expect(addition.newLine, 3);
  });

  RemoteGitChange change(String path, {String repo = '', String branch = ''}) =>
      RemoteGitChange.fromJson({
        'status': 'M',
        'path': path,
        'repo': repo,
        'branch': branch,
      });

  test('groups changes by repository and by folder inside it', () {
    final groups = groupChangesByRepo([
      change('air/src/a.dart', repo: 'air', branch: 'main'),
      change('air-infra/main.tf', repo: 'air-infra', branch: 'dev'),
      change('air/docs/', repo: 'air', branch: 'main'),
      change('air/src/b.dart', repo: 'air', branch: 'main'),
    ]);
    expect(groups.map((group) => group.repo), ['air', 'air-infra']);
    expect(groups.first.count, 3);
    expect(groups.first.folders.keys, ['', 'src']);
    expect(groups.last.branch, 'dev');
  });

  test('keeps one group for a project that is a repository', () {
    final groups = groupChangesByRepo([change('lib/a.dart'), change('b.md')]);
    expect(groups.single.repo, '');
    expect(groups.single.folders.keys, ['', 'lib']);
  });

  testWidgets('shows the repository, its branch and opens a file', (
    tester,
  ) async {
    RemoteGitChange? opened;
    final file = change('api/src/a.dart', repo: 'api', branch: 'dev');
    Widget card({required bool collapsed}) => MaterialApp(
      home: Scaffold(
        body: ChangesRepoCard(
          group: groupChangesByRepo([file]).single,
          collapsed: collapsed,
          onToggle: () {},
          onOpen: (value) => opened = value,
        ),
      ),
    );
    await tester.pumpWidget(card(collapsed: false));
    expect(find.text('api'), findsOneWidget);
    expect(find.text('dev'), findsOneWidget);
    expect(find.text('src'), findsOneWidget);
    await tester.tap(find.text('a.dart'));
    expect(opened, file);

    await tester.pumpWidget(card(collapsed: true));
    expect(find.text('a.dart'), findsNothing);
  });
}
