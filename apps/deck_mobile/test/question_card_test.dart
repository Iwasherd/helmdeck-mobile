import 'package:deck_mobile/src/question_card.dart';
import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('submits selected and custom questionnaire answers', (
    tester,
  ) async {
    Map<String, String>? submitted;
    const request = RemoteQuestionRequest(
      requestId: 'question-1',
      projectId: 'project-1',
      engineLabel: 'Codex',
      questions: [
        RemoteQuestionPrompt(
          question: 'Choose a mode',
          options: [
            RemoteQuestionOption(label: 'Fast', description: 'Less detail'),
            RemoteQuestionOption(label: 'Careful'),
          ],
        ),
        RemoteQuestionPrompt(
          question: 'Choose tools',
          multiSelect: true,
          options: [
            RemoteQuestionOption(label: 'Tests'),
            RemoteQuestionOption(label: 'Build'),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: RemoteQuestionCard(
              request: request,
              onAnswer: (_, answers) async {
                submitted = answers;
                return true;
              },
            ),
          ),
        ),
      ),
    );

    expect(find.text('Codex is asking'), findsOneWidget);
    await tester.tap(find.text('Fast'));
    await tester.tap(find.text('Tests'));
    await tester.enterText(find.byType(TextField).last, 'Lint');
    await tester.tap(find.text('Answer'));
    await tester.pump();

    expect(submitted, {'Choose a mode': 'Fast', 'Choose tools': 'Tests, Lint'});
  });
}
