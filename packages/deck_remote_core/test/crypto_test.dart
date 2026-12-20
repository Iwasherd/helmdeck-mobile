import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:test/test.dart';

void main() {
  test('encryptJson/decryptJson round trip uses Helmdeck payload shape', () async {
    final box = await encryptJson('secret', 'device:abc', {'ok': true, 'n': 1});
    expect(box.alg, 'A256GCM');
    expect(box.iv, isNotEmpty);
    expect(box.data, isNotEmpty);
    expect(box.tag, isNotEmpty);

    final decoded = await decryptJson('secret', 'device:abc', box);
    expect(decoded, {'ok': true, 'n': 1});
  });

  test('context is authenticated', () async {
    final box = await encryptJson('secret', 'device:abc', {'ok': true});
    expect(
      () => decryptJson('secret', 'device:other', box),
      throwsA(isA<Object>()),
    );
  });

  test('relay url becomes websocket endpoint', () {
    expect(
      DeckRemoteClient.wsUriFromRelay(
        'http://127.0.0.1:8787/remote/',
      ).toString(),
      'ws://127.0.0.1:8787/remote/ws',
    );
    expect(
      DeckRemoteClient.wsUriFromRelay(
        'https://relay.example.com/remote',
      ).toString(),
      'wss://relay.example.com/remote/ws',
    );
  });
}
