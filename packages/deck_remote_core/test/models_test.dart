import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:test/test.dart';

void main() {
  test('parses a Helmdeck pairing QR payload', () {
    final payload = PairingPayload.fromText('''
      {
        "type": "deck-remote-pair",
        "desktopId": "desktop-1",
        "pairingId": "pair-1",
        "pairingSecret": "secret",
        "relayUrl": "https://relay.example/remote"
      }
    ''');

    expect(payload.desktopId, 'desktop-1');
    expect(payload.pairingId, 'pair-1');
    expect(payload.relayUrl, 'https://relay.example/remote');
  });

  test('rejects a non-Helmdeck QR payload', () {
    expect(
      () => PairingPayload.fromText('{"type":"website"}'),
      throwsFormatException,
    );
  });

  test('rejects a pairing payload without relay URL', () {
    expect(
      () => PairingPayload.fromText('''
        {
          "type": "deck-remote-pair",
          "desktopId": "desktop-1",
          "pairingId": "pair-1",
          "pairingSecret": "secret"
        }
      '''),
      throwsFormatException,
    );
  });

  test('parses a remote questionnaire with choice metadata', () {
    final request = RemoteQuestionRequest.fromJson({
      'requestId': 'question-1',
      'projectId': 'project-1',
      'engineLabel': 'Codex',
      'questions': [
        {
          'question': 'Pick one?',
          'multiSelect': false,
          'options': [
            {'label': 'Fast', 'description': 'Less detail'},
            {'label': 'Careful'},
          ],
        },
      ],
    });

    expect(request.requestId, 'question-1');
    expect(request.engineLabel, 'Codex');
    expect(request.questions.single.question, 'Pick one?');
    expect(request.questions.single.options.first.description, 'Less detail');
  });

  test('serializes engine switch modes for the remote protocol', () {
    expect(RemoteEngineSwitchMode.full.wireName, 'full');
    expect(RemoteEngineSwitchMode.silent.wireName, 'silent');
    expect(RemoteEngineSwitchMode.fresh.wireName, 'fresh');
  });

  test('parses sequenced desktop events used for catch-up', () {
    final event = RemoteEvent.fromJson({
      'projectId': 'project-1',
      'event': 'session:event',
      'data': {'type': 'assistant'},
      'sequence': 42,
      'eventId': 'project-1:42',
    });

    expect(event.projectId, 'project-1');
    expect(event.sequence, 42);
    expect(event.eventId, 'project-1:42');
  });

  test('parses a remote image preview', () {
    final content = RemoteFileContent.fromJson({
      'contentBase64': 'aW1hZ2U=',
      'mediaType': 'image/png',
      'size': 5,
    });

    expect(content.contentBase64, 'aW1hZ2U=');
    expect(content.mediaType, 'image/png');
    expect(content.size, 5);
    expect(content.binary, isFalse);
  });
}
