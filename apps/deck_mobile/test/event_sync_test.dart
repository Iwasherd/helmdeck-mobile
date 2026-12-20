import 'dart:convert';
import 'dart:io';

import 'package:deck_mobile/src/app_state.dart';
import 'package:deck_mobile/src/event_cursor_store.dart';
import 'package:deck_mobile/src/outbox_store.dart';
import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('catches up desktop events after the snapshot cursor', () async {
    final root = await Directory.systemTemp.createTemp('deck-event-sync-');
    addTearDown(() => root.delete(recursive: true));
    const credentials = RemoteCredentials(
      relayUrl: 'wss://relay.test',
      desktopId: 'desktop-1',
      deviceId: 'phone-1',
      deviceSecret: 'secret',
    );
    FlutterSecureStorage.setMockInitialValues({
      'deck.remote.computers.v2': jsonEncode({
        'activeComputerId': credentials.desktopId,
        'computers': [
          {'name': 'Test Mac', 'credentials': credentials.toJson()},
        ],
      }),
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final client = _EventSyncClient();
    final state = DeckMobileState(
      clientFactory: () => client,
      outbox: OutboxStore(directoryProvider: () async => root),
      eventCursors: EventCursorStore(directoryProvider: () async => root),
    );
    addTearDown(state.dispose);

    await state.restore();
    await _waitUntil(
      () => client.acknowledgedSequences.contains(3),
      debug: () =>
          'acks=${client.acknowledgedSequences} '
          'sync=${client.syncAfterSequences} '
          'computers=${state.computers.length} '
          'connected=${state.computerConnected} '
          'error=${state.activeComputer?.error} '
          'sequence=${state.activeChat?.eventSequence}',
    );

    expect(state.activeChat?.eventSequence, 3);
    expect(
      state.activeChat?.records.any(
        (record) =>
            record.raw['cls'] == 'assistant' &&
            record.raw['text'] == 'Recovered reply',
      ),
      isTrue,
    );
    expect(client.syncAfterSequences, contains(1));
  });
}

Future<void> _waitUntil(
  bool Function() condition, {
  required String Function() debug,
}) async {
  for (var attempt = 0; attempt < 100; attempt += 1) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Timed out waiting for remote event catch-up: ${debug()}');
}

class _EventSyncClient extends DeckRemoteClient {
  final List<int> acknowledgedSequences = [];
  final List<int> syncAfterSequences = [];

  @override
  Future<void> connect(
    RemoteCredentials credentials, {
    String userAgent = 'HelmdeckMobile Flutter',
  }) async {
    connected = true;
  }

  @override
  Future<RemoteComputerInfo> computerInfo() async => const RemoteComputerInfo(
    name: 'Test Mac',
    version: 'test',
    platform: 'macos',
  );

  @override
  Future<List<RemoteProject>> listProjects() async => [
    const RemoteProject(
      id: 'project-1',
      name: 'Project',
      dir: '/tmp/project',
      agentState: RemoteAgentState(
        connected: true,
        busy: true,
        status: 'responding',
      ),
    ),
  ];

  @override
  Future<JsonMap> projectSnapshot(String projectId) async => {
    'project': {
      'id': projectId,
      'name': 'Project',
      'dir': '/tmp/project',
      'agentState': {'connected': true, 'busy': true, 'status': 'responding'},
    },
    'agentState': {'connected': true, 'busy': true, 'status': 'responding'},
    'chatRecords': [
      {'id': 'user-1', 'kind': 'bubble', 'cls': 'user', 'text': 'Hello'},
    ],
    'chatNextCursor': null,
    'chatTotal': 1,
    'pendingQuestions': const [],
    'eventSequence': 1,
  };

  @override
  Future<JsonMap> syncEvents(
    String projectId, {
    required int afterSequence,
    int limit = 500,
  }) async {
    syncAfterSequences.add(afterSequence);
    if (afterSequence >= 3) {
      return {
        'events': const [],
        'headSequence': 3,
        'resetRequired': false,
        'hasMore': false,
      };
    }
    return {
      'events': [
        {
          'projectId': projectId,
          'event': 'session:event',
          'sequence': 2,
          'eventId': '$projectId:2',
          'data': {
            'type': 'assistant',
            'message': {
              'content': [
                {'type': 'text', 'text': 'Recovered reply'},
              ],
            },
          },
        },
        {
          'projectId': projectId,
          'event': 'session:event',
          'sequence': 3,
          'eventId': '$projectId:3',
          'data': {'type': 'result', 'subtype': 'success'},
        },
      ],
      'headSequence': 3,
      'resetRequired': false,
      'hasMore': false,
    };
  }

  @override
  Future<void> acknowledgeEvents(String projectId, int sequence) async {
    acknowledgedSequences.add(sequence);
  }

  @override
  Future<void> close() async {
    connected = false;
  }
}
