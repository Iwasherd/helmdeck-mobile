import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'crypto.dart';
import 'models.dart';
import 'replay_window.dart';
import 'transport_chunks.dart';

typedef JsonMap = Map<String, Object?>;

class RemoteEvent {
  const RemoteEvent({
    required this.projectId,
    required this.event,
    required this.data,
    this.sequence = 0,
    this.eventId = '',
  });

  factory RemoteEvent.fromJson(Map<String, Object?> json) => RemoteEvent(
    projectId: json['projectId'] as String? ?? '',
    event: json['event'] as String? ?? '',
    data: json['data'],
    sequence: (json['sequence'] as num?)?.toInt() ?? 0,
    eventId: json['eventId'] as String? ?? '',
  );

  final String projectId;
  final String event;
  final Object? data;
  final int sequence;
  final String eventId;
}

/// An error that the computer reported for a request. Lost connections and
/// timeouts use other types, so a caller can retry only those.
class RemoteRpcError extends StateError {
  RemoteRpcError(super.message);
}

/// The caller stopped a file download or upload.
class RemoteTransferCancelled implements Exception {
  const RemoteTransferCancelled();
}

typedef RemoteTransferProgress = void Function(int done, int total);

// Matches the part size of downloads, so one part always fits one relay frame.
const _uploadPartBytes = 1024 * 1024;

// Encrypting and decrypting large data takes long enough to drop frames, so they use
// another isolate. Smaller payloads are faster without one.
const _isolateDecryptChars = 256 * 1024;

// A separate function, so the isolate gets only these values and not the client.
Future<EncryptedBox> _encryptLarge(
  String secret,
  String context,
  JsonMap payload,
) => Isolate.run(() => encryptJson(secret, context, payload));

Future<Object?> _decryptLarge(
  String secret,
  String context,
  EncryptedBox box,
) => box.data.length < _isolateDecryptChars
    ? decryptJson(secret, context, box)
    : Isolate.run(() => decryptJson(secret, context, box));

class DeckRemoteClient {
  DeckRemoteClient({WebSocketChannel Function(Uri uri)? socketFactory})
    : _socketFactory = socketFactory ?? WebSocketChannel.connect;

  final WebSocketChannel Function(Uri uri) _socketFactory;
  final StreamController<RemoteEvent> _events =
      StreamController<RemoteEvent>.broadcast();
  final StreamController<RemoteConnectionState> _connectionStates =
      StreamController<RemoteConnectionState>.broadcast();
  final Map<String, Completer<Object?>> _rpc = {};
  final RemoteChunkAssembler _incomingChunks = RemoteChunkAssembler();

  WebSocketChannel? _socket;
  RemoteCredentials? _credentials;
  PairingPayload? _activePair;
  String _pairDeviceName = 'Helmdeck Mobile';
  String _pairPlatform = 'ios';
  String _pairUserAgent = 'HelmdeckMobile Flutter';
  int _rpcSeq = 0;
  int _socketGeneration = 0;
  // Per-socket protocol v2 session; reset whenever the socket opens or closes.
  String? _phoneNonce;
  String? _sessionContext;
  int _outSeq = 0;
  RemoteReplayWindow? _inbound;
  RemoteCredentials? _pairedCredentials;
  Completer<void>? _connectedCompleter;
  bool connected = false;

  Stream<RemoteEvent> get events => _events.stream;
  Stream<RemoteConnectionState> get connectionStates =>
      _connectionStates.stream;
  RemoteCredentials? get credentials => _credentials;

  static Uri wsUriFromRelay(String relayUrl) {
    final source = Uri.parse(relayUrl);
    final path = source.path.replaceFirst(RegExp(r'/+$'), '');
    return Uri(
      scheme: source.scheme == 'https' ? 'wss' : 'ws',
      userInfo: source.userInfo,
      host: source.host,
      port: source.hasPort ? source.port : null,
      path: '$path/ws',
    );
  }

  Future<RemoteCredentials> pair({
    required PairingPayload payload,
    required String deviceName,
    String platform = 'ios',
    String userAgent = 'HelmdeckMobile Flutter',
  }) async {
    _activePair = payload;
    _pairDeviceName = deviceName.trim().isEmpty
        ? 'Helmdeck Mobile'
        : deviceName.trim();
    _pairPlatform = platform;
    _pairUserAgent = userAgent;
    final relayUrl = payload.relayUrl;
    if (relayUrl == null || relayUrl.isEmpty) {
      throw StateError('Pairing payload does not include relayUrl');
    }
    await _open(relayUrl, desktopId: payload.desktopId);
    final completer = Completer<RemoteCredentials>();
    late StreamSubscription sub;
    sub = _credentialStream.listen((creds) {
      if (!completer.isCompleted) completer.complete(creds);
      sub.cancel();
    });
    return completer.future.timeout(const Duration(seconds: 30));
  }

  Future<void> connect(
    RemoteCredentials credentials, {
    String userAgent = 'HelmdeckMobile Flutter',
  }) async {
    _credentials = credentials;
    _pairUserAgent = userAgent;
    await _open(credentials.relayUrl, desktopId: credentials.desktopId);
    await _connectedCompleter?.future.timeout(const Duration(seconds: 15));
  }

  Future<RemoteComputerInfo> computerInfo() async {
    final result = await rpc('desktop.info');
    return RemoteComputerInfo.fromJson((result as Map).cast<String, Object?>());
  }

  Future<JsonMap> usageDashboard({
    String range = '7',
    String projectId = '',
    String engine = '',
    int limit = 50,
    int offset = 0,
  }) async {
    final result = await rpc('usage.dashboard', {
      'range': range,
      'projectId': projectId,
      'engine': engine,
      'limit': limit,
      'offset': offset,
    });
    return (result as Map).cast<String, Object?>();
  }

  Future<JsonMap> usageTurn(String turnId) async {
    final result = await rpc('usage.turn', {'turnId': turnId});
    return (result as Map).cast<String, Object?>();
  }

  Future<JsonMap> usageLimits({bool force = false}) async {
    final result = await rpc('usage.limits', {'force': force});
    return (result as Map).cast<String, Object?>();
  }

  Future<List<RemoteProject>> listProjects() async {
    final result = await rpc('projects.list');
    final rows = result is List ? result : const [];
    return rows
        .whereType<Map>()
        .map((row) => RemoteProject.fromJson(row.cast<String, Object?>()))
        .toList();
  }

  Future<RemoteProject> createProject({
    required String name,
    bool initGit = true,
  }) async {
    final result = await rpc('projects.create', {
      'name': name,
      // Older desktop builds still honor this field. New builds enforce the
      // same root server-side and ignore attempts to override it.
      'parentDir': '~/Projects',
      'initGit': initGit,
    });
    final map = (result as Map).cast<String, Object?>();
    return RemoteProject.fromJson(
      (map['project'] as Map).cast<String, Object?>(),
    );
  }

  Future<RemoteProject> addExistingProject(String path) async {
    final result = await rpc('projects.add', {'path': path});
    final map = (result as Map).cast<String, Object?>();
    return RemoteProject.fromJson(
      (map['project'] as Map).cast<String, Object?>(),
    );
  }

  Future<RemoteWorktreeOptions> worktreeOptions(String projectId) async {
    final result = await rpc('worktrees.options', {'projectId': projectId});
    return RemoteWorktreeOptions.fromJson(
      (result as Map).cast<String, Object?>(),
    );
  }

  Future<RemoteProject> createWorktree({
    required String projectId,
    required String branch,
    String base = '',
    String baseDir = '',
    bool provision = true,
  }) async {
    final result = await rpc('worktrees.create', {
      'projectId': projectId,
      'branch': branch,
      'base': base,
      'baseDir': baseDir,
      'provision': provision,
    });
    final map = (result as Map).cast<String, Object?>();
    return RemoteProject.fromJson(
      (map['project'] as Map).cast<String, Object?>(),
    );
  }

  Future<JsonMap> projectSnapshot(String projectId) async {
    final result = await rpc('project.snapshot', {'projectId': projectId});
    return (result as Map).cast<String, Object?>();
  }

  Future<JsonMap> chatBatch(String projectId, Object? cursor) async {
    final result = await rpc('project.chatBatch', {
      'projectId': projectId,
      'cursor': cursor,
    });
    return (result as Map).cast<String, Object?>();
  }

  Future<JsonMap> syncEvents(
    String projectId, {
    required int afterSequence,
    int limit = 500,
  }) async {
    final result = await rpc('events.sync', {
      'projectId': projectId,
      'afterSequence': afterSequence,
      'limit': limit,
    });
    return (result as Map).cast<String, Object?>();
  }

  Future<void> acknowledgeEvents(String projectId, int sequence) async {
    await rpc('events.ack', {'projectId': projectId, 'sequence': sequence});
  }

  Future<RemoteAgentState> startSession(
    String projectId, {
    bool resume = true,
  }) async {
    final result = await rpc('session.start', {
      'projectId': projectId,
      'resume': resume,
    });
    final map = (result as Map).cast<String, Object?>();
    return RemoteAgentState.fromJson(
      (map['agentState'] as Map?)?.cast<String, Object?>(),
    );
  }

  Future<RemoteProject> switchEngine(
    String projectId, {
    required String target,
    RemoteEngineSwitchMode mode = RemoteEngineSwitchMode.full,
  }) async {
    final result = await rpc('engine.switch', {
      'projectId': projectId,
      'target': target,
      'mode': mode.wireName,
    });
    final map = (result as Map).cast<String, Object?>();
    return RemoteProject.fromJson(
      (map['project'] as Map).cast<String, Object?>(),
    );
  }

  /// Engine name to subscription state: `active`, `attention`, `signed-out` or
  /// `not-installed`.
  Future<Map<String, String>> integrationStates() async {
    final result = await rpc('integrations.status');
    return {
      for (final item in (result as List).cast<Map>())
        '${item['engine']}': '${item['state']}',
    };
  }

  Future<List<RemoteAgentModel>> agentModels(
    String projectId, {
    required String engine,
  }) async {
    final result = await rpc('engine.models', {
      'projectId': projectId,
      'engine': engine,
    });
    return (result as List)
        .map(
          (item) =>
              RemoteAgentModel.fromJson((item as Map).cast<String, Object?>()),
        )
        .where((model) => model.id.isNotEmpty)
        .toList();
  }

  Future<List<RemoteProject>> setAgentModel(
    String projectId, {
    required String engine,
    required String model,
  }) async {
    final result = await rpc('model.set', {
      'projectId': projectId,
      'engine': engine,
      'model': model,
    });
    return ((result as Map)['projects'] as List)
        .map(
          (item) =>
              RemoteProject.fromJson((item as Map).cast<String, Object?>()),
        )
        .toList();
  }

  Future<void> sendChat(
    String projectId,
    String text, {
    List<JsonMap> attachments = const [],
    String clientMessageId = '',
    bool force = false,
    String taskId = '',
  }) async {
    await rpc('chat.send', {
      'projectId': projectId,
      'text': text,
      'attachments': attachments,
      'clientMessageId': clientMessageId,
      'force': force,
      if (taskId.isNotEmpty) 'taskId': taskId,
    });
  }

  Future<RemoteTaskBoard> tasks(String projectId) =>
      _taskBoard('tasks.list', {'projectId': projectId});

  Future<RemoteTaskBoard> updateTask(
    String projectId,
    String taskId,
    JsonMap patch,
  ) => _taskBoard('tasks.update', {
    'projectId': projectId,
    'taskId': taskId,
    'patch': patch,
  });

  Future<RemoteTaskBoard> removeTask(String projectId, String taskId) =>
      _taskBoard('tasks.remove', {'projectId': projectId, 'taskId': taskId});

  Future<RemoteTaskBoard> saveTaskPrompt(
    String projectId,
    RemoteTaskPrompt prompt,
  ) => _taskBoard('tasks.savePrompt', {
    'projectId': projectId,
    'prompt': {
      if (prompt.id.isNotEmpty) 'id': prompt.id,
      'label': prompt.label,
      'prompt': prompt.prompt,
    },
  });

  Future<RemoteTaskBoard> removeTaskPrompt(String projectId, String promptId) =>
      _taskBoard('tasks.removePrompt', {
        'projectId': projectId,
        'promptId': promptId,
      });

  /// The conversation of one task; it stays complete when the chat moves on.
  Future<List<ChatRecord>> taskMessages(String projectId, String taskId) async {
    final result = await rpc('tasks.messages', {
      'projectId': projectId,
      'taskId': taskId,
    });
    return ((result as Map)['messages'] as List? ?? const [])
        .whereType<Map>()
        .map(
          (row) => ChatRecord({
            'id': row['id'],
            'kind': 'bubble',
            'cls': row['role'],
            'text': row['text'],
          }),
        )
        .toList();
  }

  Future<RemoteTaskBoard> _taskBoard(String method, JsonMap params) async {
    final result = await rpc(method, params);
    return RemoteTaskBoard.fromJson((result as Map).cast<String, Object?>());
  }

  Future<void> interrupt(String projectId) async {
    await rpc('session.interrupt', {'projectId': projectId});
  }

  Future<bool> answerQuestion(
    String projectId,
    String requestId,
    Map<String, String> answers,
  ) async {
    final result = await rpc('question.answer', {
      'projectId': projectId,
      'requestId': requestId,
      'answers': answers,
    });
    return result is Map && result['ok'] == true;
  }

  Future<String> readFile(String projectId, String path) async {
    final result = await rpc('fs.readFile', {
      'projectId': projectId,
      'path': path,
    });
    return result?.toString() ?? '';
  }

  Future<List<RemoteFileEntry>> listDirectory(
    String projectId, [
    String path = '',
  ]) async {
    final result = await rpc('fs.list', {'projectId': projectId, 'path': path});
    return (result as List? ?? const [])
        .whereType<Map>()
        .map((row) => RemoteFileEntry.fromJson(row.cast<String, Object?>()))
        .toList();
  }

  Future<RemoteDirectoryListing> listDirectories([String path = '']) async {
    final result = await rpc('fs.directories', {'path': path});
    return RemoteDirectoryListing.fromJson(
      (result as Map).cast<String, Object?>(),
    );
  }

  Future<RemoteFileContent> readFileContent(
    String projectId,
    String path,
  ) async {
    final result = await rpc('fs.read', {'projectId': projectId, 'path': path});
    return RemoteFileContent.fromJson((result as Map).cast<String, Object?>());
  }

  /// Saves a project file to [target] in parts. Only free space on the phone
  /// limits the size. A lost connection continues from the last saved part.
  Future<void> downloadFile(
    String projectId,
    String path,
    File target, {
    RemoteTransferProgress? onProgress,
    bool Function()? isCancelled,
    Duration retryDelay = const Duration(seconds: 3),
  }) async {
    if (!connected) {
      throw StateError('The computer is offline. Reconnect to open this file.');
    }
    var stopped = false;
    void checkCancelled() {
      if (stopped || (isCancelled?.call() ?? false)) {
        throw const RemoteTransferCancelled();
      }
    }

    Future<_RemoteFilePart> fetch(String path, int offset) async {
      final result = await _transferRpc(
        'fs.readChunk',
        {'projectId': projectId, 'path': path, 'offset': offset},
        checkCancelled: checkCancelled,
        retryDelay: retryDelay,
      );
      return _RemoteFilePart.fromJson(result);
    }

    final first = await fetch(path, 0);
    final partBytes = first.data.length;
    if (partBytes == 0 && first.size > 0) {
      throw const FormatException('The computer sent an empty file part.');
    }
    final output = await target.open(mode: FileMode.write);
    try {
      var received = 0;
      void save(int offset, _RemoteFilePart part) {
        checkCancelled();
        if (part.size != first.size ||
            part.mtimeMs != first.mtimeMs ||
            part.data.length != min(partBytes, first.size - offset)) {
          throw StateError('The file changed during the download. Try again.');
        }
        output
          ..setPositionSync(offset)
          ..writeFromSync(part.data);
        received += part.data.length;
        onProgress?.call(received, first.size);
      }

      save(0, first);
      var next = partBytes;
      Future<void> worker() async {
        try {
          while (next < first.size) {
            final offset = next;
            next += partBytes;
            save(offset, await fetch(first.path, offset));
          }
        } catch (_) {
          stopped = true;
          rethrow;
        }
      }

      // Parallel requests hide the network delay between parts.
      await Future.wait([worker(), worker(), worker()]);
    } finally {
      await output.close();
    }
  }

  /// Sends a large chat attachment in parts. The computer reports how much it
  /// has, so a repeated call continues an interrupted upload.
  Future<void> uploadAttachment(
    String projectId,
    String clientMessageId,
    String name,
    File source, {
    RemoteTransferProgress? onProgress,
    bool Function()? isCancelled,
    Duration retryDelay = const Duration(seconds: 3),
  }) async {
    Future<int> send(int offset, Uint8List data) async {
      final result = await _transferRpc(
        'fs.uploadChunk',
        {
          'projectId': projectId,
          'clientMessageId': clientMessageId,
          'name': name,
          'offset': offset,
          'data': base64Encode(data),
        },
        checkCancelled: () {
          if (isCancelled?.call() ?? false) {
            throw const RemoteTransferCancelled();
          }
        },
        retryDelay: retryDelay,
      );
      return (result['received']! as num).toInt();
    }

    final size = await source.length();
    final input = await source.open();
    try {
      // An empty part only asks how much the computer already has.
      var received = await send(0, Uint8List(0));
      while (received < size) {
        onProgress?.call(received, size);
        await input.setPosition(received);
        final data = await input.read(min(_uploadPartBytes, size - received));
        final next = await send(received, data);
        if (data.isEmpty || next != received + data.length) {
          throw StateError('The upload of $name was interrupted. Try again.');
        }
        received = next;
      }
      if (received != size) {
        throw StateError('The upload of $name was interrupted. Try again.');
      }
      onProgress?.call(size, size);
    } finally {
      await input.close();
    }
  }

  /// Repeats a request while the connection is down, but not after an error
  /// that the computer reported.
  Future<JsonMap> _transferRpc(
    String method,
    JsonMap params, {
    required void Function() checkCancelled,
    required Duration retryDelay,
  }) async {
    for (var attempt = 1; ; attempt += 1) {
      checkCancelled();
      try {
        return (await rpc(method, params) as Map).cast<String, Object?>();
      } on RemoteRpcError {
        rethrow;
      } catch (_) {
        if (attempt >= 20) rethrow;
        await Future<void>.delayed(retryDelay);
      }
    }
  }

  Future<List<RemoteGitChange>> gitStatus(String projectId) async {
    final result = await rpc('git.status', {'projectId': projectId});
    final map = (result as Map).cast<String, Object?>();
    return (map['changes'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => RemoteGitChange.fromJson(row.cast<String, Object?>()))
        .toList();
  }

  Future<String> gitDiff(String projectId, RemoteGitChange change) async {
    final result = await rpc('git.diff', {
      'projectId': projectId,
      'path': change.path,
      'status': change.status,
      'oldPath': change.oldPath ?? '',
    });
    return ((result as Map)['diff'] as String?) ?? '';
  }

  Future<void> writeFile(String projectId, String path, String content) async {
    await rpc('fs.writeFile', {
      'projectId': projectId,
      'path': path,
      'content': content,
    });
  }

  Future<void> openTerminal(
    String projectId, {
    int cols = 80,
    int rows = 24,
  }) async {
    await rpc('term.open', {
      'projectId': projectId,
      'cols': cols,
      'rows': rows,
    });
  }

  Future<void> sendTerminalInput(String projectId, String data) async {
    await rpc('term.input', {'projectId': projectId, 'data': data});
  }

  Future<void> resizeTerminal(
    String projectId, {
    required int cols,
    required int rows,
  }) async {
    await rpc('term.resize', {
      'projectId': projectId,
      'cols': cols,
      'rows': rows,
    });
  }

  Future<Object?> rpc(String method, [JsonMap params = const {}]) async {
    final creds = _credentials;
    if (creds == null) throw StateError('Helmdeck Remote is not connected');
    final socket = _socket;
    if (socket == null) throw StateError('Helmdeck Remote socket is not open');

    final context = _sessionContext;
    if (context == null) throw StateError('Helmdeck Remote is not connected');

    final id = 'r${++_rpcSeq}';
    final request = {
      'id': id,
      'method': method,
      'params': params,
      'seq': ++_outSeq,
    };
    final secret = creds.deviceSecret;
    final cipher = method == 'fs.uploadChunk'
        ? await _encryptLarge(secret, context, request)
        : await encryptJson(secret, context, request);
    final completer = Completer<Object?>();
    _rpc[id] = completer;
    final frameCount = _sendRaw({
      'type': 'phone:rpc',
      'desktopId': creds.desktopId,
      'deviceId': creds.deviceId,
      'cipher': cipher.toJson(),
    });
    // One file part can take long on a slow link, in either direction.
    final timeout = frameCount > 1 || method.startsWith('fs.')
        ? const Duration(minutes: 2)
        : const Duration(seconds: 30);
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _rpc.remove(id);
        throw TimeoutException('RPC timed out', timeout);
      },
    );
  }

  Future<void> close() async {
    await _closeSocket(emitState: true);
  }

  Future<void> _closeSocket({required bool emitState}) async {
    connected = false;
    _resetSession();
    _socketGeneration += 1;
    final socket = _socket;
    _socket = null;
    await socket?.sink.close();
    final completer = _connectedCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.completeError(StateError('Remote closed'));
    }
    _connectedCompleter = null;
    for (final pending in _rpc.values) {
      if (!pending.isCompleted) {
        pending.completeError(StateError('Remote closed'));
      }
    }
    _rpc.clear();
    if (emitState) {
      _connectionStates.add(
        const RemoteConnectionState(RemoteConnectionPhase.disconnected),
      );
    }
  }

  void _resetSession() {
    _phoneNonce = null;
    _sessionContext = null;
    _outSeq = 0;
    _inbound = null;
    _pairedCredentials = null;
  }

  final StreamController<RemoteCredentials> _credentialController =
      StreamController<RemoteCredentials>.broadcast();
  Stream<RemoteCredentials> get _credentialStream =>
      _credentialController.stream;

  Future<void> _open(String relayUrl, {required String desktopId}) async {
    await _closeSocket(emitState: false);
    _connectionStates.add(
      const RemoteConnectionState(RemoteConnectionPhase.connecting),
    );
    _connectedCompleter = Completer<void>();
    final generation = ++_socketGeneration;
    final socket = _socketFactory(wsUriFromRelay(relayUrl));
    _socket = socket;
    socket.stream.listen(
      (raw) {
        if (generation != _socketGeneration) return;
        _handleMessage(raw, relayUrl).catchError((Object error) {
          if (generation == _socketGeneration) _connectionFailed(error);
        });
      },
      onDone: () {
        if (generation == _socketGeneration) {
          _resetSession();
          _connectionFailed(StateError('Remote disconnected'));
        }
      },
      onError: (Object error) {
        if (generation == _socketGeneration) {
          _resetSession();
          _connectionFailed(error);
        }
      },
    );
    _sendRaw({'type': 'phone:hello', 'desktopId': desktopId});
  }

  void _connectionFailed(Object error) {
    connected = false;
    final message = error.toString().replaceFirst('Bad state: ', '');
    final completer = _connectedCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.completeError(StateError(message));
    }
    _connectionStates.add(
      RemoteConnectionState(RemoteConnectionPhase.error, message: message),
    );
  }

  Future<void> _handleMessage(Object? raw, String relayUrl) async {
    final message = jsonDecode(raw as String) as Map<String, Object?>;
    if (message['type'] == 'desktop:chunk') {
      final complete = _incomingChunks.accept(
        message,
        sourceId:
            message['relaySessionId'] as String? ??
            _credentials?.desktopId ??
            _activePair?.desktopId ??
            'desktop',
      );
      if (complete != null) {
        await _handleMessage(jsonEncode(complete), relayUrl);
      }
      return;
    }
    switch (message['type']) {
      case 'relay:phone-ready':
        await _handlePhoneReady(message);
        return;
      case 'desktop:pair-ok':
        await _handlePairOk(message, relayUrl);
        return;
      case 'desktop:connected':
        await _handleConnected(message);
        return;
      case 'desktop:rpc-result':
        await _handleRpcResult(message);
        return;
      case 'desktop:event':
        await _handleDesktopEvent(message);
        return;
      case 'desktop:error':
        throw StateError(
          message['message'] as String? ?? 'Desktop rejected this device',
        );
    }
  }

  Future<void> _handlePhoneReady(JsonMap message) async {
    final pair = _activePair;
    final creds = _credentials;
    if (pair != null) {
      final cipher =
          await encryptJson(pair.pairingSecret, 'pair:${pair.pairingId}', {
            'pairingSecret': pair.pairingSecret,
            'name': _pairDeviceName,
            'platform': _pairPlatform,
            'publicKey': 'flutter-${randomId()}',
            'userAgent': _pairUserAgent,
          });
      _sendRaw({
        'type': 'phone:pair',
        'desktopId': pair.desktopId,
        'pairingId': pair.pairingId,
        'cipher': cipher.toJson(),
      });
    } else if (creds != null) {
      await _sendConnect(creds);
    }
  }

  Future<void> _sendConnect(RemoteCredentials creds) async {
    final nonce = randomNonce();
    _phoneNonce = nonce;
    final cipher = await encryptJson(
      creds.deviceSecret,
      'device:${creds.deviceId}',
      {'userAgent': _pairUserAgent, 'v': remoteProtocolVersion, 'nonce': nonce},
    );
    _sendRaw({
      'type': 'phone:connect',
      'desktopId': creds.desktopId,
      'deviceId': creds.deviceId,
      'cipher': cipher.toJson(),
    });
  }

  int _sendRaw(JsonMap message) {
    final socket = _socket;
    if (socket == null) throw StateError('Helmdeck Remote socket is not open');
    final frames = chunkRemoteMessage(
      message,
      chunkType: 'phone:chunk',
      transferId: randomId(),
      route: {
        if (message['desktopId'] != null) 'desktopId': message['desktopId'],
        if (message['deviceId'] != null) 'deviceId': message['deviceId'],
      },
    );
    for (final frame in frames) {
      socket.sink.add(jsonEncode(frame));
    }
    return frames.length;
  }

  Future<void> _handlePairOk(JsonMap message, String relayUrl) async {
    final pair = _activePair;
    if (pair == null) return;
    final box = EncryptedBox.fromJson(
      (message['cipher'] as Map).cast<String, Object?>(),
    );
    final ack =
        (await decryptJson(pair.pairingSecret, 'pair:${pair.pairingId}', box)
                as Map)
            .cast<String, Object?>();
    final credentials = RemoteCredentials(
      relayUrl: relayUrl,
      desktopId: pair.desktopId,
      deviceId: ack['deviceId'] as String,
      deviceSecret: ack['deviceSecret'] as String,
    );
    _credentials = credentials;
    _activePair = null;
    // The desktop opens no session on pairing; open it with phone:connect and
    // report the credentials once desktop:connected arrives.
    _pairedCredentials = credentials;
    await _sendConnect(credentials);
  }

  Future<void> _handleConnected(JsonMap message) async {
    final creds = _credentials;
    if (creds == null) return;
    final box = EncryptedBox.fromJson(
      (message['cipher'] as Map).cast<String, Object?>(),
    );
    final payload =
        (await decryptJson(creds.deviceSecret, 'device:${creds.deviceId}', box)
                as Map)
            .cast<String, Object?>();
    final phoneNonce = _phoneNonce;
    final desktopNonce = payload['nonce'];
    if (payload['v'] != remoteProtocolVersion ||
        phoneNonce == null ||
        payload['phoneNonce'] != phoneNonce ||
        desktopNonce is! String ||
        desktopNonce.isEmpty) {
      return;
    }
    _phoneNonce = null;
    _sessionContext = sessionContext(creds.deviceId, phoneNonce, desktopNonce);
    _outSeq = 0;
    _inbound = RemoteReplayWindow();
    connected = true;
    final completer = _connectedCompleter;
    if (completer != null && !completer.isCompleted) completer.complete();
    _connectionStates.add(
      const RemoteConnectionState(RemoteConnectionPhase.connected),
    );
    final paired = _pairedCredentials;
    if (paired != null) {
      _pairedCredentials = null;
      _credentialController.add(paired);
    }
  }

  Future<void> _handleRpcResult(JsonMap message) async {
    final creds = _credentials;
    final context = _sessionContext;
    final inbound = _inbound;
    if (creds == null || context == null || inbound == null) return;
    final box = EncryptedBox.fromJson(
      (message['cipher'] as Map).cast<String, Object?>(),
    );
    final payload =
        (await _decryptLarge(creds.deviceSecret, context, box) as Map)
            .cast<String, Object?>();
    if (!inbound.accept(payload['seq'])) return;
    final id = payload['id'] as String?;
    final pending = id == null ? null : _rpc.remove(id);
    if (pending == null || pending.isCompleted) return;
    final error = payload['error'];
    if (error != null) {
      pending.completeError(RemoteRpcError(error.toString()));
    } else {
      pending.complete(payload['result']);
    }
  }

  Future<void> _handleDesktopEvent(JsonMap message) async {
    final creds = _credentials;
    final context = _sessionContext;
    final inbound = _inbound;
    if (creds == null || context == null || inbound == null) return;
    final box = EncryptedBox.fromJson(
      (message['cipher'] as Map).cast<String, Object?>(),
    );
    final payload = (await decryptJson(creds.deviceSecret, context, box) as Map)
        .cast<String, Object?>();
    if (!inbound.accept(payload['seq'])) return;
    _events.add(
      RemoteEvent(
        projectId: payload['projectId'] as String? ?? '',
        event: payload['event'] as String? ?? '',
        data: payload['data'],
        sequence: (payload['sequence'] as num?)?.toInt() ?? 0,
        eventId: payload['eventId'] as String? ?? '',
      ),
    );
  }
}

class _RemoteFilePart {
  const _RemoteFilePart({
    required this.path,
    required this.size,
    required this.mtimeMs,
    required this.data,
  });

  factory _RemoteFilePart.fromJson(Map<String, Object?> json) =>
      _RemoteFilePart(
        path: json['path']! as String,
        size: (json['size']! as num).toInt(),
        mtimeMs: json['mtimeMs']! as num,
        data: base64Decode(json['data']! as String),
      );

  final String path;
  final int size;
  final num mtimeMs;
  final Uint8List data;
}
