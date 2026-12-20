import 'package:deck_mobile/src/deck_dictation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('maps stored locales to Whisper language codes', () {
    expect(whisperLanguageFor(null), '');
    expect(whisperLanguageFor(''), '');
    expect(whisperLanguageFor('ru-RU'), 'ru');
    expect(whisperLanguageFor('en_US'), 'en');
    expect(whisperLanguageFor('uk'), 'uk');
  });

  test('joins final phrases in order and shows the live draft last', () {
    final transcript = DictationTranscript()
      ..apply({
        'status': 'ready',
        'events': [
          {'type': 'final', 'id': 1, 'text': 'second'},
          {'type': 'final', 'id': 0, 'text': 'first'},
          {'type': 'interim', 'id': 2, 'text': 'thi'},
        ],
      });
    expect(transcript.status, 'ready');
    expect(transcript.text, 'first second thi');

    transcript.apply({
      'events': [
        {'type': 'final', 'id': 2, 'text': 'third'},
        {'type': 'interim', 'id': 2, 'text': 'late draft'},
      ],
    });
    expect(transcript.text, 'first second third');
  });

  test('keeps empty phrases out and collects errors', () {
    final transcript = DictationTranscript()
      ..apply({
        'status': 'error',
        'events': [
          {'type': 'final', 'id': 0, 'text': ''},
          {'type': 'error', 'message': 'docker is down'},
        ],
      });
    expect(transcript.text, '');
    expect(transcript.errors, ['docker is down']);
    expect(transcript.status, 'error');
  });
}
