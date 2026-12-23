import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:test/test.dart';

const _mb = 1024 * 1024;

void main() {
  late Directory directory;
  late File source;
  final bytes = Uint8List.fromList(
    List.generate(_mb * 3 + 13, (index) => (index * 31 + index ~/ 251) & 255),
  );

  setUp(() {
    directory = Directory.systemTemp.createTempSync('upload-test-');
    source = File('${directory.path}/clip.mp4')..writeAsBytesSync(bytes);
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<void> upload(
    _StoreClient client, {
    RemoteTransferProgress? onProgress,
    bool Function()? isCancelled,
  }) => client.uploadAttachment(
    'project',
    'message',
    'clip.mp4',
    source,
    onProgress: onProgress,
    isCancelled: isCancelled,
    retryDelay: Duration.zero,
  );

  test('sends the exact bytes and reports progress', () async {
    final progress = <int>[];
    final client = _StoreClient();
    await upload(client, onProgress: (sent, _) => progress.add(sent));
    expect(client.stored.toBytes(), bytes);
    expect(progress, [0, _mb, 2 * _mb, 3 * _mb, bytes.length]);
  });

  test('continues an interrupted upload from the stored part', () async {
    final client = _StoreClient()
      ..stored.add(Uint8List.sublistView(bytes, 0, 2 * _mb));
    await upload(client);
    expect(client.stored.toBytes(), bytes);
    expect(client.offsets, [0, 2 * _mb, 3 * _mb]);
  });

  test('repeats a part after a lost reply without storing it twice', () async {
    final client = _StoreClient()..loseReplyAt = _mb;
    await upload(client);
    expect(client.stored.toBytes(), bytes);
    expect(client.offsets.where((offset) => offset == _mb), hasLength(2));
  });

  test('stops after cancel and after an error from the computer', () async {
    final cancelled = _StoreClient();
    await expectLater(
      upload(cancelled, isCancelled: () => cancelled.offsets.length >= 2),
      throwsA(isA<RemoteTransferCancelled>()),
    );
    expect(cancelled.offsets, hasLength(2));

    final rejected = _StoreClient()..error = RemoteRpcError('Disk is full');
    await expectLater(upload(rejected), throwsA(isA<RemoteRpcError>()));
    expect(rejected.offsets, hasLength(1));
  });
}

// Same rules as remoteStoreUploadChunk on the desktop.
class _StoreClient extends DeckRemoteClient {
  final stored = BytesBuilder();
  final offsets = <int>[];
  int? loseReplyAt;
  Object? error;

  @override
  Future<Object?> rpc(String method, [JsonMap params = const {}]) async {
    expect(method, 'fs.uploadChunk');
    final offset = params['offset']! as int;
    offsets.add(offset);
    if (error != null) throw error!;
    expect(offset, lessThanOrEqualTo(stored.length));
    if (offset == stored.length) {
      stored.add(base64Decode(params['data']! as String));
    }
    if (offset == loseReplyAt) {
      loseReplyAt = null;
      throw TimeoutException('RPC timed out');
    }
    return {'received': stored.length};
  }
}
