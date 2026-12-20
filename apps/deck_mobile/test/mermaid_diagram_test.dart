import 'dart:async';
import 'dart:convert';

import 'package:deck_mobile/src/mermaid_diagram.dart';
import 'package:deck_mobile/src/message_content.dart';
import 'package:deck_mobile/src/native_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

void main() {
  final calls = <MethodCall>[];
  String? clipboard;

  setUp(() {
    calls.clear();
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeContent.channel, (call) async {
          calls.add(call);
          return _pixel;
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

  Future<void> show(
    WidgetTester tester,
    String markdown, {
    bool dark = false,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      home: Scaffold(
        body: SingleChildScrollView(child: ChatMarkdown(data: markdown)),
      ),
    ),
  );

  testWidgets(
    'Mermaid fences render a diagram, zoom, and retain source copying',
    (tester) async {
      // Non-Latin (Cyrillic) labels, escaped: "Hello<br>world" --> "Check".
      const source =
          'flowchart LR\nA[\u041f\u0440\u0438\u0432\u0435\u0442<br>\u043c\u0438\u0440] --> B[\u041f\u0440\u043e\u0432\u0435\u0440\u043a\u0430]';
      await show(tester, '```mermaid\n$source\n```', dark: true);
      expect(find.byType(MermaidDiagram), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'renderMermaid');
      expect((calls.single.arguments as Map)['source'], '$source\n');
      expect((calls.single.arguments as Map)['dark'], isTrue);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('$source\n'), findsNothing);
      await tester.tap(find.byTooltip('Show diagram source'));
      await tester.pump();
      expect(find.text('$source\n'), findsOneWidget);
      await tester.tap(find.byTooltip('Copy diagram code'));
      await tester.pump();
      expect(clipboard?.trim(), source);
      await tester.tap(find.byTooltip('Expand diagram'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
    },
  );

  testWidgets('ordinary code and inline Mermaid text stay ordinary code', (
    tester,
  ) async {
    await show(tester, '```sh\necho mermaid\n```\n\n`mermaid`');
    await tester.pumpAndSettle();
    expect(find.byType(MermaidDiagram), findsNothing);
    expect(find.byTooltip('Copy code'), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets(
    'broken diagrams keep their source and do not block the next one',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeContent.channel, (call) async {
            calls.add(call);
            if ((call.arguments as Map)['source'].toString().contains(
              'BROKEN',
            )) {
              throw PlatformException(code: 'diagram_failed');
            }
            return _pixel;
          });
      const broken = 'flowchart LR\nBROKEN[';
      await show(tester, '```mermaid\n$broken\n```');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not draw'), findsOneWidget);
      expect(find.text('$broken\n'), findsOneWidget);
      await show(tester, '```mermaid\nflowchart TD\nRecovery --> OK\n```');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(calls, hasLength(2));
    },
  );

  testWidgets(
    'streaming updates are debounced and unchanged charts are reused',
    (tester) async {
      await show(tester, '```mermaid\nflowchart LR\nStream[\n```');
      await tester.pump(const Duration(milliseconds: 100));
      await show(tester, '```mermaid\nflowchart LR\nStream --> Finished\n```');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(calls, hasLength(1));
      expect((calls.single.arguments as Map)['source'], contains('Finished'));
      await show(
        tester,
        '```mermaid\nflowchart LR\nStream --> Finished\n```\n\nMore text',
      );
      await tester.pumpAndSettle();
      expect(calls, hasLength(1));
      await show(
        tester,
        '```mermaid\nflowchart LR\nStream --> Finished\n```',
        dark: true,
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(calls, hasLength(2));
    },
  );

  testWidgets('a late render cannot replace an updated diagram', (
    tester,
  ) async {
    final first = Completer<Uint8List>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeContent.channel, (call) async {
          calls.add(call);
          return calls.length == 1 ? first.future : _pixel;
        });
    await show(tester, '```mermaid\nflowchart LR\nOld --> Chart\n```');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await show(tester, '```mermaid\nflowchart LR\nNew --> Chart\n```');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(calls, hasLength(1)); // Native renders run one at a time.
    first.complete(_pixel);
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    expect((calls.last.arguments as Map)['source'], contains('New --> Chart'));
    expect(find.byType(Image), findsOneWidget);
  });
}
