import 'package:deck_mobile/src/chat_view.dart';
import 'package:deck_mobile/src/home_screen.dart';
import 'package:deck_mobile/src/keyboard.dart';
import 'package:deck_mobile/src/message_composer.dart';
import 'package:deck_mobile/src/message_content.dart';
import 'package:deck_mobile/src/tasks_view.dart';
import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_home_state.dart';

void main() {
  Future<void> pumpHome(WidgetTester tester, FakeHomeState state) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: hideKeyboardOnTapOutside,
        home: AnimatedBuilder(
          animation: state,
          builder: (_, _) => HomeScreen(state: state),
        ),
      ),
    );
    await tester.pump();
  }

  /// A desktop that applies the patch and returns the whole board.
  FakeHomeState boardState(List<JsonMap> tasks) => FakeHomeState(
    FakeClient((method, params) {
      if (method == 'tasks.messages') {
        return {
          'messages': [
            {'id': 'm1', 'role': 'user', 'text': 'Which bank is wrong?'},
            {'id': 'm2', 'role': 'assistant', 'text': 'The second one.'},
          ],
        };
      }
      if (method == 'tasks.update') {
        tasks
            .firstWhere((row) => row['id'] == params['taskId'])
            .addAll(params['patch'] as JsonMap);
      }
      return {'tasks': tasks, 'currentTaskId': ''};
    }),
  )..setBoard(tasks);

  testWidgets('groups tasks by state and opens one of them', (tester) async {
    final state = boardState([
      taskJson(messageCount: 2),
      taskJson(id: 't2', key: 'ABC-2', title: 'Mapping', state: 'waiting'),
      taskJson(id: 't3', key: 'ABC-3', title: 'Old rate', state: 'done'),
    ]);
    await pumpHome(tester, state);
    await tester.tap(find.text('Tasks'));
    await tester.pumpAndSettle();
    expect(find.text('In progress'), findsOneWidget);
    expect(find.text('Waiting for others'), findsOneWidget);
    expect(find.text('Step 1 of 3 · Analyze'), findsNWidgets(2));

    await tester.tap(find.text('Bank filter'));
    await tester.pumpAndSettle();
    expect(find.byType(TaskScreen), findsOneWidget);
    expect(find.textContaining('The second one.'), findsOneWidget);
    expect(find.text('Message about ABC-1'), findsOneWidget);
  });

  testWidgets('moves a task step by step to done and reopens it', (
    tester,
  ) async {
    final state = boardState([taskJson(step: 1)]);
    await pumpHome(tester, state);
    openTask(tester.element(find.byType(HomeScreen)), state, 't1');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next step'));
    await tester.pumpAndSettle();
    expect(find.text('Step 3 of 3 · Close'), findsOneWidget);
    expect(find.text('Next step'), findsNothing);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Reopen'), findsOneWidget);
    await tester.tap(find.text('Reopen'));
    await tester.pumpAndSettle();
    expect(find.text('Step 3 of 3 · Close'), findsOneWidget);
  });

  testWidgets('sends an action once and keeps an own prompt', (tester) async {
    final tasks = [
      taskJson()
        ..['actions'] = [
          {'label': 'Message to Anna', 'prompt': 'Draft it'},
        ],
    ];
    var prompts = <Object?>[];
    final state = FakeHomeState(
      FakeClient((method, params) {
        if (method == 'tasks.messages') return {'messages': const []};
        if (method == 'tasks.savePrompt') {
          prompts = [
            {'id': 'q1', ...params['prompt'] as JsonMap},
          ];
        }
        if (method == 'tasks.removePrompt') prompts = [];
        return {'tasks': tasks, 'currentTaskId': '', 'prompts': prompts};
      }),
    );
    await state.loadTasks();
    await pumpHome(tester, state);
    openTask(tester.element(find.byType(HomeScreen)), state, 't1');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Message to Anna'));
    await tester.tap(find.text('Message to Anna'));
    await tester.pump();
    expect(state.sent, [('Draft it', 't1')]);

    await tester.tap(find.text('Prompt'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), 'Status');
    await tester.enterText(find.byType(TextField).at(2), 'Write a status');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Status'));
    await tester.pump();
    expect(state.sent.last, ('Write a status', 't1'));

    await tester.longPress(find.text('Status'));
    await tester.pumpAndSettle();
    expect(find.text('Edit prompt'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Status'), findsNothing);
  });

  for (final (name, size, keyboard, buttons) in [
    ('large', const Size(440, 956), 346.0, true),
    ('small', const Size(375, 667), 260.0, false),
  ]) {
    testWidgets('keeps the message field above the keyboard on a $name phone', (
      tester,
    ) async {
      final state = boardState([
        taskJson(summary: 'The API is ready.\n\n' * 12),
      ]);
      await pumpHome(tester, state);
      tester.view.physicalSize = size;
      openTask(tester.element(find.byType(HomeScreen)), state, 't1');
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(TaskScreen),
        matching: find.byType(TextField),
      );
      expect(find.text('Known so far'), findsOneWidget);

      await tester.showKeyboard(field);
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.enterText(field, 'line\n' * 8);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byType(MessageComposer).last).bottom,
        lessThanOrEqualTo(size.height - keyboard),
      );
      expect(find.text('Known so far'), findsNothing);
      expect(find.text('Next step'), buttons ? findsOneWidget : findsNothing);

      // A tap outside hides the keyboard and brings the details back.
      bool typing() => tester.testTextInput.isVisible;
      await tester.tap(find.text('Bank filter').last);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(typing(), isFalse);
      expect(find.text('Known so far'), findsOneWidget);

      await tester.showKeyboard(field);
      expect(typing(), isTrue);
      await tester.tap(find.byKey(const ValueKey('send-message')));
      await tester.pumpAndSettle();
      expect(state.sent.single.$2, 't1');
      expect(typing(), isFalse);
    });
  }

  testWidgets('hides prompts when the desktop does not keep them', (
    tester,
  ) async {
    final state = boardState([taskJson()]);
    await pumpHome(tester, state);
    openTask(tester.element(find.byType(HomeScreen)), state, 't1');
    await tester.pumpAndSettle();
    expect(find.text('Prompt'), findsNothing);
  });

  testWidgets('keeps the pinned task above the chat until it is unpinned', (
    tester,
  ) async {
    final state = boardState([taskJson()]);
    await pumpHome(tester, state);
    expect(find.text('ABC-1'), findsNothing);
    openTask(tester.element(find.byType(HomeScreen)), state, 't1');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pin'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(PinnedTaskStrip),
        matching: find.text('ABC-1'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byType(PinnedTaskStrip));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unpin'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('ABC-1'), findsNothing);
  });

  testWidgets('shows an old desktop as an error and not as an empty board', (
    tester,
  ) async {
    final state = FakeHomeState(
      FakeClient((method, _) => throw StateError('Unsupported remote method')),
    );
    await state.loadTasks();
    await pumpHome(tester, state);
    await tester.tap(find.text('Tasks'));
    await tester.pumpAndSettle();
    expect(find.textContaining('restart Helmdeck'), findsOneWidget);
    expect(find.text('No tasks yet'), findsNothing);
  });

  testWidgets('folds agent actions between two messages into one line', (
    tester,
  ) async {
    final state = boardState([]);
    state.chat.records = [
      const ChatRecord({
        'id': 'a',
        'kind': 'bubble',
        'cls': 'user',
        'text': 'Go',
      }),
      for (var i = 0; i < 3; i += 1)
        ChatRecord({
          'id': 'tool-$i',
          'kind': 'tool',
          'name': 'Bash',
          'status': i == 1 ? 'error' : 'ok',
          'input': {'command': 'ls'},
        }),
      const ChatRecord({
        'id': 'b',
        'kind': 'bubble',
        'cls': 'assistant',
        'text': 'Ready',
      }),
    ];
    await pumpHome(tester, state);
    await tester.pumpAndSettle();
    expect(find.text('3 actions · 1 failed'), findsOneWidget);
    expect(find.byType(ChatRecordView), findsNWidgets(2));
    await tester.tap(find.text('3 actions · 1 failed'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatRecordView), findsNWidgets(5));
  });

  testWidgets('shows a tasks block as a card and hides an unfinished one', (
    tester,
  ) async {
    Future<void> show(String text) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ChatMarkdown(data: text)),
      ),
    );
    await show('```tasks\n[{"key":"ABC-1","title":"Bank filter"}]\n```');
    expect(find.text('On the task board'), findsOneWidget);
    expect(find.textContaining('Bank filter'), findsOneWidget);
    await show('```tasks\n[{"key":"ABC-1","ti');
    expect(find.text('Updating tasks…'), findsOneWidget);
    expect(find.textContaining('"key"'), findsNothing);
  });
}
