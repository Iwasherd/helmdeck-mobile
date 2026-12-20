import 'package:deck_remote_core/deck_remote_core.dart';

class ChatReduction {
  const ChatReduction({required this.records, required this.agentState});

  final List<ChatRecord> records;
  final RemoteAgentState agentState;
}

int _recordSequence = 0;

String _recordId(String prefix) {
  _recordSequence += 1;
  return '$prefix-${DateTime.now().microsecondsSinceEpoch}-$_recordSequence';
}

ChatReduction reduceChatEvent(
  List<ChatRecord> current,
  RemoteAgentState currentAgent,
  Map<String, Object?> event,
) {
  final rows = current.map((record) => ChatRecord({...record.raw})).toList();
  final type = event['type'] as String? ?? '';
  var agent = currentAgent.copyWith(updatedAt: DateTime.now());

  if (type == 'deck:remote-user') {
    final clientId = event['clientMessageId'] as String?;
    final duplicate =
        clientId != null &&
        rows.any((row) => row.raw['clientMessageId'] == clientId);
    if (!duplicate) {
      rows.add(
        ChatRecord({
          'id': clientId ?? _recordId('user'),
          'kind': 'bubble',
          'cls': 'user',
          'text': event['text']?.toString() ?? '',
          'clientMessageId': clientId,
          'attachments': event['attachments'],
        }),
      );
    }
    agent = agent.copyWith(connected: true, busy: true, status: 'queued');
    return ChatReduction(records: rows, agentState: agent);
  }

  if (type == 'system' && event['subtype'] == 'init') {
    return ChatReduction(
      records: rows,
      agentState: agent.copyWith(
        connected: true,
        status: agent.busy ? agent.status : 'idle',
      ),
    );
  }

  if (type == 'stream_event') {
    final stream =
        (event['event'] as Map?)?.cast<String, Object?>() ?? const {};
    final streamType = stream['type'] as String? ?? '';
    if (streamType == 'content_block_delta') {
      final delta =
          (stream['delta'] as Map?)?.cast<String, Object?>() ?? const {};
      final text = delta['text'] as String? ?? '';
      if (text.isNotEmpty) _appendStream(rows, text);
    } else if (streamType == 'content_block_start') {
      final block =
          (stream['content_block'] as Map?)?.cast<String, Object?>() ??
          const {};
      if (block['type'] == 'tool_use') _addTool(rows, block);
    }
    agent = agent.copyWith(connected: true, busy: true, status: 'responding');
    return ChatReduction(records: rows, agentState: agent);
  }

  if (type == 'assistant') {
    final message =
        (event['message'] as Map?)?.cast<String, Object?>() ?? const {};
    final blocks = message['content'] as List? ?? const [];
    final text = blocks
        .whereType<Map>()
        .where((block) => block['type'] == 'text')
        .map((block) => block['text']?.toString() ?? '')
        .where((value) => value.isNotEmpty)
        .join('\n');
    if (text.isNotEmpty) {
      _finalizeAssistant(rows, text, message['model']?.toString());
    }
    for (final block in blocks.whereType<Map>()) {
      if (block['type'] == 'tool_use') {
        _addTool(rows, block.cast<String, Object?>());
      }
    }
    agent = agent.copyWith(connected: true, busy: true, status: 'responding');
    return ChatReduction(records: rows, agentState: agent);
  }

  if (type == 'user') {
    final message =
        (event['message'] as Map?)?.cast<String, Object?>() ?? const {};
    final blocks = message['content'] as List? ?? const [];
    for (final block in blocks.whereType<Map>()) {
      if (block['type'] == 'tool_result') {
        _completeTool(
          rows,
          block['tool_use_id']?.toString() ?? '',
          block['is_error'] == true,
          _textValue(block['content']),
        );
      }
    }
    return ChatReduction(records: rows, agentState: agent);
  }

  if (type == 'result') {
    final successful =
        event['subtype'] == null || event['subtype'] == 'success';
    for (var index = 0; index < rows.length; index += 1) {
      if (rows[index].raw['kind'] != 'tool' ||
          rows[index].raw['status'] != 'pending') {
        continue;
      }
      rows[index] = ChatRecord({
        ...rows[index].raw,
        'status': successful ? 'done' : 'error',
        if (!successful &&
            (rows[index].raw['resultText']?.toString() ?? '').isEmpty)
          'resultText': event['subtype'] == 'interrupted'
              ? 'Turn interrupted'
              : 'Turn finished without a tool result',
      });
    }
    for (var index = rows.length - 1; index >= 0; index -= 1) {
      if (rows[index].raw['streaming'] == true) {
        rows[index] = ChatRecord({...rows[index].raw, 'streaming': false});
        break;
      }
    }
    return ChatReduction(
      records: rows,
      agentState: agent.copyWith(
        connected: true,
        busy: false,
        status: event['subtype'] == 'interrupted' ? 'interrupted' : 'idle',
      ),
    );
  }

  if (type == 'deck:error') {
    final message = event['error']?.toString() ?? 'Agent error';
    rows.add(
      ChatRecord({
        'id': _recordId('error'),
        'kind': 'bubble',
        'cls': 'error',
        'text': message,
      }),
    );
    return ChatReduction(
      records: rows,
      agentState: agent.copyWith(busy: false, status: 'error'),
    );
  }

  if (type == 'deck:closed') {
    return ChatReduction(
      records: rows,
      agentState: agent.copyWith(
        connected: false,
        busy: false,
        status: 'disconnected',
      ),
    );
  }

  return ChatReduction(records: rows, agentState: agent);
}

void _appendStream(List<ChatRecord> rows, String text) {
  if (rows.isNotEmpty &&
      rows.last.raw['kind'] == 'bubble' &&
      rows.last.raw['cls'] == 'assistant' &&
      rows.last.raw['streaming'] == true) {
    rows[rows.length - 1] = ChatRecord({
      ...rows.last.raw,
      'text': '${rows.last.raw['text'] ?? ''}$text',
    });
    return;
  }
  rows.add(
    ChatRecord({
      'id': _recordId('assistant'),
      'kind': 'bubble',
      'cls': 'assistant',
      'text': text,
      'streaming': true,
    }),
  );
}

void _finalizeAssistant(List<ChatRecord> rows, String text, String? model) {
  if (rows.isNotEmpty &&
      rows.last.raw['kind'] == 'bubble' &&
      rows.last.raw['cls'] == 'assistant' &&
      rows.last.raw['streaming'] == true) {
    rows[rows.length - 1] = ChatRecord({
      ...rows.last.raw,
      'text': text,
      'streaming': false,
      ...model == null ? const {} : {'model': model},
    });
    return;
  }
  if (rows.isNotEmpty &&
      rows.last.raw['kind'] == 'bubble' &&
      rows.last.raw['cls'] == 'assistant' &&
      rows.last.raw['text'] == text) {
    return;
  }
  rows.add(
    ChatRecord({
      'id': _recordId('assistant'),
      'kind': 'bubble',
      'cls': 'assistant',
      'text': text,
      'streaming': false,
      ...model == null ? const {} : {'model': model},
    }),
  );
}

void _addTool(List<ChatRecord> rows, Map<String, Object?> block) {
  final toolId = block['id']?.toString() ?? _recordId('tool');
  if (rows.any((row) => row.raw['toolId'] == toolId)) return;
  rows.add(
    ChatRecord({
      'id': toolId,
      'kind': 'tool',
      'toolId': toolId,
      'name': block['name']?.toString() ?? 'Tool',
      'input': block['input'],
      'status': 'pending',
      'resultText': '',
    }),
  );
}

void _completeTool(
  List<ChatRecord> rows,
  String toolId,
  bool isError,
  String result,
) {
  final index = rows.indexWhere((row) => row.raw['toolId'] == toolId);
  if (index < 0) return;
  rows[index] = ChatRecord({
    ...rows[index].raw,
    'status': isError ? 'error' : 'done',
    'resultText': result,
  });
}

String _textValue(Object? value) {
  if (value == null) return '';
  if (value is String) return value;
  if (value is List) {
    return value.map(_textValue).where((text) => text.isNotEmpty).join('\n');
  }
  if (value is Map) return value['text']?.toString() ?? value.toString();
  return value.toString();
}
