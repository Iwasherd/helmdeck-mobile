import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:deck_mobile/src/outbox_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('small attachments travel inline and large ones upload', () async {
    final root = await Directory.systemTemp.createTemp('deck-outbox-large-');
    addTearDown(() => root.delete(recursive: true));
    final store = OutboxStore(directoryProvider: () async => root);
    const mb = 1024 * 1024;
    AttachmentDraft draft(String name, int size) => AttachmentDraft(
      name: name,
      mediaType: 'application/octet-stream',
      size: size,
      bytes: Uint8List(size),
    );
    final message = await store.enqueue(
      computerId: 'desktop-1',
      projectId: 'project-1',
      text: '',
      attachments: [
        draft('movie.mp4', 20 * mb),
        draft('one.bin', 8 * mb),
        draft('two.bin', 8 * mb), // Over 15 MB together with one.bin.
        draft('one.bin', 1 * mb), // Must not overwrite the first one.bin.
      ],
    );
    final uploads = <String, int>{};
    final rows = await store.rpcAttachments(
      message,
      upload: (attachment, file) async =>
          uploads[attachment.name] = file.lengthSync(),
    );
    expect(uploads, {'movie.mp4': 20 * mb, 'two.bin': 8 * mb});
    expect(rows.map((row) => row['name']), [
      'movie.mp4',
      'one.bin',
      'two.bin',
      '4-one.bin',
    ]);
    expect(rows.map((row) => row['uploaded'] == true), [
      true,
      false,
      true,
      false,
    ]);
    expect(rows.map((row) => row.containsKey('data')), [
      false,
      true,
      false,
      true,
    ]);
    expect(rows.first['size'], 20 * mb);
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
    final rpc = await restored.rpcAttachments(
      restored.messages.single,
      upload: (_, _) async => fail('A small file must not upload'),
    );
    expect(utf8.decode(base64Decode(rpc.single['data']! as String)), 'hello');

    await restored.update(message.id, status: OutboxStatus.sending);
    final afterRestart = OutboxStore(directoryProvider: () async => root);
    await afterRestart.load();
    expect(afterRestart.messages.single.status, OutboxStatus.queued);

    await afterRestart.remove(message.id);
    expect(afterRestart.messages, isEmpty);
  });
}
