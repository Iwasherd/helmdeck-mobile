import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:test/test.dart';

const _deviceId = 'device-1';
const _desktopId = 'desktop-1';
const _deviceSecret = 'device-secret';
const _desktopNonce = 'desktop-nonce-0123456789abcdef';

void main() {
  late _FakeDesktop desktop;
  late DeckRemoteClient client;

  setUp(() async {
    desktop = await _FakeDesktop.start();
    client = DeckRemoteClient();
  });

  tearDown(() async {
    await client.close();
    await desktop.close();
  });

  RemoteCredentials credentials() => RemoteCredentials(
    relayUrl: desktop.relayUrl,
    desktopId: _desktopId,
    deviceId: _deviceId,
    deviceSecret: _deviceSecret,
  );

  Future<String> connectClient() async {
    final connecting = client.connect(credentials());
    final payload = await desktop.nextConnect();
    final phoneNonce = payload['nonce']! as String;
    await desktop.sendConnected(phoneNonce: phoneNonce);
    await connecting;
    return phoneNonce;
  }

  test('phone:connect carries protocol version and a fresh nonce', () async {
    final connecting = client.connect(credentials());
    final payload = await desktop.nextConnect();
    await desktop.sendConnected(phoneNonce: payload['nonce']! as String);
    await connecting;

    expect(payload['v'], 2);
    expect(payload['userAgent'], 'HelmdeckMobile Flutter');
    expect(
      RegExp(r'^[A-Za-z0-9_-]{32,64}$').hasMatch(payload['nonce']! as String),
      isTrue,
    );
    expect(client.connected, isTrue);

    final second = DeckRemoteClient();
    addTearDown(second.close);
    final secondConnecting = second.connect(credentials());
    final secondPayload = await desktop.nextConnect();
    await desktop.sendConnected(phoneNonce: secondPayload['nonce']! as String);
    await secondConnecting;
    expect(secondPayload['nonce'], isNot(payload['nonce']));
  });

  test('handshake builds the session context from both nonces', () async {
    final phoneNonce = await connectClient();
    final session = sessionContext(_deviceId, phoneNonce, _desktopNonce);

    final call = client.rpc('desktop.info');
    final request = await desktop.next('phone:rpc');
    final box = EncryptedBox.fromJson(
      (request['cipher']! as Map).cast<String, Object?>(),
    );
    final payload = (await decryptJson(_deviceSecret, session, box) as Map)
        .cast<String, Object?>();

    expect(payload['method'], 'desktop.info');
    expect(payload['seq'], 1);
    await expectLater(
      decryptJson(_deviceSecret, 'device:$_deviceId', box),
      throwsA(anything),
    );

    await desktop.sendSealed('desktop:rpc-result', session, {
      'id': payload['id'],
      'result': {'name': 'PC'},
      'error': null,
      'seq': 1,
    });
    expect(await call, {'name': 'PC'});
  });

  test('desktop:connected with a wrong phoneNonce is ignored', () async {
    final connecting = client.connect(credentials());
    final payload = await desktop.nextConnect();
    final phoneNonce = payload['nonce']! as String;

    await desktop.sendConnected(phoneNonce: 'x' * 32);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(client.connected, isFalse);
    await expectLater(client.rpc('desktop.info'), throwsStateError);

    await desktop.sendConnected(phoneNonce: phoneNonce);
    await connecting;
    expect(client.connected, isTrue);
  });

  test('desktop:connected with a wrong version is ignored', () async {
    final connecting = client.connect(credentials());
    final payload = await desktop.nextConnect();

    await desktop.sendConnected(
      phoneNonce: payload['nonce']! as String,
      version: 1,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(client.connected, isFalse);

    await desktop.sendConnected(phoneNonce: payload['nonce']! as String);
    await connecting;
    expect(client.connected, isTrue);
  });

  test('a duplicated desktop:event is delivered once', () async {
    final phoneNonce = await connectClient();
    final session = sessionContext(_deviceId, phoneNonce, _desktopNonce);
    final events = <RemoteEvent>[];
    final sub = client.events.listen(events.add);
    addTearDown(sub.cancel);

    Map<String, Object?> event(int seq, String name) => {
      'projectId': 'p',
      'event': name,
      'data': null,
      'seq': seq,
    };
    await desktop.sendSealed('desktop:event', session, event(1, 'first'));
    await desktop.sendSealed('desktop:event', session, event(1, 'first'));
    await desktop.sendSealed('desktop:event', session, event(3, 'third'));
    await desktop.sendSealed('desktop:event', session, event(2, 'second'));
    await desktop.sendSealed('desktop:event', session, {
      'projectId': 'p',
      'event': 'unnumbered',
      'data': null,
    });
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(events.map((e) => e.event), ['first', 'third', 'second']);
  });

  test('rpc payloads carry increasing seq', () async {
    final phoneNonce = await connectClient();
    final session = sessionContext(_deviceId, phoneNonce, _desktopNonce);

    final seqs = <int>[];
    for (var i = 0; i < 3; i += 1) {
      final call = client.rpc('desktop.info');
      final request = await desktop.next('phone:rpc');
      final payload = await desktop.open(request, session);
      seqs.add(payload['seq']! as int);
      await desktop.sendSealed('desktop:rpc-result', session, {
        'id': payload['id'],
        'result': i,
        'error': null,
        'seq': i + 1,
      });
      expect(await call, i);
    }

    expect(seqs, [1, 2, 3]);
  });

  test('each socket gets its own session', () async {
    final firstNonce = await connectClient();

    final reconnecting = client.connect(credentials());
    final payload = await desktop.nextConnect();
    final secondNonce = payload['nonce']! as String;
    await desktop.sendConnected(phoneNonce: secondNonce);
    await reconnecting;
    expect(secondNonce, isNot(firstNonce));

    final call = client.rpc('desktop.info');
    final request = await desktop.next('phone:rpc');
    final opened = await desktop.open(
      request,
      sessionContext(_deviceId, secondNonce, _desktopNonce),
    );
    expect(opened['seq'], 1);
    await desktop.sendSealed(
      'desktop:rpc-result',
      sessionContext(_deviceId, secondNonce, _desktopNonce),
      {'id': opened['id'], 'result': null, 'error': null, 'seq': 1},
    );
    await call;
  });

  test('pairing opens the session with phone:connect', () async {
    final pair = PairingPayload(
      desktopId: _desktopId,
      pairingId: 'pairing-1',
      pairingSecret: 'pairing-secret',
      relayUrl: desktop.relayUrl,
    );
    var paired = false;
    final pairing = client.pair(payload: pair, deviceName: 'Phone').then((
      creds,
    ) {
      paired = true;
      return creds;
    });

    final request = await desktop.next('phone:pair');
    final pairBox = EncryptedBox.fromJson(
      (request['cipher']! as Map).cast<String, Object?>(),
    );
    final pairPayload =
        (await decryptJson('pairing-secret', 'pair:pairing-1', pairBox) as Map)
            .cast<String, Object?>();
    expect(pairPayload['name'], 'Phone');
    desktop.send({
      'type': 'desktop:pair-ok',
      'cipher': (await encryptJson('pairing-secret', 'pair:pairing-1', {
        'deviceId': _deviceId,
        'deviceSecret': _deviceSecret,
      })).toJson(),
    });

    final payload = await desktop.nextConnect();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(paired, isFalse);
    expect(client.connected, isFalse);

    await desktop.sendConnected(phoneNonce: payload['nonce']! as String);
    final creds = await pairing;
    expect(creds.deviceId, _deviceId);
    expect(client.connected, isTrue);
  });

  test('update-required surfaces as a connection error', () async {
    final states = <RemoteConnectionState>[];
    final sub = client.connectionStates.listen(states.add);
    addTearDown(sub.cancel);

    final connecting = client.connect(credentials());
    final expectation = expectLater(
      connecting,
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'Update the Helmdeck phone app to connect.',
        ),
      ),
    );
    await desktop.nextConnect();
    desktop.send({
      'type': 'desktop:error',
      'code': 'update-required',
      'message': 'Update the Helmdeck phone app to connect.',
    });
    await expectation;
    await Future<void>.delayed(Duration.zero);

    expect(states.last.phase, RemoteConnectionPhase.error);
    expect(states.last.message, 'Update the Helmdeck phone app to connect.');
    expect(client.credentials, isNotNull);
  });
}

class _FakeDesktop {
  _FakeDesktop._(this._server) {
    _server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      _socket = socket;
      socket.listen((raw) => _onMessage(jsonDecode(raw as String) as Map));
    });
  }

  static Future<_FakeDesktop> start() async =>
      _FakeDesktop._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  WebSocket? _socket;
  final List<Map<String, Object?>> _queue = [];
  final List<(String, Completer<Map<String, Object?>>)> _waiters = [];

  String get relayUrl => 'http://127.0.0.1:${_server.port}';

  void _onMessage(Map raw) {
    final message = raw.cast<String, Object?>();
    if (message['type'] == 'phone:hello') {
      send({'type': 'relay:phone-ready'});
      return;
    }
    final index = _waiters.indexWhere((w) => w.$1 == message['type']);
    if (index >= 0) {
      _waiters.removeAt(index).$2.complete(message);
    } else {
      _queue.add(message);
    }
  }

  Future<Map<String, Object?>> next(String type) {
    final index = _queue.indexWhere((m) => m['type'] == type);
    if (index >= 0) return Future.value(_queue.removeAt(index));
    final completer = Completer<Map<String, Object?>>();
    _waiters.add((type, completer));
    return completer.future.timeout(const Duration(seconds: 5));
  }

  void send(Map<String, Object?> message) => _socket!.add(jsonEncode(message));

  Future<Map<String, Object?>> open(
    Map<String, Object?> message,
    String context,
  ) async {
    final box = EncryptedBox.fromJson(
      (message['cipher']! as Map).cast<String, Object?>(),
    );
    return (await decryptJson(_deviceSecret, context, box) as Map)
        .cast<String, Object?>();
  }

  Future<Map<String, Object?>> nextConnect() async =>
      open(await next('phone:connect'), 'device:$_deviceId');

  Future<void> sendConnected({
    required String phoneNonce,
    int version = 2,
  }) async {
    send({
      'type': 'desktop:connected',
      'deviceId': _deviceId,
      'cipher': (await encryptJson(_deviceSecret, 'device:$_deviceId', {
        'ok': true,
        'sessionId': 'session-1',
        'v': version,
        'phoneNonce': phoneNonce,
        'nonce': _desktopNonce,
      })).toJson(),
    });
  }

  Future<void> sendSealed(
    String type,
    String context,
    Map<String, Object?> payload,
  ) async {
    send({
      'type': type,
      'deviceId': _deviceId,
      'cipher': (await encryptJson(_deviceSecret, context, payload)).toJson(),
    });
  }

  Future<void> close() async {
    await _socket?.close();
    await _server.close(force: true);
  }
}
