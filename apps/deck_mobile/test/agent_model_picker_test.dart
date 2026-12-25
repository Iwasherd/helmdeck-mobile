import 'package:deck_mobile/src/agent_model_picker.dart';
import 'package:deck_mobile/src/app_state.dart';
import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late _Client client;
  late _State state;

  setUp(() {
    client = _Client();
    state = _State(client);
  });
  tearDown(() => state.dispose());

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (_, _) => AgentModelButton(state: state),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('choose-agent-model')));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'loads engine catalog and saves selection through real app state',
    (tester) async {
      await open(tester);
      expect(client.calls.first.$1, 'engine.models');
      expect(client.calls.first.$2, {'projectId': 'p', 'engine': 'codex'});
      expect(
        find.textContaining('Shared by all Codex projects'),
        findsOneWidget,
      );
      expect(find.text('Better model'), findsOneWidget);
      await tester.tap(find.text('Better model'));
      await tester.pumpAndSettle();
      expect(client.calls.last.$1, 'model.set');
      expect(client.calls.last.$2, {
        'projectId': 'p',
        'engine': 'codex',
        'model': 'better',
      });
      expect(state.computer.activeProject!.selectedModel, 'better');
      expect(find.text('better'), findsOneWidget);
    },
  );

  testWidgets('search filters models and default sends an empty id', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'no match');
    await tester.pump();
    expect(find.text('Better model'), findsNothing);
    await tester.tap(find.text('Default'));
    await tester.pumpAndSettle();
    expect(client.calls.last.$2['model'], '');
    expect(state.computer.activeProject!.selectedModel, '');
  });

  testWidgets('Claude selection uses its own catalog and saved model', (
    tester,
  ) async {
    state.computer.projects = [
      const RemoteProject(
        id: 'p',
        name: 'Project',
        dir: '/p',
        engine: 'claude',
        model: 'old-claude',
        codexModel: 'old-codex',
      ),
    ];
    await open(tester);
    expect(client.calls.first.$2['engine'], 'claude');
    expect(find.text('Claude Code model'), findsOneWidget);
    // The button under the sheet and the current choice inside it.
    expect(find.text('old-claude'), findsNWidgets(2));
    expect(find.text('old-codex'), findsNothing);
    await tester.tap(find.text('Better model'));
    await tester.pumpAndSettle();
    expect(client.calls.last.$2['engine'], 'claude');
    expect(state.computer.activeProject!.selectedModel, 'better');
  });

  testWidgets('disconnect while picking disables model mutations', (
    tester,
  ) async {
    await open(tester);
    client.connected = false;
    state.refreshUi();
    await tester.pumpAndSettle();
    expect(find.text('Computer offline'), findsOneWidget);
    await tester.tap(find.text('Better model'));
    await tester.pump();
    expect(client.calls.where((call) => call.$1 == 'model.set'), isEmpty);
  });

  testWidgets('unsupported Desktop shows actionable error and retries', (
    tester,
  ) async {
    client.error = 'Unsupported remote method: engine.models';
    await open(tester);
    expect(
      find.textContaining('Update and restart Helmdeck Desktop'),
      findsOneWidget,
    );
    expect(find.text('Default'), findsNothing);
    client.error = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Better model'), findsOneWidget);
  });

  testWidgets('failed save retains previous model and allows retry', (
    tester,
  ) async {
    await open(tester);
    client.error = 'Model change failed';
    await tester.tap(find.text('Better model'));
    await tester.pumpAndSettle();
    expect(find.text('Model change failed'), findsOneWidget);
    expect(state.computer.activeProject!.selectedModel, 'old');
    client.error = null;
    await tester.tap(find.text('Better model'));
    await tester.pumpAndSettle();
    expect(state.computer.activeProject!.selectedModel, 'better');
  });

  testWidgets('disables button offline and while answering', (tester) async {
    await tester.pumpWidget(MaterialApp(home: AgentModelButton(state: state)));
    state.computer.chatFor('p').agentState = const RemoteAgentState(busy: true);
    await tester.pumpWidget(MaterialApp(home: AgentModelButton(state: state)));
    expect(
      tester.widget<CupertinoButton>(find.byType(CupertinoButton)).onPressed,
      isNull,
    );
    state.computer.chatFor('p').agentState = const RemoteAgentState();
    client.connected = false;
    await tester.pumpWidget(MaterialApp(home: AgentModelButton(state: state)));
    expect(
      tester.widget<CupertinoButton>(find.byType(CupertinoButton)).onPressed,
      isNull,
    );
  });

  testWidgets('rejects an engine change while the sheet is open', (
    tester,
  ) async {
    await open(tester);
    state.computer.projects = [
      const RemoteProject(
        id: 'p',
        name: 'Project',
        dir: '/p',
        engine: 'claude',
      ),
    ];
    state.refreshUi();
    await tester.pumpAndSettle();
    expect(find.textContaining('Agent changed.'), findsOneWidget);
    await tester.tap(find.text('Better model'));
    await tester.pump();
    expect(client.calls.where((call) => call.$1 == 'model.set'), isEmpty);
  });

  testWidgets(
    'selection stays on the original computer/project after navigation',
    (tester) async {
      await open(tester);
      state.showOther = true;
      state.refreshUi();
      await tester.pump();
      await tester.tap(find.text('Better model'));
      await tester.pumpAndSettle();
      expect(state.computer.activeProject!.selectedModel, 'better');
      expect(state.other.activeProject!.selectedModel, 'other');
    },
  );

  testWidgets(
    'empty catalog still exposes default and preserves current selection',
    (tester) async {
      client.models = [];
      await open(tester);
      expect(find.textContaining('No models returned'), findsOneWidget);
      // The button under the sheet and the current choice inside it.
      expect(find.text('old'), findsNWidgets(2));
      expect(find.text('Default'), findsOneWidget);
    },
  );
}

RemoteComputerSession _computer(String id, _Client client, String model) {
  return RemoteComputerSession(
      profile: StoredComputer(
        name: id,
        credentials: RemoteCredentials(
          relayUrl: 'https://relay.test',
          desktopId: id,
          deviceId: 'phone',
          deviceSecret: 'secret',
        ),
      ),
      client: client,
    )
    ..connection = const RemoteConnectionState(RemoteConnectionPhase.connected)
    ..activeProjectId = 'p'
    ..projects = [
      RemoteProject(
        id: 'p',
        name: 'Project',
        dir: '/p',
        engine: 'codex',
        codexModel: model,
      ),
    ];
}

class _State extends DeckMobileState {
  _State(_Client client)
    : computer = _computer('Mac', client, 'old'),
      other = _computer('Other Mac', _Client(), 'other');
  final RemoteComputerSession computer;
  final RemoteComputerSession other;
  bool showOther = false;

  void refreshUi() => notifyListeners();
  @override
  RemoteComputerSession get activeComputer => showOther ? other : computer;
  @override
  RemoteProject? get activeProject => activeComputer.activeProject;
  @override
  RemoteChatState get activeChat => activeComputer.chatFor('p');
}

class _Client extends DeckRemoteClient {
  _Client() {
    connected = true;
  }
  String? error;
  List<JsonMap> models = [
    {'id': 'better', 'name': 'Better model'},
  ];
  final calls = <(String, JsonMap)>[];

  @override
  Future<Object?> rpc(String method, [JsonMap params = const {}]) async {
    calls.add((method, params));
    if (error != null) throw StateError(error!);
    if (method == 'engine.models') return models;
    return {
      'projects': [
        {
          'id': params['projectId'],
          'name': 'Project',
          'dir': '/p',
          'engine': params['engine'],
          'model': params['model'],
          'codexModel': params['model'],
        },
      ],
    };
  }
}
