import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
  // Name and bytes of each file at the moment iOS receives it.
  final previewed = <(String, List<int>)>[];
  String? clipboard;
  setUp(() {
    calls.clear();
    previewed.clear();
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeContent.channel, (call) async {
          calls.add(call);
          if (call.method == 'previewFile') {
            final file = File((call.arguments as Map)['path'] as String);
            previewed.add((file.uri.pathSegments.last, file.readAsBytesSync()));
          }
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
    await tester.tap(find.bySemanticsLabel('Copy message'));
    await tester.pump();
    expect(clipboard, contains('Hello'));
    expect(clipboard, contains('Second paragraph'));
    expect(clipboard, isNot(contains('**')));
    await tester.tap(find.byTooltip('Copy code'));
    await tester.pump();
    expect(clipboard?.trim(), 'echo hello');
    // A long press copies the Markdown source.
    await tester.longPress(find.bySemanticsLabel('Copy message'));
    await tester.pumpAndSettle();
    expect(clipboard, markdown);
  });

  testWidgets('wraps a drafted message and scrolls other code', (tester) async {
    Future<void> show(String text) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChatMarkdown(data: text)),
      ),
    );
    final sideways = find.byWidgetPredicate(
      (widget) =>
          widget is SingleChildScrollView &&
          widget.scrollDirection == Axis.horizontal,
    );
    await show('```message\nHello Anna, beta is ready.\n```');
    expect(find.text('Hello Anna, beta is ready.'), findsOneWidget);
    expect(sideways, findsNothing);
    await show('```js\nrun()\n```');
    expect(sideways, findsOneWidget);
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
      expect(calls.map((call) => call.method), [
        'keepAwake',
        'keepAwake',
        'previewFile',
      ]);
      _expectFile(previewed.single, (
        'report.pdf',
        utf8.encode('%PDF-1.7\n%%EOF'),
      ));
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
          readContent: _unusedRead,
          download: (_, _, {onProgress, isCancelled}) async {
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
    expect(previewed, isEmpty);
  });

  test(
    'fresh reads fetch the updated file, retaining an offline copy',
    () async {
      final client = _FilesClient();
      final source = _source(client);
      await source.readFresh('pixel.png');
      await source.readFresh('pixel.png');
      expect(client.reads, hasLength(2));
      client.connected = false;
      expect((await source.readFresh('pixel.png')).mediaType, 'image/png');
      expect(client.reads, hasLength(2));
    },
  );

  testWidgets('an older Desktop explains the required update', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: FileViewerScreen(
          entry: const RemoteFileEntry(
            name: 'old.pdf',
            path: 'old.pdf',
            isDirectory: false,
          ),
          readContent: _unusedRead,
          download: (_, _, {onProgress, isCancelled}) async =>
              throw StateError('Unsupported remote method: fs.readChunk'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Update and restart Helmdeck Desktop'),
      findsOneWidget,
    );
    expect(previewed, isEmpty);
  });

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
    _expectFile(previewed.single, ('snatch_front_nude_phone.mp4', _movieBytes));
    final path = (calls.last.arguments as Map)['path'] as String;
    await tester.tap(find.text('Play video'));
    await tester.pumpAndSettle();
    expect(previewed, hasLength(2));
    expect(client.reads, hasLength(1)); // Replay uses the downloaded file.
    expect(File(path).existsSync(), isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(File(path).parent.existsSync(), isFalse);
    await tester.tap(find.byType(ChatFileCard));
    await tester.pumpAndSettle();
    expect(client.reads, hasLength(2)); // Agent may have overwritten the video.
  });

  testWidgets('a movie shows download progress before it opens', (
    tester,
  ) async {
    final finish = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: FileViewerScreen(
          entry: const RemoteFileEntry(
            name: 'Clip.MOV',
            path: 'Clip.MOV',
            isDirectory: false,
          ),
          readContent: _unusedRead,
          download: (_, target, {onProgress, isCancelled}) async {
            onProgress!(512 * 1024 * 1024, 1024 * 1024 * 1024);
            await finish.future;
            target.writeAsBytesSync(_movieBytes);
          },
        ),
      ),
    );
    await tester.pump();
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0.5);
    expect(find.textContaining('512'), findsOneWidget);
    expect(previewed, isEmpty);
    finish.complete();
    await tester.pumpAndSettle();
    _expectFile(previewed.single, ('Clip.MOV', _movieBytes));
  });

  testWidgets('closing the screen stops the download and removes its file', (
    tester,
  ) async {
    final finish = Completer<void>();
    late File file;
    late bool Function() cancelled;
    await tester.pumpWidget(
      MaterialApp(
        home: FileViewerScreen(
          entry: const RemoteFileEntry(
            name: 'clip.mp4',
            path: 'clip.mp4',
            isDirectory: false,
          ),
          readContent: _unusedRead,
          download: (_, target, {onProgress, isCancelled}) async {
            file = target..writeAsBytesSync(_movieBytes);
            cancelled = isCancelled!;
            await finish.future;
            throw const RemoteTransferCancelled();
          },
        ),
      ),
    );
    expect(cancelled(), isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(cancelled(), isTrue);
    finish.complete();
    await tester.pump();
    expect(file.parent.existsSync(), isFalse);
    expect(previewed, isEmpty);
    expect((calls.last.arguments as Map)['enabled'], isFalse);
  });

  testWidgets('large text downloads and opens as a text document', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: FileViewerScreen(
          entry: const RemoteFileEntry(
            name: 'server.log',
            path: 'logs/server.log',
            isDirectory: false,
          ),
          readContent: (_) async =>
              const RemoteFileContent(tooLarge: true, size: 90 * 1024 * 1024),
          download: (_, target, {onProgress, isCancelled}) async =>
              target.writeAsStringSync('log'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    _expectFile(previewed.single, ('server.log.txt', utf8.encode('log')));
    expect(find.text('File is too large'), findsNothing);
  });

  testWidgets('unsupported video errors stay visible and allow retry', (
    tester,
  ) async {
    var previews = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeContent.channel, (call) async {
          if (call.method == 'previewFile' && (previews += 1) == 1) {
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
          readContent: _unusedRead,
          download: (_, target, {onProgress, isCancelled}) async =>
              target.writeAsBytesSync(_movieBytes),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('iPhone cannot play this video.'), findsOneWidget);
    await tester.tap(find.text('Play video'));
    await tester.pumpAndSettle();
    expect(previews, 2);
    expect(find.text('iPhone cannot play this video.'), findsNothing);
  });
}

// Records compare lists by identity, so compare the parts.
void _expectFile((String, List<int>) actual, (String, List<int>) expected) {
  expect(actual.$1, expected.$1);
  expect(actual.$2, expected.$2);
}

Future<RemoteFileContent> _unusedRead(String path) async =>
    throw StateError('Media must use the download, not an in-memory read.');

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
    return const RemoteFileContent(
      mediaType: 'image/png',
      contentBase64:
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
  }

  @override
  Future<void> downloadFile(
    String projectId,
    String path,
    File target, {
    RemoteTransferProgress? onProgress,
    bool Function()? isCancelled,
    Duration retryDelay = Duration.zero,
  }) async {
    reads.add('$projectId:$path');
    target.writeAsBytesSync(
      path.endsWith('.mp4') ? _movieBytes : utf8.encode('%PDF-1.7\n%%EOF'),
    );
  }
}
