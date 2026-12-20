import 'package:deck_mobile/src/changes_view.dart';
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
}
