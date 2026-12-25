import 'dart:async';
import 'dart:io';

import 'package:deck_mobile/src/app_state.dart';
import 'package:deck_mobile/src/agent_engine_picker.dart';
import 'package:deck_mobile/src/deck_dictation.dart';
import 'package:deck_mobile/src/message_composer.dart';
import 'package:deck_mobile/src/outbox_store.dart';
import 'package:deck_mobile/src/pairing_screen.dart';
import 'package:deck_mobile/src/project_actions.dart';
import 'package:deck_mobile/src/usage_view.dart';
import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

void main() {
  testWidgets('renders pairing screen', (tester) async {
    final state = DeckMobileState();
    addTearDown(state.dispose);

    await tester.pumpWidget(MaterialApp(home: PairingScreen(state: state)));

    expect(find.text('Add computer'), findsOneWidget);
    expect(find.text('Connect to Helmdeck'), findsOneWidget);
    expect(find.text('Scan pairing QR'), findsOneWidget);
    expect(find.text('Paste pairing payload'), findsOneWidget);
  });

  testWidgets('opens project creation after closing the projects sheet', (
    tester,
  ) async {
    final state = DeckMobileState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (pageContext) => Scaffold(
            body: FilledButton(
              onPressed: () => showModalBottomSheet<void>(
                context: pageContext,
                builder: (sheetContext) => FilledButton(
                  onPressed: () async {
                    Navigator.pop(sheetContext);
                    if (!pageContext.mounted) return;
                    await showProjectCreateMenu(pageContext, state);
                  },
                  child: const Text('Create from projects'),
                ),
              ),
              child: const Text('Open projects'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open projects'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create from projects'));
    await tester.pumpAndSettle();
    expect(find.text('New project'), findsOneWidget);

    await tester.tap(find.text('New project'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Project name'), findsOneWidget);
    expect(find.text('~/Projects/project-name'), findsOneWidget);
    expect(find.text('Create'), findsOneWidget);
  });

  testWidgets('opens the attachment popover from the composer', (tester) async {
    final state = DeckMobileState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MessageComposer(state: state)),
      ),
    );

    expect(
      find.bySemanticsLabel(
        RegExp(r'Dictation .*tap to start, long press to choose language'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byIcon(CupertinoIcons.plus));
    await tester.pumpAndSettle();

    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Video'), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);
  });

  testWidgets('records a video and sends it as an attachment', (tester) async {
    final directory = Directory.systemTemp.createTempSync('record-test-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final clip = File('${directory.path}/recorded.MOV')
      ..writeAsBytesSync(List.filled(64, 7));
    final picker = _FakePicker(XFile(clip.path));
    final state = _ComposerState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          // The menu opens above the composer, so keep it at the bottom.
          body: Align(
            alignment: Alignment.bottomCenter,
            child: MessageComposer(state: state, picker: picker),
          ),
        ),
      ),
    );

    await tester.tap(find.byIcon(CupertinoIcons.plus));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Video'));
      // Reading the file size and header needs real time.
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(picker.source, ImageSource.camera);
    expect(picker.maxDuration, greaterThan(const Duration(hours: 1)));
    expect(find.text('recorded.MOV'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.videocam), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('send-message')));
    await tester.pumpAndSettle();
    final sent = state.sentAttachments.single;
    expect(sent.mediaType, 'video/quicktime');
    expect(sent.size, 64);
    expect(sent.sourcePath, clip.path);
    expect(sent.deleteSourceAfterCopy, isTrue);
  });

  testWidgets('explains why the video camera did not open', (tester) async {
    final state = _ComposerState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          // The menu opens above the composer, so keep it at the bottom.
          body: Align(
            alignment: Alignment.bottomCenter,
            child: MessageComposer(state: state, picker: _FakePicker(null)),
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(CupertinoIcons.plus));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Video'));
    await tester.pumpAndSettle();
    expect(find.text('The user did not allow camera access.'), findsOneWidget);
  });

  testWidgets('send stops dictation and waits for its final text', (
    tester,
  ) async {
    final engine = _FakeDictation();
    final state = _ComposerState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageComposer(state: state, dictation: engine),
        ),
      ),
    );

    await tester.tap(
      find.bySemanticsLabel(
        RegExp(r'Dictation .*tap to start, long press to choose language'),
      ),
    );
    await tester.pump();
    engine.update('hello', 'ready');
    await tester.pump();

    expect(find.bySemanticsLabel('Stop dictation'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.arrow_up), findsOneWidget);
    final sendButton = tester.widget<CupertinoButton>(
      find.byKey(const ValueKey('send-message')),
    );
    sendButton.onPressed!();
    await tester.pump();

    expect(engine.stopInvoked, isTrue);
    expect(state.sentText, isNull);
    engine.finish('hello there');
    await tester.pumpAndSettle();

    expect(state.sentText, 'hello there');
    expect(find.bySemanticsLabel('Stop dictation'), findsNothing);
  });

  testWidgets('chooses an agent and context transfer mode', (tester) async {
    AgentEngineChoice? choice;
    const project = RemoteProject(
      id: 'project-1',
      name: 'mobile',
      dir: '/tmp/mobile',
      engine: 'codex',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                choice = await showAgentEnginePicker(context, project);
              },
              child: const Text('Agent'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Agent'));
    await tester.pumpAndSettle();
    expect(find.text('Codex'), findsOneWidget);
    expect(find.text('Claude Code'), findsOneWidget);

    await tester.tap(find.text('Claude Code'));
    await tester.pumpAndSettle();
    expect(find.text('Full transfer'), findsOneWidget);
    expect(find.text('Silent transfer'), findsOneWidget);
    expect(find.text('Fresh start'), findsOneWidget);

    await tester.tap(find.text('Silent transfer'));
    await tester.pumpAndSettle();
    expect(choice?.engine, 'claude');
    expect(choice?.mode, RemoteEngineSwitchMode.silent);
  });

  testWidgets('agent picker offers only connected providers', (tester) async {
    const disconnected = 'Not connected · open Integrations on the computer';
    const project = RemoteProject(id: 'p', name: 'Deck', dir: '/work/deck');
    const states = {
      'codex': 'active',
      'claude': 'attention',
      'grok': 'active',
      'google': 'signed-out',
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () => showAgentEnginePicker(
              context,
              project,
              integrationStates: Future.value(states),
            ),
            child: const Text('Agent'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Agent'));
    await tester.pumpAndSettle();
    expect(find.text(disconnected), findsOneWidget);
    await tester.tap(find.text('Google AI'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('Choose agent'), findsOneWidget);
    await tester.tap(find.text('Grok'));
    await tester.pumpAndSettle();
    expect(find.text('Switch to Grok?'), findsOneWidget);
  });

  testWidgets('browses nested remote folders instead of typing a path', (
    tester,
  ) async {
    final state = _DirectoryBrowserState();
    addTearDown(state.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showProjectCreateMenu(context, state),
              child: const Text('Add project'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Add project'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add existing folder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose…'));
    await tester.pumpAndSettle();

    expect(find.text('Choose Folder'), findsOneWidget);
    expect(find.text('Projects'), findsOneWidget);
    await tester.tap(find.text('Projects'));
    await tester.pumpAndSettle();
    expect(find.text('nested'), findsOneWidget);
    await tester.tap(find.text('nested'));
    await tester.pumpAndSettle();
    expect(find.text('~/Projects/nested'), findsOneWidget);

    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(find.text('/Users/test/Projects/nested'), findsOneWidget);
  });

  testWidgets('shows desktop token limits and turn history', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 4200);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    final state = _UsageState();
    addTearDown(state.dispose);

    await tester.pumpWidget(MaterialApp(home: UsageScreen(state: state)));
    await tester.pumpAndSettle();

    expect(find.text('Claude 5-hour'), findsOneWidget);
    expect(find.text('12%'), findsOneWidget);
    expect(find.text('Codex 7-day'), findsOneWidget);
    expect(find.text('9%'), findsOneWidget);
    expect(find.text('Largest driver: mobile'), findsOneWidget);
    expect(find.text('Read'), findsOneWidget);
    expect(
      find.textContaining('Explain the cache reuse warning'),
      findsOneWidget,
    );

    final turn = find.byKey(const ValueKey('usage-turn-turn-1'));
    await tester.tap(turn);
    await tester.pumpAndSettle();
    expect(find.text('What consumed the limit'), findsOneWidget);
    expect(find.textContaining(r'$0.12 added this turn'), findsOneWidget);
    expect(find.textContaining('#1 · User prompt → Read'), findsOneWidget);
    expect(find.textContaining('440 context'), findsWidgets);
    expect(find.textContaining('300 reused'), findsWidgets);
    expect(find.textContaining('40 newly cached'), findsOneWidget);
    expect(find.textContaining('previous tool triggered'), findsOneWidget);
    expect(find.textContaining('Read: /tmp/file.dart'), findsWidgets);
    expect(find.textContaining('auto-compact'), findsOneWidget);
    expect(find.textContaining('Reused context'), findsWidgets);
  });

  test('estimates tool-result tokens when an older desktop omits them', () {
    expect(usageEstimatedToolInputTokens({'result_chars': 52}), 13);
    expect(
      usageEstimatedToolInputTokens({
        'result_chars': 52,
        'estimated_input_tokens': 17,
      }),
      17,
    );
  });
}

class _FakePicker extends ImagePicker {
  _FakePicker(this.video);

  final XFile? video;
  ImageSource? source;
  Duration? maxDuration;

  @override
  Future<XFile?> pickVideo({
    required ImageSource source,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    Duration? maxDuration,
  }) async {
    this.source = source;
    this.maxDuration = maxDuration;
    if (video == null) {
      throw PlatformException(
        code: 'camera_access_denied',
        message: 'The user did not allow camera access.',
      );
    }
    return video;
  }
}

class _ComposerState extends DeckMobileState {
  String? sentText;
  String? sentTaskId;
  List<AttachmentDraft> sentAttachments = [];

  @override
  Future<void> enqueueMessage(
    String text,
    List<AttachmentDraft> attachments, {
    String taskId = '',
  }) async {
    sentTaskId = taskId;
    sentText = text;
    sentAttachments = attachments;
  }
}

class _FakeDictation implements DictationEngine {
  DictationUpdate? onUpdate;
  bool stopInvoked = false;
  Completer<String>? stopped;

  @override
  Future<void> start({
    required String language,
    required DictationUpdate onUpdate,
    required void Function(String message) onError,
  }) async {
    this.onUpdate = onUpdate;
  }

  void update(String text, String status) => onUpdate?.call(text, status);

  @override
  Future<String> stop() {
    stopInvoked = true;
    stopped = Completer<String>();
    return stopped!.future;
  }

  void finish(String text) => stopped?.complete(text);

  @override
  Future<void> cancel() async {}
}

class _DirectoryBrowserState extends DeckMobileState {
  @override
  Future<RemoteDirectoryListing> listDirectories([String path = '']) async {
    const home = '/Users/test';
    if (path.isEmpty) {
      return const RemoteDirectoryListing(
        homePath: home,
        path: home,
        entries: [
          RemoteDirectoryEntry(name: 'Projects', path: '$home/Projects'),
        ],
      );
    }
    if (path == '$home/Projects') {
      return const RemoteDirectoryListing(
        homePath: home,
        path: '$home/Projects',
        parentPath: home,
        entries: [
          RemoteDirectoryEntry(name: 'nested', path: '$home/Projects/nested'),
        ],
      );
    }
    return const RemoteDirectoryListing(
      homePath: home,
      path: '$home/Projects/nested',
      parentPath: '$home/Projects',
      entries: [],
    );
  }
}

class _UsageState extends DeckMobileState {
  _UsageState() {
    _client.connected = true;
    _computer.connection = const RemoteConnectionState(
      RemoteConnectionPhase.connected,
    );
    _computer
      ..projects = const [
        RemoteProject(
          id: 'project-1',
          name: 'mobile',
          dir: '/tmp/mobile',
          engine: 'claude',
        ),
      ]
      ..activeProjectId = 'project-1';
  }

  final _client = DeckRemoteClient();
  late final _computer = RemoteComputerSession(
    profile: const StoredComputer(
      name: 'Test Mac',
      credentials: RemoteCredentials(
        relayUrl: 'wss://relay.test',
        desktopId: 'desktop-1',
        deviceId: 'phone-1',
        deviceSecret: 'secret',
      ),
    ),
    client: _client,
  );

  @override
  RemoteComputerSession get activeComputer => _computer;

  @override
  bool get computerConnected => true;

  @override
  Future<JsonMap> usageDashboard({
    String range = '7',
    String projectId = '',
    String engine = '',
    int limit = 50,
    int offset = 0,
  }) async => {
    'summary': {
      'turns': 1,
      'api_calls': 2,
      'tool_calls': 1,
      'input_tokens': 100,
      'output_tokens': 20,
      'cache_read_tokens': 300,
      'cache_creation_tokens': 40,
      'subagent_tokens': 800,
      'subagent_calls': 2,
      'cost_usd': 0.12,
    },
    'projects': [
      {
        'project_id': 'project-1',
        'project_name': 'mobile',
        'engine': 'claude',
        'turns': 1,
        'tokens': 460,
      },
    ],
    'models': [
      {
        'model': 'claude-opus-5',
        'engine': 'claude',
        'api_calls': 2,
        'tokens': 460,
        'cost_usd': 0.12,
      },
    ],
    'tools': [
      {
        'tool_name': 'Read',
        'calls': 1,
        'result_chars': 1200,
        'output_tokens': 20,
      },
    ],
    'days': [
      {'day': '2026-08-17', 'tokens': 460},
    ],
    'history': [
      {
        'id': 'turn-1',
        'project_name': 'mobile',
        'engine': 'claude',
        'model': 'claude-opus-5',
        'started_at': 1786953600000,
        'prompt_preview': 'Explain the cache reuse warning and fix it.',
        'input_tokens': 100,
        'output_tokens': 20,
        'cache_read_tokens': 300,
        'cache_creation_tokens': 40,
        'tool_calls': 1,
      },
    ],
    'historyHasMore': false,
  };

  @override
  Future<JsonMap> usageLimits({bool force = false}) async => {
    'fiveHour': {'utilization': 12, 'resetsAt': '2026-08-17T12:00:00Z'},
    'sevenDay': {'utilization': 34, 'resetsAt': '2026-08-20T12:00:00Z'},
    'claude': {
      'fiveHour': {'utilization': 12, 'resetsAt': '2026-08-17T12:00:00Z'},
      'sevenDay': {'utilization': 34, 'resetsAt': '2026-08-20T12:00:00Z'},
    },
    'codex': {
      'planType': 'pro',
      'windows': [
        {
          'id': 'codex:primary',
          'limitId': 'codex',
          'label': 'Codex 7-day',
          'utilization': 9,
          'windowDurationMins': 10080,
          'resetsAt': '2026-08-20T12:00:00Z',
        },
      ],
    },
  };

  @override
  Future<JsonMap> usageTurn(String turnId) async => {
    'diagnosis': {
      'main_driver': 'long_context_loop',
      'calls': 2,
      'average_context_tokens': 440,
      'cache_read_tokens': 300,
      'cache_creation_tokens': 40,
      'fresh_input_tokens': 100,
      'output_tokens': 20,
      'tool_result_chars': 1200,
      'estimated_tool_result_tokens': 300,
      'guardian_threshold_tokens': 250,
      'calls_over_guardian': 2,
      'avoidable_cache_read_tokens': 275,
      'cost_usd': 0.12,
      'cumulative_cost_usd': 1.50,
      'cost_breakdown': [
        {
          'key': 'cache_read',
          'label': 'Reused context',
          'tokens': 735,
          'share': 40,
          'allocated_cost_usd': 0.048,
        },
        {
          'key': 'output',
          'label': 'Model output',
          'tokens': 28,
          'share': 60,
          'allocated_cost_usd': 0.072,
        },
      ],
    },
    'steps': [
      {
        'sequence': 1,
        'operation': 'User prompt → Read',
        'created_at': 1786953605000,
        'model': 'claude-opus-5',
        'input_tokens': 100,
        'output_tokens': 20,
        'cache_read_tokens': 300,
        'cache_creation_tokens': 40,
        'context_tokens': 440,
        'context_delta': 440,
        'context_window': 1000000,
        'tool_result_chars': 0,
        'impact_share': 55,
        'allocated_cost_usd': 0.066,
        'called_tools': [
          {'name': 'Read', 'input_preview': '/tmp/file.dart'},
        ],
      },
      {
        'sequence': 2,
        'operation': 'Read result → Final answer',
        'created_at': 1786953607000,
        'model': 'claude-opus-5',
        'input_tokens': 5,
        'output_tokens': 8,
        'cache_read_tokens': 435,
        'cache_creation_tokens': 0,
        'context_tokens': 440,
        'context_delta': 0,
        'context_window': 1000000,
        'tool_result_chars': 1200,
        'impact_share': 45,
        'allocated_cost_usd': 0.054,
        'related_tools': [
          {
            'name': 'Read',
            'input_preview': '/tmp/file.dart',
            'result_chars': 1200,
          },
        ],
      },
    ],
    'tools': [
      {
        'tool_name': 'Read',
        'input_preview': '/tmp/file.dart',
        'result_chars': 1200,
        'attributed_output_tokens': 20,
      },
    ],
  };
}
