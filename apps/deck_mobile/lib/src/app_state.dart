import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'agent_notifications.dart';
import 'chat_reducer.dart';
import 'event_cursor_store.dart';
import 'native_content.dart';
import 'outbox_store.dart';
import 'terminal_session.dart';

typedef DeckRemoteClientFactory = DeckRemoteClient Function();

class StoredComputer {
  const StoredComputer({required this.name, required this.credentials});

  factory StoredComputer.fromJson(Map<String, Object?> json) {
    return StoredComputer(
      name: json['name'] as String? ?? 'Helmdeck computer',
      credentials: RemoteCredentials.fromJson(
        (json['credentials'] as Map).cast<String, Object?>(),
      ),
    );
  }

  final String name;
  final RemoteCredentials credentials;

  String get id => credentials.desktopId;

  StoredComputer copyWith({String? name}) {
    return StoredComputer(name: name ?? this.name, credentials: credentials);
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'credentials': credentials.toJson(),
  };
}

class RemoteChatState {
  List<ChatRecord> records = [];
  List<RemoteQuestionRequest> pendingQuestions = [];
  Object? nextCursor;
  int total = 0;
  bool loading = false;
  int revision = 0;
  int eventSequence = 0;
  RemoteAgentState agentState = const RemoteAgentState();

  /// null until the desktop sends the task board.
  RemoteTaskBoard? board;
  String boardError = '';
}

class RemoteComputerSession {
  RemoteComputerSession({required this.profile, required this.client});

  StoredComputer profile;
  final DeckRemoteClient client;
  RemoteConnectionState connection = const RemoteConnectionState(
    RemoteConnectionPhase.disconnected,
  );
  List<RemoteProject> projects = [];
  String? activeProjectId;
  String error = '';
  bool removed = false;

  /// Last limits of all subscriptions on this computer.
  JsonMap limits = const {};
  Future<JsonMap>? limitsRequest;
  DateTime? limitsRequestedAt;
  final Map<String, RemoteChatState> chats = {};
  final Map<String, RemoteTerminalSession> terminals = {};
  StreamSubscription<RemoteEvent>? eventSubscription;
  StreamSubscription<RemoteConnectionState>? connectionSubscription;
  Timer? reconnectTimer;

  String get id => profile.id;
  String get name => profile.name;
  bool get connected =>
      connection.phase == RemoteConnectionPhase.connected && client.connected;

  RemoteProject? get activeProject {
    final id = activeProjectId;
    if (id == null) return null;
    return projects.where((project) => project.id == id).firstOrNull;
  }

  int get pendingQuestionCount => chats.values.fold<int>(
    0,
    (total, chat) => total + chat.pendingQuestions.length,
  );

  RemoteChatState chatFor(String projectId) {
    return chats.putIfAbsent(projectId, RemoteChatState.new);
  }

  RemoteTerminalSession terminalFor(String projectId) => terminals.putIfAbsent(
    projectId,
    () => RemoteTerminalSession(client: client, projectId: projectId),
  );

  void disposeTerminals() {
    for (final terminal in terminals.values) {
      terminal.dispose();
    }
    terminals.clear();
  }
}

class DeckMobileState extends ChangeNotifier {
  DeckMobileState({
    FlutterSecureStorage? storage,
    OutboxStore? outbox,
    EventCursorStore? eventCursors,
    DeckRemoteClientFactory? clientFactory,
    AgentNotificationSink? notifications,
    this.clock = DateTime.now,
  }) : storage = storage ?? const FlutterSecureStorage(),
       outbox = outbox ?? OutboxStore(),
       eventCursors = eventCursors ?? EventCursorStore(),
       clientFactory = clientFactory ?? DeckRemoteClient.new,
       notifications = notifications ?? const NoopAgentNotifications();

  static const _legacyCredentialsKey = 'deck.remote.credentials.v1';
  static const _computersKey = 'deck.remote.computers.v2';
  static const _dictationLocaleKey = 'deck.dictation.locale.v1';

  final FlutterSecureStorage storage;
  final OutboxStore outbox;
  final EventCursorStore eventCursors;
  final DeckRemoteClientFactory clientFactory;
  final AgentNotificationSink notifications;
  final DateTime Function() clock;
  final List<RemoteComputerSession> _computers = [];
  final Set<String> _drainingProjects = {};

  /// Sent part of each uploading message, from 0 to 1.
  final Map<String, double> uploadProgress = {};
  final Set<String> _syncingProjects = {};
  final Set<String> _eventSyncUnsupported = {};
  final Map<String, String> _engineSwitchTargets = {};
  Timer? _eventSyncTimer;
  bool _appIsActive = true;

  String? activeComputerId;
  String status = 'ready';
  bool busy = false;
  bool restoring = true;
  int tabIndex = 0;
  String? dictationLocaleId;

  List<RemoteComputerSession> get computers => List.unmodifiable(_computers);
  bool get hasComputers => _computers.isNotEmpty;
  RemoteComputerSession? get activeComputer => _byId(activeComputerId);
  RemoteProject? get activeProject => activeComputer?.activeProject;
  RemoteChatState? get activeChat {
    final computer = activeComputer;
    final project = computer?.activeProject;
    return computer == null || project == null
        ? null
        : computer.chatFor(project.id);
  }

  RemoteAgentState get activeAgentState =>
      activeChat?.agentState ??
      activeProject?.agentState ??
      const RemoteAgentState();
  bool get computerConnected => activeComputer?.connected == true;
  String get activeChatKey =>
      '${activeComputer?.id ?? 'none'}:${activeProject?.id ?? 'none'}';
  String? get activeEngineSwitchTarget => _engineSwitchTargets[activeChatKey];
  bool get activeEngineSwitching => activeEngineSwitchTarget != null;
  List<QueuedMessage> get activeOutbox {
    final computer = activeComputer;
    final project = activeProject;
    if (computer == null || project == null) return const [];
    return outbox.messages
        .where(
          (message) =>
              message.computerId == computer.id &&
              message.projectId == project.id,
        )
        .toList();
  }

  List<RemoteQuestionRequest> get activeQuestions =>
      activeChat?.pendingQuestions ?? const [];

  Future<void> restore() async {
    await Future.wait([outbox.load(), eventCursors.load()]);
    final storedDictationLocale = await storage.read(key: _dictationLocaleKey);
    dictationLocaleId = storedDictationLocale?.trim().isEmpty == false
        ? storedDictationLocale
        : null;
    final raw = await storage.read(key: _computersKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final json = (jsonDecode(raw) as Map).cast<String, Object?>();
        activeComputerId = json['activeComputerId'] as String?;
        for (final row
            in (json['computers'] as List? ?? const []).whereType<Map>()) {
          _addComputer(StoredComputer.fromJson(row.cast<String, Object?>()));
        }
      } catch (_) {
        status = 'Could not restore paired computers';
      }
    } else {
      await _restoreLegacyComputer();
    }

    activeComputerId ??= _computers.firstOrNull?.id;
    restoring = false;
    _eventSyncTimer ??= Timer.periodic(
      const Duration(seconds: 4),
      (_) => _pollEventSync(),
    );
    notifyListeners();
    for (final computer in _computers) {
      unawaited(_connectComputer(computer));
    }
  }

  Future<void> setDictationLocale(String? localeId) async {
    final clean = localeId?.trim();
    dictationLocaleId = clean == null || clean.isEmpty ? null : clean;
    if (dictationLocaleId == null) {
      await storage.delete(key: _dictationLocaleKey);
    } else {
      await storage.write(key: _dictationLocaleKey, value: dictationLocaleId);
    }
    notifyListeners();
  }

  Future<bool> pair(String pairingJson, String deviceName) async {
    busy = true;
    status = 'Pairing…';
    notifyListeners();
    final client = clientFactory();
    try {
      final payload = PairingPayload.fromText(pairingJson);
      final credentials = await client.pair(
        payload: payload,
        deviceName: deviceName,
      );
      var name = 'Helmdeck ${_shortId(credentials.desktopId)}';
      try {
        name = (await client.computerInfo()).name;
      } catch (_) {
        // Older desktop builds do not expose desktop.info yet.
      }
      final existing = _byId(credentials.desktopId);
      if (existing != null) {
        await _removeComputer(existing, deleteOutbox: false);
      }
      final computer = _addComputer(
        StoredComputer(name: name, credentials: credentials),
        client: client,
      );
      computer.connection = const RemoteConnectionState(
        RemoteConnectionPhase.connected,
      );
      activeComputerId = computer.id;
      await _loadProjects(computer);
      await _persistComputers();
      status = 'Connected';
      return true;
    } catch (error) {
      await client.close();
      status = _errorText(error);
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> selectComputer(String computerId) async {
    final computer = _byId(computerId);
    if (computer == null) return;
    activeComputerId = computerId;
    tabIndex = 0;
    notifyListeners();
    await _persistComputers();
    if (computer.projects.isEmpty && computer.connected) {
      await _loadProjects(computer);
    } else if (computer.activeProject != null) {
      await loadSnapshot(computer: computer, project: computer.activeProject!);
    }
  }

  Future<void> selectProject(RemoteProject project) async {
    final computer = activeComputer;
    if (computer == null) return;
    computer.activeProjectId = project.id;
    tabIndex = 0;
    notifyListeners();
    await loadSnapshot(computer: computer, project: project, force: true);
    unawaited(_syncProjectEvents(computer, project.id));
  }

  Future<RemoteProject> createProject({
    required String name,
    bool initGit = true,
  }) async {
    final computer = activeComputer;
    if (computer == null || !computer.connected) {
      throw StateError('Computer is offline');
    }
    final project = await computer.client.createProject(
      name: name,
      initGit: initGit,
    );
    await _activateCreatedProject(computer, project);
    return project;
  }

  Future<RemoteProject> addExistingProject(String path) async {
    final computer = activeComputer;
    if (computer == null || !computer.connected) {
      throw StateError('Computer is offline');
    }
    final project = await computer.client.addExistingProject(path);
    await _activateCreatedProject(computer, project);
    return project;
  }

  Future<RemoteWorktreeOptions> worktreeOptions(RemoteProject project) async {
    final computer = activeComputer;
    if (computer == null || !computer.connected) {
      throw StateError('Computer is offline');
    }
    return computer.client.worktreeOptions(project.id);
  }

  Future<RemoteProject> createWorktree({
    required RemoteProject parent,
    required String branch,
    required String base,
    required String baseDir,
    required bool provision,
  }) async {
    final computer = activeComputer;
    if (computer == null || !computer.connected) {
      throw StateError('Computer is offline');
    }
    final project = await computer.client.createWorktree(
      projectId: parent.id,
      branch: branch,
      base: base,
      baseDir: baseDir,
      provision: provision,
    );
    await _activateCreatedProject(computer, project);
    return project;
  }

  Future<void> refreshActive() async {
    final computer = activeComputer;
    if (computer == null || !computer.connected) return;
    await _loadProjects(computer);
    final project = computer.activeProject;
    if (project != null) {
      await loadSnapshot(computer: computer, project: project, force: true);
    }
  }

  Future<void> loadSnapshot({
    required RemoteComputerSession computer,
    required RemoteProject project,
    bool force = false,
  }) async {
    final chat = computer.chatFor(project.id);
    if (chat.loading || (!force && chat.records.isNotEmpty)) return;
    chat.loading = true;
    final revision = chat.revision;
    notifyListeners();
    try {
      final snapshot = await computer.client.projectSnapshot(project.id);
      var recordsApplied = false;
      if (chat.revision == revision || chat.records.isEmpty) {
        chat.records = (snapshot['chatRecords'] as List? ?? const [])
            .whereType<Map>()
            .map((row) => ChatRecord(row.cast<String, Object?>()))
            .toList();
        recordsApplied = true;
      }
      chat.nextCursor = snapshot['chatNextCursor'];
      chat.total =
          (snapshot['chatTotal'] as num?)?.toInt() ?? chat.records.length;
      chat.agentState = RemoteAgentState.fromJson(
        (snapshot['agentState'] as Map?)?.cast<String, Object?>(),
      );
      chat.pendingQuestions =
          (snapshot['pendingQuestions'] as List? ?? const [])
              .whereType<Map>()
              .map(
                (row) =>
                    RemoteQuestionRequest.fromJson(row.cast<String, Object?>()),
              )
              .where((question) => question.requestId.isNotEmpty)
              .toList();
      final rawProject = snapshot['project'];
      if (rawProject is Map) {
        _replaceProject(
          computer,
          RemoteProject.fromJson(rawProject.cast<String, Object?>()),
        );
      }
      final snapshotSequence =
          (snapshot['eventSequence'] as num?)?.toInt() ?? 0;
      if (recordsApplied && snapshotSequence >= chat.eventSequence) {
        chat.eventSequence = snapshotSequence;
        if (snapshotSequence > 0) {
          await _checkpointEventSequence(
            computer,
            project.id,
            snapshotSequence,
          );
        }
      }
      computer.error = '';
      await _loadTasks(computer, project.id);
    } catch (error) {
      computer.error = _errorText(error);
    } finally {
      chat.loading = false;
      notifyListeners();
    }
  }

  RemoteTaskBoard get activeBoard =>
      activeChat?.board ?? const RemoteTaskBoard();

  Future<void> loadTasks() async {
    final computer = activeComputer;
    final project = activeProject;
    if (computer == null || project == null || !computer.connected) return;
    await _loadTasks(computer, project.id);
    notifyListeners();
  }

  Future<void> _loadTasks(
    RemoteComputerSession computer,
    String projectId,
  ) async {
    final chat = computer.chatFor(projectId);
    try {
      chat.board = await computer.client.tasks(projectId);
      chat.boardError = '';
    } catch (error) {
      final message = _errorText(error);
      chat.boardError = message.contains('Unsupported remote method')
          ? 'Update and restart Helmdeck on this computer to use tasks.'
          : message;
    }
  }

  Future<List<ChatRecord>> taskMessages(String taskId) async {
    final computer = activeComputer;
    final project = activeProject;
    if (computer == null || project == null) return const [];
    return computer.client.taskMessages(project.id, taskId);
  }

  Future<void> updateTask(String taskId, JsonMap patch) => _changeBoard(
    (client, projectId) => client.updateTask(projectId, taskId, patch),
  );

  Future<void> removeTask(String taskId) =>
      _changeBoard((client, projectId) => client.removeTask(projectId, taskId));

  Future<void> saveTaskPrompt(RemoteTaskPrompt prompt) => _changeBoard(
    (client, projectId) => client.saveTaskPrompt(projectId, prompt),
  );

  Future<void> removeTaskPrompt(String promptId) => _changeBoard(
    (client, projectId) => client.removeTaskPrompt(projectId, promptId),
  );

  Future<void> _changeBoard(
    Future<RemoteTaskBoard> Function(DeckRemoteClient client, String projectId)
    change,
  ) async {
    final computer = activeComputer;
    final project = activeProject;
    if (computer == null || project == null || !computer.connected) {
      throw StateError('Computer is offline');
    }
    computer.chatFor(project.id).board = await change(
      computer.client,
      project.id,
    );
    notifyListeners();
  }

  Future<void> loadOlder() async {
    final computer = activeComputer;
    final project = activeProject;
    final chat = activeChat;
    if (computer == null ||
        project == null ||
        chat == null ||
        chat.nextCursor == null) {
      return;
    }
    chat.loading = true;
    notifyListeners();
    try {
      final batch = await computer.client.chatBatch(
        project.id,
        chat.nextCursor,
      );
      final older = (batch['records'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => ChatRecord(row.cast<String, Object?>()))
          .toList();
      chat.records = [...older, ...chat.records];
      chat.nextCursor = batch['nextCursor'];
      chat.total = (batch['total'] as num?)?.toInt() ?? chat.total;
    } finally {
      chat.loading = false;
      notifyListeners();
    }
  }

  Future<void> enqueueMessage(
    String text,
    List<AttachmentDraft> attachments, {
    String taskId = '',
  }) async {
    final computer = activeComputer;
    final project = activeProject;
    if (computer == null || project == null) return;
    if (text.trim().isEmpty && attachments.isEmpty) return;
    await outbox.enqueue(
      computerId: computer.id,
      projectId: project.id,
      text: text,
      attachments: attachments,
      taskId: taskId,
    );
    notifyListeners();
    unawaited(_drainProject(computer, project.id));
  }

  Future<void> forceSend(String messageId) async {
    final message = outbox.messages
        .where((item) => item.id == messageId)
        .firstOrNull;
    final computer = message == null ? null : _byId(message.computerId);
    if (message == null || computer == null) return;
    await _sendQueuedMessage(computer, message, force: true);
  }

  Future<void> forceNextQueued() async {
    final message = activeOutbox
        .where((item) => item.status != OutboxStatus.sending)
        .firstOrNull;
    if (message != null) await forceSend(message.id);
  }

  Future<bool> answerQuestion(
    RemoteQuestionRequest question,
    Map<String, String> answers,
  ) async {
    final computer = activeComputer;
    if (computer == null || question.projectId.isEmpty) return false;
    try {
      final accepted = await computer.client.answerQuestion(
        question.projectId,
        question.requestId,
        answers,
      );
      if (accepted || computer.connected) {
        computer
            .chatFor(question.projectId)
            .pendingQuestions
            .removeWhere((item) => item.requestId == question.requestId);
      }
      computer.error = accepted ? '' : 'This question was already answered';
      notifyListeners();
      return accepted;
    } catch (error) {
      computer.error = _errorText(error);
      notifyListeners();
      rethrow;
    }
  }

  /// Removes a message that was not delivered yet and stops its upload.
  Future<void> discardMessage(String messageId) async {
    await outbox.remove(messageId);
    notifyListeners();
  }

  Future<void> retryMessage(String messageId) async {
    await outbox.update(messageId, status: OutboxStatus.queued);
    notifyListeners();
    final message = outbox.messages
        .where((item) => item.id == messageId)
        .firstOrNull;
    final computer = message == null ? null : _byId(message.computerId);
    if (message != null && computer != null) {
      unawaited(_drainProject(computer, message.projectId));
    }
  }

  Future<void> interrupt() async {
    final computer = activeComputer;
    final project = activeProject;
    if (computer == null || project == null || !computer.connected) return;
    await computer.client.interrupt(project.id);
  }

  Future<void> startAgent() async {
    final computer = activeComputer;
    final project = activeProject;
    final chat = activeChat;
    if (computer == null ||
        project == null ||
        chat == null ||
        !computer.connected) {
      return;
    }
    chat.agentState = await computer.client.startSession(project.id);
    notifyListeners();
  }

  Future<RemoteProject> switchEngine({
    required String target,
    required RemoteEngineSwitchMode mode,
  }) async {
    final computer = activeComputer;
    final project = activeProject;
    if (computer == null || project == null || !computer.connected) {
      throw StateError('Computer is offline');
    }
    if (!agentEngines.contains(target)) {
      throw ArgumentError.value(target, 'target', 'Unsupported agent engine');
    }
    final key = activeChatKey;
    if (_engineSwitchTargets.containsKey(key)) {
      throw StateError('Agent switch is already in progress');
    }
    _engineSwitchTargets[key] = target;
    notifyListeners();
    try {
      final updated = await computer.client.switchEngine(
        project.id,
        target: target,
        mode: mode,
      );
      _replaceProject(computer, updated);
      computer.chatFor(project.id).agentState = updated.agentState;
      await loadSnapshot(computer: computer, project: updated, force: true);
      return updated;
    } finally {
      _engineSwitchTargets.remove(key);
      notifyListeners();
    }
  }

  Future<void> setAgentModel({
    required RemoteComputerSession computer,
    required RemoteProject project,
    required String model,
  }) async {
    if (computer.removed || !computer.connected) {
      throw StateError('Computer is offline');
    }
    final key = '${computer.id}:${project.id}';
    if (_engineSwitchTargets.containsKey(key)) {
      throw StateError('Agent change is already in progress');
    }
    final engine = project.agentEngine;
    final current = computer.projects
        .where((p) => p.id == project.id)
        .firstOrNull;
    if (current == null || current.agentEngine != engine) {
      throw StateError('Agent changed. Open the model picker again.');
    }
    if ((computer.chats[project.id]?.agentState ?? current.agentState).busy) {
      throw StateError('Wait for the agent to finish.');
    }
    final updated = await computer.client.setAgentModel(
      project.id,
      engine: engine,
      model: model,
    );
    if (computer.removed) return;
    for (final item in updated) {
      _replaceProject(computer, item);
    }
    notifyListeners();
  }

  Future<List<RemoteFileEntry>> listDirectory(String path) async {
    final computer = activeComputer;
    final project = activeProject;
    if (computer == null || project == null) return const [];
    return computer.client.listDirectory(project.id, path);
  }

  Future<RemoteDirectoryListing> listDirectories([String path = '']) async {
    final computer = activeComputer;
    if (computer == null || !computer.connected) {
      throw StateError('Computer is offline');
    }
    return computer.client.listDirectories(path);
  }

  Future<RemoteFileContent> readFile(String path) async {
    final computer = activeComputer;
    final project = activeProject;
    if (computer == null || project == null) {
      return const RemoteFileContent();
    }
    return computer.client.readFileContent(project.id, path);
  }

  Future<List<RemoteGitChange>> gitStatus() async {
    final computer = activeComputer;
    final project = activeProject;
    if (computer == null || project == null) return const [];
    return computer.client.gitStatus(project.id);
  }

  Future<String> gitDiff(RemoteGitChange change) async {
    final computer = activeComputer;
    final project = activeProject;
    if (computer == null || project == null) return '';
    return computer.client.gitDiff(project.id, change);
  }

  Future<JsonMap> usageDashboard({
    String range = '7',
    String projectId = '',
    String engine = '',
    int limit = 50,
    int offset = 0,
  }) {
    final computer = activeComputer;
    if (computer == null || !computer.connected) {
      throw StateError('Computer is offline');
    }
    return computer.client.usageDashboard(
      range: range,
      projectId: projectId,
      engine: engine,
      limit: limit,
      offset: offset,
    );
  }

  /// Calls a Helmdeck method on the active computer and returns its JSON object result.
  Future<JsonMap> deckRpc(String method, [JsonMap params = const {}]) async {
    final computer = activeComputer;
    if (computer == null || !computer.connected) {
      throw StateError('Computer is offline');
    }
    final result = await computer.client.rpc(method, params);
    return result is Map ? result.cast<String, Object?>() : <String, Object?>{};
  }

  /// One request in 30 seconds for each computer, also for a manual refresh.
  Future<JsonMap> usageLimits({bool force = false}) {
    final computer = activeComputer;
    if (computer == null || !computer.connected) {
      throw StateError('Computer is offline');
    }
    final now = clock();
    final last = computer.limitsRequestedAt;
    final running = computer.limitsRequest;
    if (running != null &&
        last != null &&
        now.difference(last) < const Duration(seconds: 30)) {
      return running;
    }
    computer.limitsRequestedAt = now;
    return computer.limitsRequest = _loadLimits(computer, force);
  }

  Future<JsonMap> _loadLimits(
    RemoteComputerSession computer,
    bool force,
  ) async {
    try {
      computer.limits = await computer.client.usageLimits(force: force);
      notifyListeners();
      return computer.limits;
    } catch (_) {
      // A lost connection must not block the next attempt.
      computer.limitsRequest = null;
      rethrow;
    }
  }

  Future<JsonMap> usageTurn(String turnId) {
    final computer = activeComputer;
    if (computer == null || !computer.connected) {
      throw StateError('Computer is offline');
    }
    return computer.client.usageTurn(turnId);
  }

  void setTab(int value) {
    tabIndex = value;
    notifyListeners();
  }

  void setAppActive(bool value) {
    final resumed = value && !_appIsActive;
    _appIsActive = value;
    if (resumed && !restoring) unawaited(_resumeConnections());
  }

  Future<void> renameComputer(String computerId, String name) async {
    final computer = _byId(computerId);
    if (computer == null || name.trim().isEmpty) return;
    computer.profile = computer.profile.copyWith(name: name.trim());
    await _persistComputers();
    notifyListeners();
  }

  Future<void> removeComputer(String computerId) async {
    final computer = _byId(computerId);
    if (computer == null) return;
    await _removeComputer(computer, deleteOutbox: true);
    activeComputerId = _computers.firstOrNull?.id;
    await _persistComputers();
    notifyListeners();
  }

  Future<void> reconnectComputer(String computerId) async {
    final computer = _byId(computerId);
    if (computer != null) await _connectComputer(computer);
  }

  RemoteComputerSession _addComputer(
    StoredComputer profile, {
    DeckRemoteClient? client,
  }) {
    final computer = RemoteComputerSession(
      profile: profile,
      client: client ?? clientFactory(),
    );
    _computers.add(computer);
    _bindComputer(computer);
    return computer;
  }

  void _bindComputer(RemoteComputerSession computer) {
    computer.connectionSubscription = computer.client.connectionStates.listen((
      connection,
    ) {
      computer.connection = connection;
      computer.error = connection.phase == RemoteConnectionPhase.error
          ? connection.message
          : '';
      if (connection.isConnected) {
        computer.reconnectTimer?.cancel();
        for (final project in computer.projects) {
          unawaited(_drainProject(computer, project.id));
        }
      } else if (!computer.removed &&
          (connection.phase == RemoteConnectionPhase.disconnected ||
              connection.phase == RemoteConnectionPhase.error)) {
        _scheduleReconnect(computer);
      }
      notifyListeners();
    });
    computer.eventSubscription = computer.client.events.listen(
      (event) => _handleRemoteEvent(computer, event),
    );
  }

  Future<void> _connectComputer(RemoteComputerSession computer) async {
    if (computer.removed ||
        computer.connection.phase == RemoteConnectionPhase.connecting) {
      return;
    }
    computer.reconnectTimer?.cancel();
    try {
      await computer.client.connect(computer.profile.credentials);
      computer.connection = const RemoteConnectionState(
        RemoteConnectionPhase.connected,
      );
      try {
        final info = await computer.client.computerInfo();
        if (info.name.isNotEmpty && info.name != computer.profile.name) {
          computer.profile = computer.profile.copyWith(name: info.name);
          await _persistComputers();
        }
      } catch (_) {
        // Compatibility with a desktop that predates desktop.info.
      }
      await _loadProjects(computer);
    } catch (error) {
      computer.error = _errorText(error);
      _scheduleReconnect(computer);
    }
    notifyListeners();
  }

  void _scheduleReconnect(RemoteComputerSession computer) {
    if (computer.removed || computer.reconnectTimer?.isActive == true) return;
    computer.reconnectTimer = Timer(
      const Duration(seconds: 4),
      () => unawaited(_connectComputer(computer)),
    );
  }

  Future<void> _loadProjects(RemoteComputerSession computer) async {
    if (!computer.connected) return;
    try {
      computer.projects = await computer.client.listProjects();
      computer.activeProjectId =
          computer.projects.any(
            (project) => project.id == computer.activeProjectId,
          )
          ? computer.activeProjectId
          : computer.projects.firstOrNull?.id;
      for (final project in computer.projects) {
        final chat = computer.chatFor(project.id);
        chat.agentState = project.agentState;
        final storedSequence = eventCursors.get(computer.id, project.id);
        if (storedSequence > chat.eventSequence) {
          chat.eventSequence = storedSequence;
        }
        unawaited(_drainProject(computer, project.id));
      }
      final project = computer.activeProject;
      if (project != null) {
        // Relay reconnects may skip final tool/result events. Reconcile with
        // the desktop even when the phone already has cached chat records.
        await loadSnapshot(computer: computer, project: project, force: true);
        unawaited(_syncProjectEvents(computer, project.id));
      }
      computer.error = '';
    } catch (error) {
      computer.error = _errorText(error);
    }
    notifyListeners();
  }

  void _handleRemoteEvent(RemoteComputerSession computer, RemoteEvent event) {
    if (event.projectId.isEmpty) return;
    // Terminal sessions consume their own byte streams without rebuilding chat.
    if (event.event == 'term:data' || event.event == 'term:exit') return;
    if (event.sequence <= 0) {
      _applyRemoteEvent(computer, event);
      return;
    }
    final chat = computer.chatFor(event.projectId);
    if (event.sequence <= chat.eventSequence) {
      unawaited(
        _checkpointEventSequence(computer, event.projectId, chat.eventSequence),
      );
      return;
    }
    if (event.sequence != chat.eventSequence + 1) {
      unawaited(_syncProjectEvents(computer, event.projectId));
      return;
    }
    _applyRemoteEvent(computer, event);
    chat.eventSequence = event.sequence;
    unawaited(
      _checkpointEventSequence(computer, event.projectId, event.sequence),
    );
  }

  void _applyRemoteEvent(
    RemoteComputerSession computer,
    RemoteEvent event, {
    bool reconcileSnapshot = true,
  }) {
    final chat = computer.chatFor(event.projectId);
    if ((event.event == 'engine:switched' ||
            event.event == 'project:updated') &&
        event.data is Map) {
      final data = (event.data as Map).cast<String, Object?>();
      final rawProject = data['project'];
      if (rawProject is Map) {
        final project = RemoteProject.fromJson(
          rawProject.cast<String, Object?>(),
        );
        _replaceProject(computer, project);
        chat.agentState = project.agentState;
        chat.revision += 1;
      }
    } else if (event.event == 'project:state' && event.data is Map) {
      final wasBusy = chat.agentState.busy;
      final nextAgentState = RemoteAgentState.fromJson(
        (event.data as Map).cast<String, Object?>(),
      );
      chat.agentState = nextAgentState;
      chat.revision += 1;
      _notifyIfAgentFinished(
        computer,
        event.projectId,
        wasBusy: wasBusy,
        isBusy: nextAgentState.busy,
      );
      if (reconcileSnapshot &&
          !nextAgentState.busy &&
          (wasBusy || _hasPendingTools(chat.records))) {
        final project = computer.projects
            .where((item) => item.id == event.projectId)
            .firstOrNull;
        if (project != null) {
          unawaited(
            loadSnapshot(computer: computer, project: project, force: true),
          );
        }
      }
    } else if (event.event == 'session:event' && event.data is Map) {
      final raw = (event.data as Map).cast<String, Object?>();
      final wasBusy = chat.agentState.busy;
      final reduction = reduceChatEvent(chat.records, chat.agentState, raw);
      chat.records = reduction.records;
      chat.agentState = reduction.agentState;
      chat.revision += 1;
      _notifyIfAgentFinished(
        computer,
        event.projectId,
        wasBusy: wasBusy,
        isBusy: chat.agentState.busy,
      );
      if (!chat.agentState.busy) {
        final project = computer.projects
            .where((item) => item.id == event.projectId)
            .firstOrNull;
        if (reconcileSnapshot && project != null) {
          unawaited(
            loadSnapshot(computer: computer, project: project, force: true),
          );
        }
        unawaited(_drainProject(computer, event.projectId));
      }
    } else if (event.event == 'tasks:changed' && event.data is Map) {
      chat.board = RemoteTaskBoard.fromJson(
        (event.data as Map).cast<String, Object?>(),
      );
      chat.boardError = '';
    } else if (event.event == 'question:request' && event.data is Map) {
      final question = RemoteQuestionRequest.fromJson(
        (event.data as Map).cast<String, Object?>(),
      );
      if (question.requestId.isNotEmpty) {
        chat.pendingQuestions.removeWhere(
          (item) => item.requestId == question.requestId,
        );
        chat.pendingQuestions.add(question);
        chat.revision += 1;
      }
    } else if (event.event == 'question:resolved' && event.data is Map) {
      final requestId = (event.data as Map)['requestId']?.toString() ?? '';
      chat.pendingQuestions.removeWhere((item) => item.requestId == requestId);
      chat.revision += 1;
    }
    notifyListeners();
  }

  void _notifyIfAgentFinished(
    RemoteComputerSession computer,
    String projectId, {
    required bool wasBusy,
    required bool isBusy,
  }) {
    final activeConversationIsVisible =
        activeComputerId == computer.id &&
        computer.activeProjectId == projectId &&
        tabIndex <= 1; // Chat or Tasks
    if (!shouldShowAgentFinishedNotification(
      wasBusy: wasBusy,
      isBusy: isBusy,
      appIsActive: _appIsActive,
      activeConversationIsVisible: activeConversationIsVisible,
    )) {
      return;
    }
    final project = computer.projects
        .where((item) => item.id == projectId)
        .firstOrNull;
    unawaited(
      notifications.showAgentFinished(
        computerId: computer.id,
        computerName: computer.name,
        projectId: projectId,
        projectName: project?.name ?? 'Helmdeck project',
      ),
    );
  }

  Future<void> _resumeConnections() async {
    for (final computer in _computers.where((item) => !item.removed)) {
      if (computer.connected) {
        await _loadProjects(computer);
      } else {
        await _connectComputer(computer);
      }
    }
  }

  void _pollEventSync() {
    if (!_appIsActive || restoring) return;
    for (final computer in _computers.where((item) => item.connected)) {
      final projectIds = computer.chats.entries
          .where((entry) => entry.value.agentState.busy)
          .map((entry) => entry.key)
          .toSet();
      final activeProjectId = computer.activeProjectId;
      if (activeProjectId != null) projectIds.add(activeProjectId);
      for (final projectId in projectIds) {
        unawaited(_syncProjectEvents(computer, projectId));
      }
    }
  }

  Future<void> _syncProjectEvents(
    RemoteComputerSession computer,
    String projectId,
  ) async {
    final key = '${computer.id}:$projectId';
    if (!computer.connected ||
        _syncingProjects.contains(key) ||
        _eventSyncUnsupported.contains(computer.id)) {
      return;
    }
    final project = computer.projects
        .where((item) => item.id == projectId)
        .firstOrNull;
    if (project == null) return;
    final chat = computer.chatFor(projectId);
    _syncingProjects.add(key);
    try {
      if (chat.eventSequence == 0 && chat.records.isEmpty) {
        await loadSnapshot(computer: computer, project: project, force: true);
        return;
      }
      for (var page = 0; page < 40 && computer.connected; page += 1) {
        final batch = await computer.client.syncEvents(
          projectId,
          afterSequence: chat.eventSequence,
        );
        if (batch['resetRequired'] == true) {
          await loadSnapshot(computer: computer, project: project, force: true);
          return;
        }
        final events = (batch['events'] as List? ?? const [])
            .whereType<Map>()
            .map((row) => RemoteEvent.fromJson(row.cast<String, Object?>()))
            .toList();
        if (events.isEmpty) return;
        for (final event in events) {
          if (event.sequence <= chat.eventSequence) continue;
          if (event.event == 'sync:snapshot-required') {
            await loadSnapshot(
              computer: computer,
              project: project,
              force: true,
            );
            return;
          }
          if (event.sequence != chat.eventSequence + 1) {
            await loadSnapshot(
              computer: computer,
              project: project,
              force: true,
            );
            return;
          }
          _applyRemoteEvent(computer, event, reconcileSnapshot: false);
          chat.eventSequence = event.sequence;
        }
        await _checkpointEventSequence(computer, projectId, chat.eventSequence);
        if (batch['hasMore'] != true) return;
      }
    } catch (error) {
      final message = _errorText(error);
      if (message.contains('Unsupported remote method: events.sync')) {
        _eventSyncUnsupported.add(computer.id);
      } else if (computer.connected) {
        debugPrint('Remote event sync failed for $projectId: $message');
      }
    } finally {
      _syncingProjects.remove(key);
    }
  }

  Future<void> _checkpointEventSequence(
    RemoteComputerSession computer,
    String projectId,
    int sequence,
  ) async {
    if (sequence <= 0) return;
    try {
      await eventCursors.set(computer.id, projectId, sequence);
      if (sequence < computer.chatFor(projectId).eventSequence) return;
      if (computer.connected && !_eventSyncUnsupported.contains(computer.id)) {
        await computer.client.acknowledgeEvents(projectId, sequence);
      }
    } catch (error) {
      if (computer.connected) {
        debugPrint(
          'Remote event acknowledgement failed for $projectId: '
          '${_errorText(error)}',
        );
      }
    }
  }

  bool _hasPendingTools(List<ChatRecord> records) {
    return records.any(
      (record) =>
          record.raw['kind'] == 'tool' && record.raw['status'] == 'pending',
    );
  }

  Future<void> _drainProject(
    RemoteComputerSession computer,
    String projectId,
  ) async {
    final key = '${computer.id}:$projectId';
    if (_drainingProjects.contains(key) || !computer.connected) return;
    final chat = computer.chatFor(projectId);
    if (chat.agentState.busy) return;
    final message = outbox.messages
        .where(
          (item) =>
              item.computerId == computer.id &&
              item.projectId == projectId &&
              item.status == OutboxStatus.queued,
        )
        .firstOrNull;
    if (message == null) return;
    _drainingProjects.add(key);
    try {
      await _sendQueuedMessage(computer, message, force: false);
    } finally {
      _drainingProjects.remove(key);
    }
  }

  Future<void> _sendQueuedMessage(
    RemoteComputerSession computer,
    QueuedMessage message, {
    required bool force,
  }) async {
    final current = outbox.messages
        .where((item) => item.id == message.id)
        .firstOrNull;
    if (current == null || current.status == OutboxStatus.sending) return;
    if (!computer.connected) {
      await outbox.update(
        message.id,
        status: OutboxStatus.failed,
        error: 'Computer is offline',
      );
      notifyListeners();
      return;
    }
    await outbox.update(message.id, status: OutboxStatus.sending);
    notifyListeners();
    try {
      final attachments = await outbox.rpcAttachments(
        message,
        upload: (attachment, file) =>
            _uploadAttachment(computer, message, attachment, file),
      );
      if (!_isQueued(message.id)) throw const RemoteTransferCancelled();
      await computer.client.sendChat(
        message.projectId,
        message.text,
        attachments: attachments,
        clientMessageId: message.id,
        force: force,
        taskId: message.taskId,
      );
      await outbox.remove(message.id);
    } on RemoteTransferCancelled {
      // The user discarded this message, so the next one can go.
      unawaited(Future(() => _drainProject(computer, message.projectId)));
    } catch (error) {
      await outbox.update(
        message.id,
        status: computer.connected ? OutboxStatus.failed : OutboxStatus.queued,
        error: _errorText(error),
      );
    } finally {
      uploadProgress.remove(message.id);
    }
    notifyListeners();
  }

  bool _isQueued(String messageId) =>
      outbox.messages.any((item) => item.id == messageId);

  Future<void> _uploadAttachment(
    RemoteComputerSession computer,
    QueuedMessage message,
    QueuedAttachment attachment,
    File file,
  ) async {
    NativeContent.keepAwake(true).ignore();
    try {
      await computer.client.uploadAttachment(
        message.projectId,
        message.id,
        attachment.name,
        file,
        onProgress: (sent, total) {
          uploadProgress[message.id] = sent / total;
          notifyListeners();
        },
        isCancelled: () => !_isQueued(message.id),
      );
    } on RemoteRpcError catch (error) {
      if (!error.message.startsWith('Unsupported remote method')) rethrow;
      throw StateError('Update and restart Helmdeck Desktop to send this file');
    } finally {
      NativeContent.keepAwake(false).ignore();
    }
  }

  void _replaceProject(RemoteComputerSession computer, RemoteProject project) {
    final index = computer.projects.indexWhere((item) => item.id == project.id);
    if (index >= 0) computer.projects[index] = project;
  }

  Future<void> _activateCreatedProject(
    RemoteComputerSession computer,
    RemoteProject project,
  ) async {
    computer.activeProjectId = project.id;
    await _loadProjects(computer);
    final refreshed = computer.projects
        .where((item) => item.id == project.id)
        .firstOrNull;
    if (refreshed != null) {
      await loadSnapshot(computer: computer, project: refreshed, force: true);
    }
    tabIndex = 0;
    notifyListeners();
  }

  Future<void> _restoreLegacyComputer() async {
    final raw = await storage.read(key: _legacyCredentialsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final credentials = RemoteCredentials.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
      );
      final computer = _addComputer(
        StoredComputer(
          name: 'Helmdeck ${_shortId(credentials.desktopId)}',
          credentials: credentials,
        ),
      );
      activeComputerId = computer.id;
      await _persistComputers();
      await storage.delete(key: _legacyCredentialsKey);
    } catch (_) {
      await storage.delete(key: _legacyCredentialsKey);
    }
  }

  Future<void> _persistComputers() async {
    await storage.write(
      key: _computersKey,
      value: jsonEncode({
        'activeComputerId': activeComputerId,
        'computers': _computers
            .where((computer) => !computer.removed)
            .map((computer) => computer.profile.toJson())
            .toList(),
      }),
    );
  }

  Future<void> _removeComputer(
    RemoteComputerSession computer, {
    required bool deleteOutbox,
  }) async {
    computer.removed = true;
    computer.disposeTerminals();
    computer.reconnectTimer?.cancel();
    await computer.eventSubscription?.cancel();
    await computer.connectionSubscription?.cancel();
    await computer.client.close();
    _computers.remove(computer);
    if (deleteOutbox) {
      await outbox.removeComputer(computer.id);
      await eventCursors.removeComputer(computer.id);
    }
  }

  RemoteComputerSession? _byId(String? id) {
    if (id == null) return null;
    return _computers.where((computer) => computer.id == id).firstOrNull;
  }

  String _shortId(String value) {
    return value.length <= 8 ? value : value.substring(0, 8);
  }

  String _errorText(Object error) {
    return error
        .toString()
        .replaceFirst('Bad state: ', '')
        .replaceFirst('FormatException: ', '');
  }

  @override
  void dispose() {
    _eventSyncTimer?.cancel();
    for (final computer in _computers) {
      computer.removed = true;
      computer.disposeTerminals();
      computer.reconnectTimer?.cancel();
      unawaited(computer.eventSubscription?.cancel());
      unawaited(computer.connectionSubscription?.cancel());
      unawaited(computer.client.close());
    }
    super.dispose();
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

String recordText(ChatRecord record) {
  final raw = record.raw;
  Object? value;
  if (raw['kind'] == 'bubble') value = raw['text'];
  value ??= raw['text'] ?? raw['content'] ?? raw['message'] ?? raw['delta'];
  return _textFromValue(value);
}

String _textFromValue(Object? value) {
  if (value == null) return '';
  if (value is String) return value;
  if (value is num || value is bool) return value.toString();
  if (value is List) {
    return value
        .map(_textFromValue)
        .where((item) => item.isNotEmpty)
        .join('\n');
  }
  if (value is Map) {
    for (final key in [
      'text',
      'content',
      'message',
      'delta',
      'input_text',
      'output_text',
    ]) {
      if (value[key] != null) return _textFromValue(value[key]);
    }
    return const JsonEncoder.withIndent('  ').convert(value);
  }
  return value.toString();
}
