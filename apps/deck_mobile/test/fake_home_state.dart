import 'dart:async';

import 'package:deck_mobile/src/app_state.dart';
import 'package:deck_mobile/src/outbox_store.dart';
import 'package:deck_remote_core/deck_remote_core.dart';

/// A connected computer with one project; every RPC goes to [onRpc].
class FakeHomeState extends DeckMobileState {
  FakeHomeState(this.client, {RemoteProject? project, super.clock})
    : computer = RemoteComputerSession(
        client: client,
        profile: const StoredComputer(
          name: 'Test Mac',
          credentials: RemoteCredentials(
            desktopId: 'desktop-1',
            deviceId: 'phone',
            deviceSecret: 'secret',
            relayUrl: 'https://relay.test',
          ),
        ),
      ) {
    computer.connection = const RemoteConnectionState(
      RemoteConnectionPhase.connected,
    );
    computer.projects = [
      project ??
          const RemoteProject(
            id: 'project-1',
            name: 'Project',
            dir: '/tmp',
            engine: 'codex',
          ),
    ];
    computer.activeProjectId = computer.projects.first.id;
    activeComputerId = computer.id;
    computer.chatFor(computer.projects.first.id).agentState =
        const RemoteAgentState(connected: true, status: 'idle');
  }

  final FakeClient client;
  final RemoteComputerSession computer;

  RemoteChatState get chat => computer.chatFor(computer.projects.first.id);

  void setBoard(List<JsonMap> tasks, {String current = ''}) {
    chat.board = RemoteTaskBoard.fromJson({
      'tasks': tasks,
      'currentTaskId': current,
    });
    notifyListeners();
  }

  @override
  RemoteComputerSession get activeComputer => computer;

  /// Messages (text, taskId); they stay in the outbox, as on a slow network.
  final sent = <(String, String)>[];

  @override
  List<QueuedMessage> get activeOutbox => [
    for (final (text, taskId) in sent)
      QueuedMessage(
        id: text,
        computerId: computer.id,
        projectId: computer.projects.first.id,
        text: text,
        attachments: const [],
        createdAt: DateTime(2026),
        taskId: taskId,
      ),
  ];

  @override
  Future<void> enqueueMessage(
    String text,
    List<AttachmentDraft> attachments, {
    String taskId = '',
  }) async {
    sent.add((text, taskId));
    notifyListeners();
  }
}

class FakeClient extends DeckRemoteClient {
  FakeClient(this.onRpc) {
    connected = true;
  }

  final Object? Function(String method, JsonMap params) onRpc;
  final calls = <(String, JsonMap)>[];

  @override
  Future<Object?> rpc(String method, [JsonMap params = const {}]) async {
    calls.add((method, params));
    return onRpc(method, params);
  }
}

JsonMap taskJson({
  String id = 't1',
  String key = 'ABC-1',
  String title = 'Bank filter',
  int step = 0,
  String state = 'active',
  bool pinned = false,
  int messageCount = 0,
  List<String> steps = const ['Analyze', 'Implement', 'Close'],
  String summary = 'The API is ready.',
}) => {
  'id': id,
  'key': key,
  'title': title,
  'step': step,
  'state': state,
  'pinned': pinned,
  'steps': steps,
  'summary': summary,
  'url': 'https://tracker.test/$key',
  'messageCount': messageCount,
};
