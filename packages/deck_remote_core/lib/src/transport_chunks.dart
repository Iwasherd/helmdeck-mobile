import 'dart:convert';
import 'dart:typed_data';

const remoteFrameLimitBytes = 8 * 1024 * 1024;
const _remoteFrameEnvelopeBytes = 16 * 1024;
const remoteDirectFrameBytes =
    remoteFrameLimitBytes - _remoteFrameEnvelopeBytes;
// The chunk is base64 encoded inside a JSON transport frame. Three raw bytes
// become four wire bytes; the remaining space is reserved for routing fields.
const remoteChunkBytes =
    ((remoteFrameLimitBytes - _remoteFrameEnvelopeBytes) * 3) ~/ 4;
const remoteMaxTransferBytes = 32 * 1024 * 1024;
const remoteMaxTransferChunks = 512;
const remoteTransferTtl = Duration(minutes: 2);

List<Map<String, Object?>> chunkRemoteMessage(
  Map<String, Object?> message, {
  required String chunkType,
  required String transferId,
  Map<String, Object?> route = const {},
}) {
  final encoded = utf8.encode(jsonEncode(message));
  if (encoded.length <= remoteDirectFrameBytes) return [message];
  if (encoded.length > remoteMaxTransferBytes) {
    throw StateError('Remote message is larger than 32 MB');
  }
  final total = (encoded.length / remoteChunkBytes).ceil();
  if (total > remoteMaxTransferChunks) {
    throw StateError('Remote message has too many chunks');
  }
  return [
    for (var index = 0; index < total; index += 1)
      <String, Object?>{
        'type': chunkType,
        ...route,
        'transferId': transferId,
        'index': index,
        'total': total,
        'data': base64Encode(
          encoded.sublist(
            index * remoteChunkBytes,
            ((index + 1) * remoteChunkBytes).clamp(0, encoded.length),
          ),
        ),
      },
  ];
}

class RemoteChunkAssembler {
  final Map<String, _IncomingTransfer> _transfers = {};

  Map<String, Object?>? accept(
    Map<String, Object?> frame, {
    required String sourceId,
    DateTime? now,
  }) {
    final timestamp = now ?? DateTime.now();
    _transfers.removeWhere(
      (_, transfer) =>
          timestamp.difference(transfer.updatedAt) > remoteTransferTtl,
    );
    final transferId = frame['transferId'] as String? ?? '';
    final index = (frame['index'] as num?)?.toInt() ?? -1;
    final total = (frame['total'] as num?)?.toInt() ?? 0;
    if (sourceId.isEmpty ||
        transferId.isEmpty ||
        index < 0 ||
        index >= total ||
        total < 1 ||
        total > remoteMaxTransferChunks) {
      return null;
    }

    final key = '$sourceId:$transferId';
    final transfer = _transfers.putIfAbsent(
      key,
      () => _IncomingTransfer(total: total, updatedAt: timestamp),
    );
    if (transfer.total != total) {
      _transfers.remove(key);
      return null;
    }
    Uint8List chunk;
    try {
      chunk = base64Decode(frame['data'] as String? ?? '');
    } on FormatException {
      _transfers.remove(key);
      return null;
    }
    if (!transfer.chunks.containsKey(index)) {
      transfer.bytes += chunk.length;
      if (transfer.bytes > remoteMaxTransferBytes) {
        _transfers.remove(key);
        return null;
      }
      transfer.chunks[index] = chunk;
    }
    transfer.updatedAt = timestamp;
    if (transfer.chunks.length != total) return null;

    _transfers.remove(key);
    final builder = BytesBuilder(copy: false);
    for (var part = 0; part < total; part += 1) {
      final bytes = transfer.chunks[part];
      if (bytes == null) return null;
      builder.add(bytes);
    }
    final decoded = jsonDecode(utf8.decode(builder.takeBytes()));
    return (decoded as Map).cast<String, Object?>();
  }
}

class _IncomingTransfer {
  _IncomingTransfer({required this.total, required this.updatedAt});

  final int total;
  final Map<int, Uint8List> chunks = {};
  int bytes = 0;
  DateTime updatedAt;
}
