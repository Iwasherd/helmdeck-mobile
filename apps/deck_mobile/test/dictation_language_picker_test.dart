import 'package:deck_mobile/src/dictation_language_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('filters and returns a dictation locale', (tester) async {
    DictationLanguageChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                result = await showDictationLanguagePicker(
                  context,
                  locales: const [
                    DictationLocaleOption(id: 'en_US', name: 'English'),
                    DictationLocaleOption(id: 'ru_RU', name: 'Russian'),
                  ],
                  selectedLocaleId: 'en_US',
                  systemLocale: const DictationLocaleOption(
                    id: 'en_US',
                    name: 'English',
                  ),
                );
              },
              child: const Text('Choose language'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Choose language'));
    await tester.pumpAndSettle();
    expect(find.text('Dictation Language'), findsOneWidget);

    await tester.enterText(find.byType(CupertinoSearchTextField), 'rus');
    await tester.pump();
    expect(find.text('Russian'), findsOneWidget);
    expect(find.text('English'), findsNothing);

    await tester.tap(find.text('Russian'));
    await tester.pumpAndSettle();
    expect(result?.localeId, 'ru_RU');
  });
}
