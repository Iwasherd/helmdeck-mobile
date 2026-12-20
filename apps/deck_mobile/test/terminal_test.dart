import 'dart:async';

import 'package:deck_mobile/src/app_state.dart';
import 'package:deck_mobile/src/home_screen.dart';
import 'package:deck_mobile/src/terminal_session.dart';
import 'package:deck_mobile/src/terminal_view.dart';
import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late _TerminalClient client;
  late RemoteTerminalSession session;

  setUp(() {
    client = _TerminalClient();
    session = RemoteTerminalSession(client: client, projectId: 'project-1');
  });
  tearDown(() async {
    session.dispose();
    await client.disposeStreams();
  });

  testWidgets(
    'Terminal tab opens only when selected and survives Chat switch',
    (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = _TerminalHomeState(client);
      await tester.pumpWidget(
        MaterialApp(
          home: AnimatedBuilder(
            animation: state,
            builder: (context, _) => HomeScreen(state: state),
          ),
        ),
      );
      await tester.pump();
      expect(client.calls.where((call) => call.$1 == 'term.open'), isEmpty);
      await tester.tap(
        find.descendant(
          of: find.byType(CupertinoTabBar),
          matching: find.text('Terminal'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byType(ProjectTerminalView), findsOneWidget);
      expect(
        client.calls.where((call) => call.$1 == 'term.open'),
        hasLength(1),
      );
      client.output('project-1', 'saved output');
      await tester.tap(
        find.descendant(
          of: find.byType(CupertinoTabBar),
          matching: find.text('Chat'),
        ),
      );
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(CupertinoTabBar),
          matching: find.text('Terminal'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        client.calls.where((call) => call.$1 == 'term.open'),
        hasLength(1),
      );
      expect(
        state.computer.terminalFor('project-1').terminal.buffer.getText(),
        contains('saved output'),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      state.computer.disposeTerminals();
      state.dispose();
    },
  );

  testWidgets('opens on demand, renders ANSI output and resizes the PTY', (
    tester,
  ) async {
    expect(client.calls, isEmpty);
    await tester.pumpWidget(_screen(session));
    await tester.pump(const Duration(milliseconds: 150));
    expect(client.calls.first.$1, 'term.open');
    expect(client.calls.first.$2['projectId'], 'project-1');
    expect(session.canInput, isTrue);

    client.output('project-1', '\x1b[32mhello\x1b[0m\r\n');
    client.output('other-project', 'wrong output');
    expect(session.terminal.buffer.getText(), contains('hello'));
    expect(session.terminal.buffer.getText(), isNot(contains('wrong output')));
    expect(session.terminal.buffer.getText(), isNot(contains('\x1b')));

    session.terminal.resize(42, 12);
    await tester.pump(const Duration(milliseconds: 150));
    expect(client.calls.last.$1, 'term.resize');
    expect(client.calls.last.$2, {
      'projectId': 'project-1',
      'cols': 42,
      'rows': 12,
    });

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    client.output('project-1', 'background output\r\n');
    await tester.pumpWidget(_screen(session));
    await tester.pump(const Duration(milliseconds: 150));
    expect(client.calls.where((call) => call.$1 == 'term.open'), hasLength(1));
    expect(client.calls.where((call) => call.$1 == 'term.detach'), isEmpty);
    expect(session.terminal.buffer.getText(), contains('background output'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone keyboard, Enter and control keys send terminal input', (
    tester,
  ) async {
    await tester.pumpWidget(_screen(session));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.byTooltip('Toggle keyboard'));
    await tester.pump();
    expect(tester.testTextInput.isRegistered, isTrue);
    final prefix = tester.testTextInput.editingState!['text'] as String;
    tester.testTextInput.enterText('${prefix}pwd');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 20));
    expect(client.input.join(), 'pwd\r');

    await tester.tap(find.text('Ctrl+C'));
    await tester.tap(find.text('Tab'));
    await tester.tap(find.byTooltip('Previous command'));
    await tester.pump(const Duration(milliseconds: 20));
    expect(client.input.join(), 'pwd\r\x03\t\x1b[A');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('orders input while an earlier RPC is awaiting acknowledgement', (
    tester,
  ) async {
    await session.open();
    final firstInput = Completer<Object?>();
    client.inputResponse = firstInput;
    session.sendInput('echo ');
    await tester.pump(const Duration(milliseconds: 20));
    session.sendInput('hello');
    session.sendInput('\r');
    await tester.pump(const Duration(milliseconds: 20));
    expect(client.input, ['echo ']);
    client.inputResponse = null;
    firstInput.complete({'ok': true});
    await tester.pump();
    expect(client.input, ['echo ', 'hello\r']);
    await tester.pump(const Duration(milliseconds: 150));
  });

  testWidgets('drops unsent input on disconnect and reattaches without replay', (
    tester,
  ) async {
    session.setVisible(true);
    await tester.pump(const Duration(milliseconds: 150));
    final pending = Completer<Object?>();
    client.inputResponse = pending;
    session.sendInput('pwd\r');
    await tester.pump(const Duration(milliseconds: 20));
    session.sendInput('must not run\r');
    client.connection(false);
    expect(session.canInput, isFalse);
    session.sendInput('offline input\r');
    client.inputResponse = null;
    await tester.runAsync(() async {
      client.connection(true);
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump(const Duration(milliseconds: 150));
    pending.completeError(StateError('Connection closed'));
    await tester.pump();
    expect(
      session.canInput,
      isTrue,
      reason:
          'opened=${session.opened} opening=${session.opening} error=${session.error} calls=${client.calls}',
    );
    expect(session.error, isEmpty);
    expect(client.input, ['pwd\r']);
    expect(client.calls.where((call) => call.$1 == 'term.open'), hasLength(2));
    session.sendInput('new command\r');
    await tester.pump(const Duration(milliseconds: 20));
    expect(client.input, ['pwd\r', 'new command\r']);
  });

  testWidgets('failed acknowledgement stops queued input until manual reopen', (
    tester,
  ) async {
    await session.open();
    final pending = Completer<Object?>();
    client.inputResponse = pending;
    session.sendInput('pwd\r');
    await tester.pump(const Duration(milliseconds: 20));
    session.sendInput('must not run\r');
    pending.completeError(StateError('RPC timed out'));
    await tester.pump(const Duration(milliseconds: 20));
    expect(session.canInput, isFalse);
    expect(session.error, contains('Input was not confirmed'));
    client.inputResponse = null;
    await session.open();
    await tester.pump(const Duration(milliseconds: 150));
    expect(client.input, ['pwd\r']);
  });

  testWidgets('exit during open cannot be overwritten by a late RPC result', (
    tester,
  ) async {
    final pending = Completer<Object?>();
    client.openResponse = pending;
    final opening = session.open();
    client.eventController.add(
      const RemoteEvent(projectId: 'project-1', event: 'term:exit', data: 7),
    );
    pending.complete({'attached': false});
    await opening;
    expect(session.opened, isFalse);
    expect(session.exitCode, 7);
    expect(
      session.terminal.buffer.getText(),
      contains('Session ended, code 7'),
    );
    client.openResponse = null;
    await session.open();
    await tester.pump(const Duration(milliseconds: 150));
    expect(session.canInput, isTrue);
  });

  testWidgets(
    'shows open errors and allows retry without an unhandled future',
    (tester) async {
      client.openResponse = Completer<Object?>();
      await tester.pumpWidget(_screen(session));
      client.openResponse!.completeError(
        StateError('Missing scope: terminal:use'),
      );
      await tester.pump();
      expect(find.text('Missing scope: terminal:use'), findsOneWidget);
      expect(session.canInput, isFalse);
      client.openResponse = null;
      await tester.tap(find.text('Open terminal'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(session.canInput, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('isolates the same project ID on different computers', (
    tester,
  ) async {
    RemoteComputerSession computer(String id, DeckRemoteClient remote) =>
        RemoteComputerSession(
          client: remote,
          profile: StoredComputer(
            name: id,
            credentials: RemoteCredentials(
              desktopId: id,
              deviceId: 'phone',
              deviceSecret: 'secret',
              relayUrl: 'https://relay.test',
            ),
          ),
        );
    final otherClient = _TerminalClient();
    final first = computer('first', client);
    final second = computer('second', otherClient);
    final firstTerminal = first.terminalFor('same-id');
    final secondTerminal = second.terminalFor('same-id');
    await firstTerminal.open();
    await secondTerminal.open();
    client.output('same-id', 'first only');
    otherClient.output('same-id', 'second only');
    expect(firstTerminal.terminal.buffer.getText(), contains('first only'));
    expect(
      firstTerminal.terminal.buffer.getText(),
      isNot(contains('second only')),
    );
    expect(secondTerminal.terminal.buffer.getText(), contains('second only'));
    expect(first.terminalFor('same-id'), same(firstTerminal));
    first.disposeTerminals();
    second.disposeTerminals();
    await otherClient.disposeStreams();
  });
}

Widget _screen(RemoteTerminalSession session) => MaterialApp(
  home: Scaffold(body: ProjectTerminalView(session: session)),
);

class _TerminalHomeState extends DeckMobileState {
  _TerminalHomeState(DeckRemoteClient client)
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
      const RemoteProject(id: 'project-1', name: 'Project', dir: '/tmp'),
    ];
    computer.activeProjectId = 'project-1';
    activeComputerId = computer.id;
  }

  final RemoteComputerSession computer;
  @override
  RemoteComputerSession get activeComputer => computer;
}

class _TerminalClient extends DeckRemoteClient {
  _TerminalClient() {
    connected = true;
  }

  final eventController = StreamController<RemoteEvent>.broadcast(sync: true);
  final connectionController =
      StreamController<RemoteConnectionState>.broadcast(sync: true);
  final calls = <(String, JsonMap)>[];
  final input = <String>[];
  Completer<Object?>? inputResponse;
  Completer<Object?>? openResponse;

  @override
  Stream<RemoteEvent> get events => eventController.stream;
  @override
  Stream<RemoteConnectionState> get connectionStates =>
      connectionController.stream;

  @override
  Future<Object?> rpc(String method, [JsonMap params = const {}]) async {
    calls.add((method, params));
    if (method == 'term.open' && openResponse != null) {
      return openResponse!.future;
    }
    if (method == 'term.input') {
      input.add(params['data'] as String);
      if (inputResponse != null) return inputResponse!.future;
    }
    return {'ok': true};
  }

  void output(String projectId, String data) => eventController.add(
    RemoteEvent(projectId: projectId, event: 'term:data', data: data),
  );

  void connection(bool value) {
    connected = value;
    connectionController.add(
      RemoteConnectionState(
        value
            ? RemoteConnectionPhase.connected
            : RemoteConnectionPhase.disconnected,
      ),
    );
  }

  Future<void> disposeStreams() async {
    await eventController.close();
    await connectionController.close();
  }
}
