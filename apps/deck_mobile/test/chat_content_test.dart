import 'dart:convert';

import 'package:deck_mobile/src/app_state.dart';
import 'package:deck_mobile/src/chat_view.dart';
import 'package:deck_mobile/src/files_view.dart';
import 'package:deck_mobile/src/message_content.dart';
import 'package:deck_mobile/src/native_content.dart';
import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final calls = <MethodCall>[];
  String? clipboard;
  setUp(() {
    calls.clear();
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeContent.channel, (call) async {
          calls.add(call);
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeContent.channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets(
    'tapping rendered Markdown and plain web links opens the full URL',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ChatMarkdown(
              data:
                  '[Open report](https://example.test/report?q=one#page=2)\n\nhttps://example.test/plain',
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open report', findRichText: true));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'openUrl');
      expect(calls.single.arguments, {
        'url': 'https://example.test/report?q=one#page=2',
      });
      await tester.tap(
        find.text('https://example.test/plain', findRichText: true),
      );
      await tester.pumpAndSettle();
      expect(calls.last.arguments, {'url': 'https://example.test/plain'});
    },
  );

  testWidgets('message and code copy buttons copy the appropriate contents', (
    tester,
  ) async {
    const markdown = '**Hello**\n\nSecond paragraph\n\n```sh\necho hello\n```';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ChatRecordView(
              record: ChatRecord({
                'id': 'a',
                'kind': 'bubble',
                'cls': 'assistant',
                'text': markdown,
              }),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(SelectionArea), findsOneWidget);
    await tester.tap(find.byTooltip('Copy message'));
    await tester.pump();
    expect(clipboard, contains('Hello'));
    expect(clipboard, contains('Second paragraph'));
    expect(clipboard, isNot(contains('**')));
    await tester.tap(find.byTooltip('Copy code'));
    await tester.pump();
    expect(clipboard?.trim(), 'echo hello');
    await tester.tap(find.byTooltip('Message options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy Markdown'));
    await tester.pumpAndSettle();
    expect(clipboard, markdown);
  });

  testWidgets(
    'PDF card fetches from the original project and opens the native viewer',
    (tester) async {
      final client = _FilesClient();
      final source = _source(client);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatRecordView(
              record: ChatRecord({
                'id': 'a',
                'kind': 'bubble',
                'cls': 'assistant',
                'text': '[My report](/Users/me/project/docs/report.pdf)',
              }),
              fileSource: source,
            ),
          ),
        ),
      );
      expect(find.byType(ChatFileCard), findsOneWidget);
      await tester.tap(find.byType(ChatFileCard));
      await tester.pumpAndSettle();
      expect(client.reads, ['project-1:docs/report.pdf']);
      expect(find.byType(FileViewerScreen), findsOneWidget);
      expect(calls.single.method, 'previewPdf');
      expect((calls.single.arguments as Map)['name'], 'report.pdf');
      expect(
        (calls.single.arguments as Map)['bytes'],
        Uint8List.fromList(utf8.encode('%PDF-1.7\n%%EOF')),
      );
    },
  );

  testWidgets(
    'local Markdown images load through Desktop and open a zoomable preview',
    (tester) async {
      final client = _FilesClient();
      final source = _source(client);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatMarkdown(
              data: '![Picture](images/pixel.png)',
              source: source,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(client.reads, ['project-1:images/pixel.png']);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.byType(ChatImage));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(client.reads, hasLength(1));
    },
  );

  testWidgets('a missing file shows a retryable error', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: FileViewerScreen(
          entry: const RemoteFileEntry(
            name: 'missing.pdf',
            path: 'missing.pdf',
            isDirectory: false,
          ),
          readContent: (_) async {
            attempts += 1;
            throw StateError('File not found');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Could not open file'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(calls, isEmpty);
  });

  test('invalid PDF bytes do not reach the native previewer', () async {
    await expectLater(
      NativeContent.previewPdf('not.pdf', Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
    expect(calls, isEmpty);
  });

  test(
    'reopening a PDF fetches the updated file, retaining an offline copy',
    () async {
      final client = _FilesClient();
      final source = _source(client);
      await source.readFresh('report.pdf');
      await source.readFresh('report.pdf');
      expect(client.reads, hasLength(2));
      client.connected = false;
      expect(
        (await source.readFresh('report.pdf')).mediaType,
        'application/pdf',
      );
      expect(client.reads, hasLength(2));
    },
  );

  testWidgets(
    'older Desktop PDF responses show an update hint instead of raw PDF text',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: FileViewerScreen(
            entry: const RemoteFileEntry(
              name: 'old.pdf',
              path: 'old.pdf',
              isDirectory: false,
            ),
            readContent: (_) async =>
                const RemoteFileContent(content: '%PDF-1.7 raw bytes'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Update and restart Helmdeck Desktop'),
        findsOneWidget,
      );
      expect(find.text('%PDF-1.7 raw bytes'), findsNothing);
      expect(calls, isEmpty);
    },
  );

  testWidgets('movie cards fetch exact bytes and reopen in the native player', (
    tester,
  ) async {
    final client = _FilesClient();
    final source = _source(client);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatRecordView(
            record: ChatRecord({
              'id': 'movie',
              'kind': 'bubble',
              'cls': 'assistant',
              'text': '[Exercise](output/snatch_front_nude_phone.mp4)',
            }),
            fileSource: source,
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.play_circle_outline), findsOneWidget);
    await tester.tap(find.byType(ChatFileCard));
    await tester.pumpAndSettle();
    expect(client.reads, ['project-1:output/snatch_front_nude_phone.mp4']);
    expect(calls.single.method, 'previewVideo');
    expect(
      (calls.single.arguments as Map)['name'],
      'snatch_front_nude_phone.mp4',
    );
    expect((calls.single.arguments as Map)['bytes'], _movieBytes);
    expect(find.text('Binary file'), findsNothing);
    await tester.tap(find.text('Play video'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ChatFileCard));
    await tester.pumpAndSettle();
    expect(client.reads, hasLength(2)); // Agent may have overwritten the video.
  });

  testWidgets('Files opens a QuickTime movie using the same native preview', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: FileViewerScreen(
          entry: const RemoteFileEntry(
            name: 'Clip.MOV',
            path: 'Clip.MOV',
            isDirectory: false,
          ),
          readContent: (_) async => RemoteFileContent(
            mediaType: 'video/quicktime',
            contentBase64: base64Encode(_movieBytes),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls.single.method, 'previewVideo');
    expect((calls.single.arguments as Map)['name'], 'Clip.MOV');
  });

  testWidgets(
    'old Desktop movie responses explain the required Desktop update',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: FileViewerScreen(
            entry: const RemoteFileEntry(
              name: 'clip.mp4',
              path: 'clip.mp4',
              isDirectory: false,
            ),
            readContent: (_) async =>
                const RemoteFileContent(binary: true, size: 270233),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Video preview is unavailable'), findsOneWidget);
      expect(
        find.textContaining('Update and restart Helmdeck Desktop'),
        findsOneWidget,
      );
      expect(find.text('Binary file'), findsNothing);
      expect(calls, isEmpty);
    },
  );

  testWidgets('oversized movies never open a native preview', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: FileViewerScreen(
          entry: const RemoteFileEntry(
            name: 'large.mp4',
            path: 'large.mp4',
            isDirectory: false,
          ),
          readContent: (_) async => const RemoteFileContent(
            mediaType: 'video/mp4',
            tooLarge: true,
            size: 8 * 1024 * 1024 + 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('File is too large'), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets('unsupported video errors stay visible and allow retry', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeContent.channel, (call) async {
          calls.add(call);
          if (calls.length == 1) {
            throw PlatformException(
              code: 'invalid_video',
              message: 'iPhone cannot play this video.',
            );
          }
          return null;
        });
    await tester.pumpWidget(
      MaterialApp(
        home: FileViewerScreen(
          entry: const RemoteFileEntry(
            name: 'clip.mp4',
            path: 'clip.mp4',
            isDirectory: false,
          ),
          readContent: (_) async => RemoteFileContent(
            mediaType: 'video/mp4',
            contentBase64: base64Encode(_movieBytes),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('iPhone cannot play this video.'), findsOneWidget);
    await tester.tap(find.text('Play video'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    expect(find.text('iPhone cannot play this video.'), findsNothing);
  });

  test('empty and oversized videos are rejected before reaching iOS', () async {
    await expectLater(
      NativeContent.previewVideo('empty.mp4', Uint8List(0)),
      throwsFormatException,
    );
    await expectLater(
      NativeContent.previewVideo('large.mp4', Uint8List(8 * 1024 * 1024 + 1)),
      throwsFormatException,
    );
    expect(calls, isEmpty);
  });
}

final _movieBytes = Uint8List.fromList([
  0,
  0,
  0,
  24,
  ...ascii.encode('ftypisom'),
  0,
  255,
  128,
]);

ChatFileSource _source(_FilesClient client) => ChatFileSource(
  computer: RemoteComputerSession(
    profile: const StoredComputer(
      name: 'Mac',
      credentials: RemoteCredentials(
        relayUrl: 'https://relay.test',
        desktopId: 'mac',
        deviceId: 'phone',
        deviceSecret: 'secret',
      ),
    ),
    client: client,
  )..connection = const RemoteConnectionState(RemoteConnectionPhase.connected),
  project: const RemoteProject(
    id: 'project-1',
    name: 'Project',
    dir: '/Users/me/project',
  ),
);

class _FilesClient extends DeckRemoteClient {
  _FilesClient() {
    connected = true;
  }
  final reads = <String>[];
  @override
  Future<RemoteFileContent> readFileContent(
    String projectId,
    String path,
  ) async {
    reads.add('$projectId:$path');
    if (path.endsWith('.mp4')) {
      return RemoteFileContent(
        mediaType: 'video/mp4',
        contentBase64: base64Encode(_movieBytes),
      );
    }
    if (path.endsWith('.pdf')) {
      return RemoteFileContent(
        mediaType: 'application/pdf',
        contentBase64: base64Encode(utf8.encode('%PDF-1.7\n%%EOF')),
      );
    }
    return const RemoteFileContent(
      mediaType: 'image/png',
      contentBase64:
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
  }
}
