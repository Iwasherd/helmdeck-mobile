import 'dart:convert';

enum RemoteConnectionPhase { disconnected, connecting, connected, error }

class RemoteConnectionState {
  const RemoteConnectionState(this.phase, {this.message = ''});

  final RemoteConnectionPhase phase;
  final String message;

  bool get isConnected => phase == RemoteConnectionPhase.connected;
}

class EncryptedBox {
  const EncryptedBox({
    required this.alg,
    required this.iv,
    required this.data,
    required this.tag,
  });

  factory EncryptedBox.fromJson(Map<String, Object?> json) {
    return EncryptedBox(
      alg: json['alg'] as String? ?? '',
      iv: json['iv'] as String? ?? '',
      data: json['data'] as String? ?? '',
      tag: json['tag'] as String? ?? '',
    );
  }

  final String alg;
  final String iv;
  final String data;
  final String tag;

  Map<String, Object?> toJson() => {
    'alg': alg,
    'iv': iv,
    'data': data,
    'tag': tag,
  };
}

class PairingPayload {
  const PairingPayload({
    required this.desktopId,
    required this.pairingId,
    required this.pairingSecret,
    this.relayUrl,
    this.desktopPublicKey,
    this.scopes = const [],
  });

  factory PairingPayload.fromJson(Map<String, Object?> json) {
    if (json['type'] != 'deck-remote-pair') {
      throw const FormatException('Not a Helmdeck Remote pairing payload');
    }
    final payload = PairingPayload(
      desktopId: json['desktopId'] as String? ?? '',
      desktopPublicKey: json['desktopPublicKey'] as String?,
      pairingId: json['pairingId'] as String? ?? '',
      pairingSecret: json['pairingSecret'] as String? ?? '',
      relayUrl: json['relayUrl'] as String?,
      scopes:
          (json['scopes'] as List?)?.whereType<String>().toList() ?? const [],
    );
    if (payload.desktopId.isEmpty ||
        payload.pairingId.isEmpty ||
        payload.pairingSecret.isEmpty) {
      throw const FormatException('Pairing payload is missing credentials');
    }
    if (payload.relayUrl == null || payload.relayUrl!.isEmpty) {
      throw const FormatException('Pairing payload is missing relayUrl');
    }
    return payload;
  }

  factory PairingPayload.fromText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Pairing payload is empty');
    }
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map) {
      throw const FormatException('Pairing payload must be a JSON object');
    }
    return PairingPayload.fromJson(decoded.cast<String, Object?>());
  }

  final String desktopId;
  final String? desktopPublicKey;
  final String pairingId;
  final String pairingSecret;
  final String? relayUrl;
  final List<String> scopes;
}

class RemoteCredentials {
  const RemoteCredentials({
    required this.relayUrl,
    required this.desktopId,
    required this.deviceId,
    required this.deviceSecret,
  });

  factory RemoteCredentials.fromJson(Map<String, Object?> json) {
    return RemoteCredentials(
      relayUrl: json['relayUrl'] as String? ?? '',
      desktopId: json['desktopId'] as String? ?? '',
      deviceId: json['deviceId'] as String? ?? '',
      deviceSecret: json['deviceSecret'] as String? ?? '',
    );
  }

  final String relayUrl;
  final String desktopId;
  final String deviceId;
  final String deviceSecret;

  Map<String, Object?> toJson() => {
    'relayUrl': relayUrl,
    'desktopId': desktopId,
    'deviceId': deviceId,
    'deviceSecret': deviceSecret,
  };
}

class RemoteComputerInfo {
  const RemoteComputerInfo({
    required this.name,
    required this.version,
    required this.platform,
  });

  factory RemoteComputerInfo.fromJson(Map<String, Object?> json) {
    return RemoteComputerInfo(
      name: json['name'] as String? ?? 'Helmdeck computer',
      version: json['version'] as String? ?? '',
      platform: json['platform'] as String? ?? '',
    );
  }

  final String name;
  final String version;
  final String platform;
}

class RemoteAgentState {
  const RemoteAgentState({
    this.connected = false,
    this.busy = false,
    this.status = 'disconnected',
    this.updatedAt,
  });

  factory RemoteAgentState.fromJson(Map<String, Object?>? json) {
    return RemoteAgentState(
      connected: json?['connected'] == true,
      busy: json?['busy'] == true,
      status: json?['status'] as String? ?? 'disconnected',
      updatedAt: json?['updatedAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (json!['updatedAt'] as num).toInt(),
            )
          : null,
    );
  }

  final bool connected;
  final bool busy;
  final String status;
  final DateTime? updatedAt;

  RemoteAgentState copyWith({
    bool? connected,
    bool? busy,
    String? status,
    DateTime? updatedAt,
  }) {
    return RemoteAgentState(
      connected: connected ?? this.connected,
      busy: busy ?? this.busy,
      status: status ?? this.status,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class RemoteQuestionOption {
  const RemoteQuestionOption({required this.label, this.description = ''});

  factory RemoteQuestionOption.fromJson(Map<String, Object?> json) {
    return RemoteQuestionOption(
      label: json['label'] as String? ?? '',
      description: json['description'] as String? ?? '',
    );
  }

  final String label;
  final String description;
}

class RemoteQuestionPrompt {
  const RemoteQuestionPrompt({
    required this.question,
    required this.options,
    this.multiSelect = false,
  });

  factory RemoteQuestionPrompt.fromJson(Map<String, Object?> json) {
    return RemoteQuestionPrompt(
      question: json['question'] as String? ?? '',
      multiSelect: json['multiSelect'] == true,
      options: (json['options'] as List? ?? const [])
          .whereType<Map>()
          .map(
            (option) =>
                RemoteQuestionOption.fromJson(option.cast<String, Object?>()),
          )
          .toList(),
    );
  }

  final String question;
  final bool multiSelect;
  final List<RemoteQuestionOption> options;
}

class RemoteQuestionRequest {
  const RemoteQuestionRequest({
    required this.requestId,
    required this.projectId,
    required this.questions,
    this.engineLabel = 'Agent',
  });

  factory RemoteQuestionRequest.fromJson(Map<String, Object?> json) {
    return RemoteQuestionRequest(
      requestId: json['requestId'] as String? ?? '',
      projectId: json['projectId'] as String? ?? '',
      engineLabel: json['engineLabel'] as String? ?? 'Agent',
      questions: (json['questions'] as List? ?? const [])
          .whereType<Map>()
          .map(
            (question) =>
                RemoteQuestionPrompt.fromJson(question.cast<String, Object?>()),
          )
          .toList(),
    );
  }

  final String requestId;
  final String projectId;
  final String engineLabel;
  final List<RemoteQuestionPrompt> questions;
}

enum RemoteEngineSwitchMode {
  full,
  silent,
  fresh;

  String get wireName => name;
}

class RemoteAgentModel {
  const RemoteAgentModel({required this.id, required this.name});

  factory RemoteAgentModel.fromJson(Map<String, Object?> json) {
    final id = json['id'] as String? ?? '';
    return RemoteAgentModel(id: id, name: json['name'] as String? ?? id);
  }

  final String id;
  final String name;
}

/// Agent engines of the desktop, in the order the phone shows them.
const agentEngines = ['codex', 'claude', 'grok', 'google'];

class RemoteProject {
  const RemoteProject({
    required this.id,
    required this.name,
    required this.dir,
    this.engine,
    this.model = '',
    this.codexModel = '',
    this.grokModel = '',
    this.googleModel = '',
    this.worktree = false,
    this.pending = 0,
    this.agentState = const RemoteAgentState(),
  });

  factory RemoteProject.fromJson(Map<String, Object?> json) {
    return RemoteProject(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      dir: json['dir'] as String? ?? '',
      engine: json['engine'] as String?,
      model: json['model'] as String? ?? '',
      codexModel: json['codexModel'] as String? ?? '',
      grokModel: json['grokModel'] as String? ?? '',
      googleModel: json['googleModel'] as String? ?? '',
      worktree:
          json['worktree'] == true ||
          json['worktree'] is Map ||
          (json['parentId'] as String? ?? '').isNotEmpty,
      pending: (json['pending'] as num?)?.toInt() ?? 0,
      agentState: RemoteAgentState.fromJson(
        (json['agentState'] as Map?)?.cast<String, Object?>(),
      ),
    );
  }

  final String id;
  final String name;
  final String dir;
  final String? engine;
  final String model;
  final String codexModel;
  final String grokModel;
  final String googleModel;

  /// A missing or unknown engine follows the desktop default: Codex.
  String get agentEngine => agentEngines.contains(engine) ? engine! : 'codex';
  String get selectedModel => switch (agentEngine) {
    'claude' => model,
    'grok' => grokModel,
    'google' => googleModel,
    _ => codexModel,
  };
  final bool worktree;
  final int pending;
  final RemoteAgentState agentState;
}

class RemoteWorktreeOptions {
  const RemoteWorktreeOptions({
    required this.mainDir,
    required this.currentBranch,
    required this.branches,
    required this.worktreesDir,
  });

  factory RemoteWorktreeOptions.fromJson(Map<String, Object?> json) {
    return RemoteWorktreeOptions(
      mainDir: json['mainDir'] as String? ?? '',
      currentBranch: json['currentBranch'] as String? ?? '',
      branches:
          (json['branches'] as List?)?.whereType<String>().toList() ?? const [],
      worktreesDir: json['worktreesDir'] as String? ?? '',
    );
  }

  final String mainDir;
  final String currentBranch;
  final List<String> branches;
  final String worktreesDir;
}

class RemoteFileEntry {
  const RemoteFileEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    this.isSymlink = false,
    this.size = 0,
    this.modifiedAt,
  });

  factory RemoteFileEntry.fromJson(Map<String, Object?> json) {
    return RemoteFileEntry(
      name: json['name'] as String? ?? '',
      path: json['path'] as String? ?? '',
      isDirectory: json['isDir'] == true,
      isSymlink: json['isSymlink'] == true,
      size: (json['size'] as num?)?.toInt() ?? 0,
      modifiedAt: json['mtimeMs'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (json['mtimeMs'] as num).toInt(),
            )
          : null,
    );
  }

  final String name;
  final String path;
  final bool isDirectory;
  final bool isSymlink;
  final int size;
  final DateTime? modifiedAt;
}

class RemoteDirectoryEntry {
  const RemoteDirectoryEntry({required this.name, required this.path});

  factory RemoteDirectoryEntry.fromJson(Map<String, Object?> json) {
    return RemoteDirectoryEntry(
      name: json['name'] as String? ?? '',
      path: json['path'] as String? ?? '',
    );
  }

  final String name;
  final String path;
}

class RemoteDirectoryListing {
  const RemoteDirectoryListing({
    required this.homePath,
    required this.path,
    required this.entries,
    this.parentPath,
  });

  factory RemoteDirectoryListing.fromJson(Map<String, Object?> json) {
    return RemoteDirectoryListing(
      homePath: json['homePath'] as String? ?? '',
      path: json['path'] as String? ?? '',
      parentPath: json['parentPath'] as String?,
      entries: (json['entries'] as List? ?? const [])
          .whereType<Map>()
          .map(
            (entry) =>
                RemoteDirectoryEntry.fromJson(entry.cast<String, Object?>()),
          )
          .toList(),
    );
  }

  final String homePath;
  final String path;
  final String? parentPath;
  final List<RemoteDirectoryEntry> entries;
}

class RemoteFileContent {
  const RemoteFileContent({
    this.content = '',
    this.contentBase64 = '',
    this.mediaType = '',
    this.size = 0,
    this.binary = false,
    this.tooLarge = false,
  });

  factory RemoteFileContent.fromJson(Map<String, Object?> json) {
    return RemoteFileContent(
      content: json['content'] as String? ?? '',
      contentBase64: json['contentBase64'] as String? ?? '',
      mediaType: json['mediaType'] as String? ?? '',
      size: (json['size'] as num?)?.toInt() ?? 0,
      binary: json['binary'] == true,
      tooLarge: json['tooLarge'] == true,
    );
  }

  final String content;
  final String contentBase64;
  final String mediaType;
  final int size;
  final bool binary;
  final bool tooLarge;
}

class RemoteGitChange {
  const RemoteGitChange({
    required this.status,
    required this.path,
    this.oldPath,
    this.repo = '',
    this.branch = '',
  });

  factory RemoteGitChange.fromJson(Map<String, Object?> json) {
    return RemoteGitChange(
      status: json['status'] as String? ?? '',
      path: json['path'] as String? ?? '',
      oldPath: json['oldPath'] as String?,
      repo: json['repo'] as String? ?? '',
      branch: json['branch'] as String? ?? '',
    );
  }

  final String status;

  /// Relative to the project folder, so it starts with [repo] for a nested one.
  final String path;
  final String? oldPath;

  /// Folder of the nested repository, empty when the project is a repository.
  final String repo;
  final String branch;
}

/// A task the agent put on the board of a project.
/// A button of a task: a tap sends [prompt] to the agent. [id] is set for the
/// prompts of the user and empty for the actions the agent prepared.
class RemoteTaskPrompt {
  const RemoteTaskPrompt({
    required this.label,
    required this.prompt,
    this.id = '',
  });

  factory RemoteTaskPrompt.fromJson(Map<String, Object?> json) =>
      RemoteTaskPrompt(
        id: json['id'] as String? ?? '',
        label: json['label'] as String? ?? '',
        prompt: json['prompt'] as String? ?? '',
      );

  static List<RemoteTaskPrompt> list(Object? value) =>
      (value as List? ?? const [])
          .whereType<Map>()
          .map((row) => RemoteTaskPrompt.fromJson(row.cast<String, Object?>()))
          .toList();

  final String id;
  final String label;
  final String prompt;
}

class RemoteTask {
  const RemoteTask({
    required this.id,
    required this.title,
    this.key = '',
    this.url = '',
    this.summary = '',
    this.steps = const [],
    this.step = 0,
    this.state = 'active',
    this.pinned = false,
    this.messageCount = 0,
    this.actions = const [],
  });

  factory RemoteTask.fromJson(Map<String, Object?> json) => RemoteTask(
    id: json['id'] as String? ?? '',
    key: json['key'] as String? ?? '',
    title: json['title'] as String? ?? '',
    url: json['url'] as String? ?? '',
    summary: json['summary'] as String? ?? '',
    steps: (json['steps'] as List? ?? const []).whereType<String>().toList(),
    step: (json['step'] as num?)?.toInt() ?? 0,
    state: json['state'] as String? ?? 'active',
    pinned: json['pinned'] == true,
    messageCount: (json['messageCount'] as num?)?.toInt() ?? 0,
    actions: RemoteTaskPrompt.list(json['actions']),
  );

  final String id;

  /// Tracker key, empty for a task without a ticket.
  final String key;
  final String title;
  final String url;
  final String summary;
  final List<String> steps;

  /// Index of the current step in [steps].
  final int step;

  /// `active`, `waiting` (for another person) or `done`.
  final String state;
  final bool pinned;
  final int messageCount;

  /// What the agent offers for the current step.
  final List<RemoteTaskPrompt> actions;

  bool get done => state == 'done';
  bool get waiting => state == 'waiting';
  bool get lastStep => step >= steps.length - 1;
  String get label => key.isEmpty ? title : key;
  String get stepName => step < steps.length ? steps[step] : '';
}

class RemoteTaskBoard {
  const RemoteTaskBoard({
    this.tasks = const [],
    this.currentTaskId = '',
    this.prompts,
  });

  factory RemoteTaskBoard.fromJson(Map<String, Object?> json) =>
      RemoteTaskBoard(
        tasks: (json['tasks'] as List? ?? const [])
            .whereType<Map>()
            .map((row) => RemoteTask.fromJson(row.cast<String, Object?>()))
            .toList(),
        currentTaskId: json['currentTaskId'] as String? ?? '',
        prompts: json['prompts'] == null
            ? null
            : RemoteTaskPrompt.list(json['prompts']),
      );

  final List<RemoteTask> tasks;

  /// The task the current agent turn belongs to.
  final String currentTaskId;

  /// Prompts of the user; null when the desktop is too old to keep them.
  final List<RemoteTaskPrompt>? prompts;

  RemoteTask? get pinned => tasks.where((task) => task.pinned).firstOrNull;
  RemoteTask? byId(String id) =>
      tasks.where((task) => task.id == id).firstOrNull;
}

class ChatRecord {
  const ChatRecord(this.raw);

  final Map<String, Object?> raw;

  String get kind => raw['kind'] as String? ?? raw['type'] as String? ?? '';
  String get role => raw['role'] as String? ?? raw['cls'] as String? ?? '';
}
