import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

// Attachments within these sizes travel inside the chat message, so the agent
// sees images directly. Larger ones upload in parts and arrive as files.
const maxInlineAttachmentBytes = 8 * 1024 * 1024;
const maxInlineAttachmentsBytes = 15 * 1024 * 1024;

enum OutboxStatus { queued, sending, failed }

class AttachmentDraft {
  const AttachmentDraft({
    required this.name,
    required this.mediaType,
    required this.size,
    this.sourcePath,
    this.bytes,
    this.deleteSourceAfterCopy = false,
  });

  final String name;
  final String mediaType;
  final int size;
  final String? sourcePath;
  final Uint8List? bytes;
  final bool deleteSourceAfterCopy;
}

class QueuedAttachment {
  const QueuedAttachment({
    required this.name,
    required this.mediaType,
    required this.size,
    required this.storagePath,
  });

  factory QueuedAttachment.fromJson(Map<String, Object?> json) {
    return QueuedAttachment(
      name: json['name'] as String? ?? 'attachment',
      mediaType: json['mediaType'] as String? ?? 'application/octet-stream',
      size: (json['size'] as num?)?.toInt() ?? 0,
      storagePath: json['storagePath'] as String? ?? '',
    );
  }

  final String name;
  final String mediaType;
  final int size;
  final String storagePath;

  Map<String, Object?> toJson() => {
    'name': name,
    'mediaType': mediaType,
    'size': size,
    'storagePath': storagePath,
  };
}

class QueuedMessage {
  const QueuedMessage({
    required this.id,
    required this.computerId,
    required this.projectId,
    required this.text,
    required this.attachments,
    required this.createdAt,
    this.status = OutboxStatus.queued,
    this.error = '',
    this.taskId = '',
  });

  factory QueuedMessage.fromJson(Map<String, Object?> json) {
    final rawStatus = json['status'] as String? ?? 'queued';
    final persisted = OutboxStatus.values.firstWhere(
      (value) => value.name == rawStatus,
      orElse: () => OutboxStatus.queued,
    );
    return QueuedMessage(
      id: json['id'] as String? ?? '',
      computerId: json['computerId'] as String? ?? '',
      projectId: json['projectId'] as String? ?? '',
      text: json['text'] as String? ?? '',
      attachments: (json['attachments'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => QueuedAttachment.fromJson(row.cast<String, Object?>()))
          .toList(),
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      status: persisted == OutboxStatus.sending
          ? OutboxStatus.queued
          : persisted,
      error: json['error'] as String? ?? '',
      taskId: json['taskId'] as String? ?? '',
    );
  }

  final String id;
  final String computerId;
  final String projectId;
  final String text;
  final List<QueuedAttachment> attachments;
  final DateTime createdAt;
  final OutboxStatus status;
  final String error;

  /// The board task this message is about, empty for the project chat.
  final String taskId;

  QueuedMessage copyWith({OutboxStatus? status, String? error}) {
    return QueuedMessage(
      id: id,
      computerId: computerId,
      projectId: projectId,
      text: text,
      attachments: attachments,
      createdAt: createdAt,
      status: status ?? this.status,
      error: error ?? this.error,
      taskId: taskId,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'computerId': computerId,
    'projectId': projectId,
    'text': text,
    'attachments': attachments.map((item) => item.toJson()).toList(),
    'createdAt': createdAt.toIso8601String(),
    'status': status.name,
    'error': error,
    if (taskId.isNotEmpty) 'taskId': taskId,
  };
}

typedef OutboxDirectoryProvider = Future<Directory> Function();

class OutboxStore {
  OutboxStore({OutboxDirectoryProvider? directoryProvider})
    : directoryProvider =
          directoryProvider ??
          (() async {
            final support = await getApplicationSupportDirectory();
            return Directory('${support.path}/deck-mobile');
          });

  final OutboxDirectoryProvider directoryProvider;
  final List<QueuedMessage> _messages = [];
  Directory? _root;

  List<QueuedMessage> get messages => List.unmodifiable(_messages);

  Future<void> load() async {
    final root = await _directory();
    final file = File('${root.path}/outbox.json');
    if (!await file.exists()) return;
    try {
      final decoded = jsonDecode(await file.readAsString()) as List;
      _messages
        ..clear()
        ..addAll(
          decoded.whereType<Map>().map(
            (row) => QueuedMessage.fromJson(row.cast<String, Object?>()),
          ),
        );
    } catch (_) {
      _messages.clear();
    }
  }

  Future<QueuedMessage> enqueue({
    required String computerId,
    required String projectId,
    required String text,
    required List<AttachmentDraft> attachments,
    String taskId = '',
  }) async {
    final id = _newId();
    final root = await _directory();
    final attachmentDir = Directory('${root.path}/attachments/$id');
    if (attachments.isNotEmpty) await attachmentDir.create(recursive: true);
    final stored = <QueuedAttachment>[];

    for (var index = 0; index < attachments.length; index += 1) {
      final draft = attachments[index];
      var name = _safeName(draft.name, index);
      if (stored.any((item) => item.name == name)) name = '${index + 1}-$name';
      final relativePath = 'attachments/$id/$name';
      final destination = File('${root.path}/$relativePath');
      if (draft.bytes != null) {
        await destination.writeAsBytes(draft.bytes!, flush: true);
      } else if (draft.sourcePath != null) {
        await File(draft.sourcePath!).copy(destination.path);
        if (draft.deleteSourceAfterCopy) {
          try {
            await File(draft.sourcePath!).delete();
          } catch (_) {
            // The image picker cache can be cleared by iOS before cleanup.
          }
        }
      } else {
        continue;
      }
      stored.add(
        QueuedAttachment(
          name: name,
          mediaType: draft.mediaType,
          size: await destination.length(),
          storagePath: relativePath,
        ),
      );
    }

    final message = QueuedMessage(
      id: id,
      computerId: computerId,
      projectId: projectId,
      text: text.trim(),
      attachments: stored,
      createdAt: DateTime.now(),
      taskId: taskId,
    );
    _messages.add(message);
    await _persist();
    return message;
  }

  /// Builds the attachment rows of a chat message and calls [upload] for each
  /// file that is too large to travel inside it.
  Future<List<Map<String, Object?>>> rpcAttachments(
    QueuedMessage message, {
    required Future<void> Function(QueuedAttachment attachment, File file)
    upload,
  }) async {
    final root = await _directory();
    final result = <Map<String, Object?>>[];
    var inlineBytes = 0;
    for (final attachment in message.attachments) {
      final file = File('${root.path}/${attachment.storagePath}');
      final row = <String, Object?>{
        'name': attachment.name,
        'mediaType': attachment.mediaType,
        'size': attachment.size,
      };
      if (attachment.size <= maxInlineAttachmentBytes &&
          inlineBytes + attachment.size <= maxInlineAttachmentsBytes) {
        inlineBytes += attachment.size;
        row['data'] = base64Encode(await file.readAsBytes());
      } else {
        await upload(attachment, file);
        row['uploaded'] = true;
      }
      result.add(row);
    }
    return result;
  }

  Future<void> update(
    String id, {
    required OutboxStatus status,
    String error = '',
  }) async {
    final index = _messages.indexWhere((message) => message.id == id);
    if (index < 0) return;
    _messages[index] = _messages[index].copyWith(status: status, error: error);
    await _persist();
  }

  Future<void> remove(String id) async {
    final index = _messages.indexWhere((message) => message.id == id);
    if (index < 0) return;
    final message = _messages.removeAt(index);
    final root = await _directory();
    if (message.attachments.isNotEmpty) {
      try {
        await Directory('${root.path}/attachments/$id').delete(recursive: true);
      } catch (_) {
        // Missing attachment files are already effectively removed.
      }
    }
    await _persist();
  }

  Future<void> removeComputer(String computerId) async {
    final ids = _messages
        .where((message) => message.computerId == computerId)
        .map((message) => message.id)
        .toList();
    for (final id in ids) {
      await remove(id);
    }
  }

  Future<Directory> _directory() async {
    final cached = _root;
    if (cached != null) return cached;
    final root = await directoryProvider();
    await root.create(recursive: true);
    _root = root;
    return root;
  }

  Future<void> _persist() async {
    final root = await _directory();
    final file = File('${root.path}/outbox.json');
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode(_messages.map((message) => message.toJson()).toList()),
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  String _newId() {
    final random = Random.secure().nextInt(1 << 32).toRadixString(16);
    return '${DateTime.now().microsecondsSinceEpoch}-$random';
  }

  String _safeName(String value, int index) {
    final clean = value
        .split(RegExp(r'[/\\]'))
        .last
        .replaceAll(RegExp(r'[^\w. -]'), '-')
        .trim();
    return clean.isEmpty ? 'attachment-${index + 1}' : clean;
  }
}
