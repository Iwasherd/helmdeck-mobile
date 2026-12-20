import 'dart:convert';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:test/test.dart';

void main() {
  test('large messages stay below 8 MB including base64', () {
    final message = <String, Object?>{
      'type': 'phone:rpc',
      'desktopId': 'desktop-1',
      'deviceId': 'device-1',
      'cipher': {'data': List.filled(remoteDirectFrameBytes + 1, 'x').join()},
    };

    final frames = chunkRemoteMessage(
      message,
      chunkType: 'phone:chunk',
      transferId: 'transfer-1',
      route: const {'desktopId': 'desktop-1', 'deviceId': 'device-1'},
    );

    expect(frames.length, greaterThan(1));
    expect(
      frames.every(
        (frame) =>
            utf8.encode(jsonEncode(frame)).length < remoteFrameLimitBytes,
      ),
      isTrue,
    );
  });

  test('chunk assembler accepts out-of-order frames', () {
    final message = <String, Object?>{
      'type': 'desktop:rpc-result',
      'cipher': {'data': List.filled(remoteDirectFrameBytes + 1, 'x').join()},
    };
    final frames = chunkRemoteMessage(
      message,
      chunkType: 'desktop:chunk',
      transferId: 'transfer-1',
    );
    final assembler = RemoteChunkAssembler();
    Map<String, Object?>? result;

    for (final frame in frames.reversed) {
      result = assembler.accept(frame, sourceId: 'desktop-1') ?? result;
    }

    expect(result, equals(message));
  });
}
