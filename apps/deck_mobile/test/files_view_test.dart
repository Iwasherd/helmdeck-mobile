import 'package:deck_mobile/src/app_state.dart';
import 'package:deck_mobile/src/files_view.dart';
import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows remote images with pinch-to-zoom preview', (tester) async {
    final state = _ImagePreviewState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: FileViewerScreen(
          state: state,
          entry: const RemoteFileEntry(
            name: 'icon.png',
            path: 'assets/icon.png',
            isDirectory: false,
            size: 68,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Binary file'), findsNothing);
  });
}

class _ImagePreviewState extends DeckMobileState {
  @override
  Future<RemoteFileContent> readFile(String path) async {
    return const RemoteFileContent(
      contentBase64:
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      mediaType: 'image/png',
      size: 68,
    );
  }
}
