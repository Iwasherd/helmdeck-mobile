import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:test/test.dart';

const _part = 1000;

void main() {
  late Directory directory;
  late File target;
  final bytes = Uint8List.fromList(
    List.generate(_part * 7 + 13, (_) => Random(7).nextInt(256)),
  );

  setUp(() {
    directory = Directory.systemTemp.createTempSync('download-test-');
    target = File('${directory.path}/clip.mp4');
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<void> download(
    _PartsClient client, {
    RemoteTransferProgress? onProgress,
    bool Function()? isCancelled,
  }) => client.downloadFile(
    'project',
    'clip.mp4',
    target,
    onProgress: onProgress,
    isCancelled: isCancelled,
    retryDelay: Duration.zero,
  );

  test('joins parts that arrive out of order', () async {
    final progress = <int>[];
    final client = _PartsClient(bytes);
    await download(client, onProgress: (received, _) => progress.add(received));
    expect(target.readAsBytesSync(), bytes);
    expect(progress.last, bytes.length);
    expect(client.offsets..sort(), [for (var i = 0; i < 8; i += 1) i * _part]);
    // Later parts use the path that the computer resolved.
    expect(client.paths.toSet(), {'clip.mp4', 'output/clip.mp4'});
    expect(client.paths.where((path) => path == 'clip.mp4'), hasLength(1));
  });

  test('continues after a lost connection', () async {
    final client = _PartsClient(bytes)
      ..failures[3 * _part] = [
        StateError('Remote closed'),
        TimeoutException('RPC timed out'),
      ];
    await download(client);
    expect(target.readAsBytesSync(), bytes);
    expect(client.offsets.where((offset) => offset == 3 * _part), hasLength(3));
    expect(client.offsets.where((offset) => offset == 0), hasLength(1));
  });

  test('does not retry an error that the computer reported', () async {
    final client = _PartsClient(bytes)
      ..failures[0] = [RemoteRpcError('File not found')];
    await expectLater(download(client), throwsA(isA<RemoteRpcError>()));
    expect(client.offsets, [0]);
  });

  test('rejects a file that changed during the download', () async {
    final client = _PartsClient(bytes)..changeAfter = 4;
    await expectLater(
      download(client),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('changed during the download'),
        ),
      ),
    );
  });

  test('stops requesting parts after cancel', () async {
    final client = _PartsClient(bytes);
    await expectLater(
      download(client, isCancelled: () => client.offsets.length >= 3),
      throwsA(isA<RemoteTransferCancelled>()),
    );
    expect(client.offsets.length, lessThan(8));
  });

  test('saves an empty file and refuses to start offline', () async {
    await download(_PartsClient(Uint8List(0)));
    expect(target.lengthSync(), 0);
    final offline = _PartsClient(bytes)..connected = false;
    await expectLater(download(offline), throwsStateError);
    expect(offline.offsets, isEmpty);
  });
}

class _PartsClient extends DeckRemoteClient {
  _PartsClient(this.bytes) {
    connected = true;
  }

  final Uint8List bytes;
  final offsets = <int>[];
  final paths = <String>[];
  final failures = <int, List<Object>>{};
  int? changeAfter;

  @override
  Future<Object?> rpc(String method, [JsonMap params = const {}]) async {
    expect(method, 'fs.readChunk');
    final offset = params['offset']! as int;
    offsets.add(offset);
    paths.add(params['path']! as String);
    final request = offsets.length;
    // Earlier parts take longer, so parts complete out of order.
    await Future<void>.delayed(
      Duration(milliseconds: 12 - request.clamp(0, 11)),
    );
    final failure = failures[offset];
    if (failure != null && failure.isNotEmpty) throw failure.removeAt(0);
    return {
      'path': 'output/clip.mp4',
      'size': bytes.length,
      'mtimeMs': request > (changeAfter ?? 1000) ? 2.5 : 1.5,
      'data': base64Encode(
        bytes.sublist(offset, min(offset + _part, bytes.length)),
      ),
    };
  }
}
