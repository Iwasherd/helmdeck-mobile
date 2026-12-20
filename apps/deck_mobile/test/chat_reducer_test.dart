import 'package:deck_mobile/src/chat_reducer.dart';
import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reduces remote user, stream, and result events', () {
    var reduction = reduceChatEvent(const [], const RemoteAgentState(), {
      'type': 'deck:remote-user',
      'text': 'Hello',
      'clientMessageId': 'message-1',
    });
    expect(reduction.records.single.raw['text'], 'Hello');
    expect(reduction.agentState.busy, true);

    reduction = reduceChatEvent(reduction.records, reduction.agentState, {
      'type': 'stream_event',
      'event': {
        'type': 'content_block_delta',
        'delta': {'type': 'text_delta', 'text': 'Hi'},
      },
    });
    reduction = reduceChatEvent(reduction.records, reduction.agentState, {
      'type': 'stream_event',
      'event': {
        'type': 'content_block_delta',
        'delta': {'type': 'text_delta', 'text': ' there'},
      },
    });
    expect(reduction.records.last.raw['text'], 'Hi there');
    expect(reduction.records.last.raw['streaming'], true);

    reduction = reduceChatEvent(reduction.records, reduction.agentState, {
      'type': 'result',
      'subtype': 'success',
    });
    expect(reduction.records.last.raw['streaming'], false);
    expect(reduction.agentState.busy, false);
    expect(reduction.agentState.status, 'idle');
  });

  test('tracks tool calls and results', () {
    var reduction = reduceChatEvent(const [], const RemoteAgentState(), {
      'type': 'assistant',
      'message': {
        'content': [
          {
            'type': 'tool_use',
            'id': 'tool-1',
            'name': 'Read',
            'input': {'file_path': 'README.md'},
          },
        ],
      },
    });
    expect(reduction.records.single.kind, 'tool');
    expect(reduction.records.single.raw['status'], 'pending');

    reduction = reduceChatEvent(reduction.records, reduction.agentState, {
      'type': 'user',
      'message': {
        'content': [
          {
            'type': 'tool_result',
            'tool_use_id': 'tool-1',
            'content': 'done',
            'is_error': false,
          },
        ],
      },
    });
    expect(reduction.records.single.raw['status'], 'done');
    expect(reduction.records.single.raw['resultText'], 'done');
  });

  test(
    'turn completion clears a pending tool when its result event was lost',
    () {
      var reduction = reduceChatEvent(const [], const RemoteAgentState(), {
        'type': 'assistant',
        'message': {
          'content': [
            {
              'type': 'tool_use',
              'id': 'tool-1',
              'name': 'Bash',
              'input': {'command': './setup.sh'},
            },
          ],
        },
      });
      expect(reduction.records.single.raw['status'], 'pending');

      reduction = reduceChatEvent(reduction.records, reduction.agentState, {
        'type': 'result',
        'subtype': 'success',
      });

      expect(reduction.records.single.raw['status'], 'done');
      expect(reduction.agentState.busy, false);
    },
  );
}
