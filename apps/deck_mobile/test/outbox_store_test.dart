import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:deck_mobile/src/outbox_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rejects attachment batches larger than 15 MB', () async {
    final root = await Directory.systemTemp.createTemp('deck-outbox-limit-');
    addTearDown(() => root.delete(recursive: true));
    final store = OutboxStore(directoryProvider: () async => root);

    await expectLater(
      store.enqueue(
        computerId: 'desktop-1',
        projectId: 'project-1',
        text: '',
        attachments: const [
          AttachmentDraft(
            name: 'first.bin',
            mediaType: 'application/octet-stream',
            size: 8 * 1024 * 1024,
          ),
          AttachmentDraft(
            name: 'second.bin',
            mediaType: 'application/octet-stream',
            size: 8 * 1024 * 1024,
          ),
        ],
      ),
      throwsStateError,
    );
  });

  test('persists queued messages and attachment data', () async {
    final root = await Directory.systemTemp.createTemp('deck-outbox-');
    addTearDown(() => root.delete(recursive: true));
    final store = OutboxStore(directoryProvider: () async => root);
    await store.load();
    final message = await store.enqueue(
      computerId: 'desktop-1',
      projectId: 'project-1',
      text: 'Review this',
      attachments: [
        AttachmentDraft(
          name: 'notes.txt',
          mediaType: 'text/plain',
          size: 5,
          bytes: Uint8List.fromList(utf8.encode('hello')),
        ),
      ],
    );

    final restored = OutboxStore(directoryProvider: () async => root);
    await restored.load();
    expect(restored.messages.single.text, 'Review this');
    final rpc = await restored.rpcAttachments(restored.messages.single);
    expect(utf8.decode(base64Decode(rpc.single['data']! as String)), 'hello');

    await restored.update(message.id, status: OutboxStatus.sending);
    final afterRestart = OutboxStore(directoryProvider: () async => root);
    await afterRestart.load();
    expect(afterRestart.messages.single.status, OutboxStatus.queued);

    await afterRestart.remove(message.id);
    expect(afterRestart.messages, isEmpty);
  });
}
