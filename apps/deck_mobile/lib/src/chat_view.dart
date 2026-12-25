import 'dart:convert';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import 'app_state.dart';
import 'message_composer.dart';
import 'chat_links.dart';
import 'message_content.dart';
import 'question_card.dart';
import 'tasks_view.dart';

class ChatView extends StatefulWidget {
  const ChatView({
    required this.state,
    required this.chatKey,
    required this.records,
    required this.questions,
    required this.nextCursor,
    required this.loading,
    super.key,
  });

  final DeckMobileState state;
  final String chatKey;
  final List<ChatRecord> records;
  final List<RemoteQuestionRequest> questions;
  final Object? nextCursor;
  final bool loading;

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final scrollController = ScrollController();
  final Set<String> expandedTools = {};
  final Set<String> expandedGroups = {};
  bool awayFromBottom = false;
  int unseenRecords = 0;
  ChatFileSource? fileSource;

  @override
  void initState() {
    super.initState();
    scrollController.addListener(onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => jumpToBottom());
  }

  @override
  void didUpdateWidget(covariant ChatView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final projectChanged = oldWidget.chatKey != widget.chatKey;
    final recordsChanged =
        oldWidget.records.length != widget.records.length ||
        _lastText(oldWidget.records) != _lastText(widget.records) ||
        _questionIds(oldWidget.questions) != _questionIds(widget.questions);
    if (projectChanged) {
      expandedTools.clear();
      expandedGroups.clear();
      unseenRecords = 0;
      awayFromBottom = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => jumpToBottom());
    } else if (recordsChanged) {
      if (awayFromBottom) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => unseenRecords += 1);
        });
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) => animateToBottom());
      }
    }
  }

  @override
  void dispose() {
    scrollController
      ..removeListener(onScroll)
      ..dispose();
    super.dispose();
  }

  void onScroll() {
    if (!scrollController.hasClients) return;
    final next = scrollController.position.extentAfter > 140;
    if (next != awayFromBottom) {
      setState(() {
        awayFromBottom = next;
        if (!next) unseenRecords = 0;
      });
    }
  }

  void jumpToBottom() {
    if (!scrollController.hasClients) return;
    scrollController.jumpTo(scrollController.position.maxScrollExtent);
  }

  Future<void> animateToBottom() async {
    if (!scrollController.hasClients) return;
    await scrollController.animateTo(
      scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  /// Messages stay single; consecutive agent actions become one group.
  List<List<ChatRecord>> get _entries {
    final entries = <List<ChatRecord>>[];
    for (final record in widget.records) {
      final tool = record.kind == 'tool';
      if (tool && entries.isNotEmpty && entries.last.last.kind == 'tool') {
        entries.last.add(record);
      } else {
        entries.add([record]);
      }
    }
    return entries;
  }

  Widget _toggleSet(
    Set<String> open,
    String key,
    Widget Function(VoidCallback) build,
  ) => build(
    () => setState(() {
      if (!open.remove(key)) open.add(key);
    }),
  );

  Widget _entry(List<ChatRecord> entry) {
    final key = _recordKey(entry.first);
    if (entry.first.kind != 'tool') {
      return ChatRecordView(
        key: ValueKey(key),
        record: entry.first,
        fileSource: fileSource,
      );
    }
    return _toggleSet(
      expandedGroups,
      key,
      (toggle) => _ToolGroup(
        key: ValueKey('group-$key'),
        records: entry,
        expanded: expandedGroups.contains(key),
        onToggle: toggle,
        child: Column(
          children: [
            for (final record in entry)
              _toggleSet(
                expandedTools,
                _recordKey(record),
                (toggleTool) => ChatRecordView(
                  record: record,
                  toolExpanded: expandedTools.contains(_recordKey(record)),
                  onToggleTool: toggleTool,
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final computer = widget.state.activeComputer;
    final project = widget.state.activeProject;
    if (computer == null || project == null) {
      fileSource = null;
    } else if (fileSource?.computer != computer ||
        fileSource?.project.id != project.id) {
      fileSource = ChatFileSource(computer: computer, project: project);
    }
    final entries = _entries;
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              if (widget.records.isEmpty &&
                  widget.questions.isEmpty &&
                  !widget.loading)
                const _EmptyChat()
              else
                ListView.builder(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: entries.length + widget.questions.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      if (widget.nextCursor == null) {
                        return const SizedBox(height: 4);
                      }
                      return Center(
                        child: CupertinoButton(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          onPressed: widget.loading
                              ? null
                              : widget.state.loadOlder,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.loading)
                                const CupertinoActivityIndicator(radius: 8)
                              else
                                const Icon(CupertinoIcons.clock, size: 17),
                              const SizedBox(width: 7),
                              const Text('Load Earlier Messages'),
                            ],
                          ),
                        ),
                      );
                    }
                    final contentIndex = index - 1;
                    if (contentIndex < entries.length) {
                      return _entry(entries[contentIndex]);
                    }
                    final question =
                        widget.questions[contentIndex - entries.length];
                    return RemoteQuestionCard(
                      key: ValueKey(question.requestId),
                      request: question,
                      onAnswer: widget.state.answerQuestion,
                    );
                  },
                ),
              if (awayFromBottom)
                Positioned(
                  right: 16,
                  bottom: 14,
                  child: _ScrollToLatestButton(
                    unseen: unseenRecords,
                    onPressed: () {
                      setState(() => unseenRecords = 0);
                      animateToBottom();
                    },
                  ),
                ),
            ],
          ),
        ),
        PinnedTaskStrip(state: widget.state),
        MessageComposer(state: widget.state),
      ],
    );
  }

  String _recordKey(ChatRecord record) {
    return (record.raw['id'] ??
            record.raw['toolId'] ??
            identityHashCode(record))
        .toString();
  }

  String _lastText(List<ChatRecord> records) {
    if (records.isEmpty) return '';
    final raw = records.last.raw;
    return '${raw['text'] ?? ''}:${raw['status'] ?? ''}:${raw['streaming'] ?? ''}';
  }

  String _questionIds(List<RemoteQuestionRequest> questions) =>
      questions.map((question) => question.requestId).join('|');
}

/// Actions of the agent between two messages, folded into one line.
class _ToolGroup extends StatelessWidget {
  const _ToolGroup({
    required this.records,
    required this.expanded,
    required this.onToggle,
    required this.child,
    super.key,
  });

  final List<ChatRecord> records;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final running = records.any((record) => record.raw['status'] == 'pending');
    final failed = records
        .where((record) => record.raw['status'] == 'error')
        .length;
    final count = records.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggle,
          child: SizedBox(
            height: 36,
            child: Row(
              children: [
                if (running) ...[
                  const CupertinoActivityIndicator(radius: 7),
                  const SizedBox(width: 8),
                ],
                Text(
                  '$count action${count == 1 ? '' : 's'}'
                  '${failed > 0 ? ' · $failed failed' : ''}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 5),
                Icon(
                  expanded
                      ? CupertinoIcons.chevron_up
                      : CupertinoIcons.chevron_right,
                  size: 11,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        if (expanded) child,
      ],
    );
  }
}

class _ScrollToLatestButton extends StatelessWidget {
  const _ScrollToLatestButton({required this.unseen, required this.onPressed});

  final int unseen;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size(38, 38),
          onPressed: onPressed,
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.surfaceContainerHigh,
              border: Border.all(color: Theme.of(context).dividerColor),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x28000000),
                  blurRadius: 8,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: Icon(
              CupertinoIcons.arrow_down,
              size: 18,
              color: colors.primary,
            ),
          ),
        ),
        if (unseen > 0)
          Positioned(
            right: -5,
            top: -5,
            child: Container(
              constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.error,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Text(
                '$unseen',
                style: TextStyle(
                  color: colors.onError,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class ChatRecordView extends StatelessWidget {
  const ChatRecordView({
    required this.record,
    this.toolExpanded = false,
    this.onToggleTool,
    this.fileSource,
    super.key,
  });

  final ChatRecord record;
  final bool toolExpanded;
  final VoidCallback? onToggleTool;
  final ChatFileSource? fileSource;

  @override
  Widget build(BuildContext context) {
    if (record.kind == 'tool') {
      return _ToolCard(
        record: record,
        expanded: toolExpanded,
        onTap: onToggleTool,
      );
    }
    final raw = record.raw;
    final role = record.role;
    final isUser = role == 'user' || raw['cls'] == 'user';
    final isError = raw['cls'] == 'error';
    final text = recordText(record);
    final colors = Theme.of(context).colorScheme;
    final files = fileSource == null
        ? <ChatFileReference>[]
        : chatFileReferences(
            text,
            fileSource!.project.dir,
            attachments: raw['attachments'] is List
                ? raw['attachments'] as List
                : const [],
          );
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: isUser ? MediaQuery.sizeOf(context).width * 0.79 : 720,
        ),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: isUser
            ? const EdgeInsets.fromLTRB(14, 10, 14, 2)
            : const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
        decoration: isUser || isError
            ? BoxDecoration(
                color: isError
                    ? colors.errorContainer
                    : colors.primaryContainer,
                borderRadius: isUser
                    ? const BorderRadius.only(
                        topLeft: Radius.circular(18),
                        topRight: Radius.circular(18),
                        bottomLeft: Radius.circular(18),
                        bottomRight: Radius.circular(6),
                      )
                    : BorderRadius.circular(14),
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (raw['streaming'] == true)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: SizedBox(
                  width: 34,
                  child: LinearProgressIndicator(
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ChatMarkdown(
              data: text.isEmpty ? ' ' : text,
              source: fileSource,
              styleSheet: _markdownStyle(context, isUser: isUser),
            ),
            for (final file in files)
              ChatFileCard(file: file, source: fileSource!),
            if (text.isNotEmpty && raw['streaming'] != true)
              _MessageFooter(text: text, model: raw['model']?.toString() ?? ''),
          ],
        ),
      ),
    );
  }
}

class _MessageFooter extends StatelessWidget {
  const _MessageFooter({required this.text, required this.model});

  final String text;
  final String model;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 32,
      child: Row(
        children: [
          Expanded(
            child: Text(
              model,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontSize: 11,
              ),
            ),
          ),
          Semantics(
            button: true,
            label: 'Copy message',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => copyChatText(context, chatPlainText(text)),
              onLongPress: () => copyChatText(context, text),
              child: SizedBox(
                width: 44,
                height: 32,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Icon(
                    Icons.copy_outlined,
                    size: 15,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolCard extends StatelessWidget {
  const _ToolCard({
    required this.record,
    required this.expanded,
    required this.onTap,
  });

  final ChatRecord record;
  final bool expanded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final raw = record.raw;
    final status = raw['status']?.toString() ?? 'pending';
    final colors = Theme.of(context).colorScheme;
    final summary = _toolSummary(raw['input']);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          GestureDetector(
            onTap: onTap,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  _ToolStatusIcon(status: status),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          raw['name']?.toString() ?? 'Tool',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        if (summary.isNotEmpty)
                          Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                ),
                          ),
                      ],
                    ),
                  ),
                  Icon(
                    expanded
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 160),
            crossFadeState: expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 10),
                  if (_diffText(raw).isNotEmpty)
                    _MiniDiff(text: _diffText(raw))
                  else ...[
                    if (raw['input'] != null)
                      _MonospaceBlock(text: _pretty(raw['input'])),
                    if ((raw['resultText']?.toString() ?? '').isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _MonospaceBlock(text: raw['resultText'].toString()),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _toolSummary(Object? input) {
    if (input is! Map) return '';
    for (final key in ['file_path', 'path', 'command', 'pattern', 'query']) {
      if (input[key] != null) return input[key].toString();
    }
    return '';
  }

  String _diffText(Map<String, Object?> raw) {
    final input = raw['input'];
    if (input is! Map) return '';
    if (input['diff'] != null) return input['diff'].toString();
    if (input['old_string'] != null || input['new_string'] != null) {
      final oldLines = input['old_string']?.toString().split('\n') ?? const [];
      final newLines = input['new_string']?.toString().split('\n') ?? const [];
      return [
        ...oldLines.map((line) => '-$line'),
        ...newLines.map((line) => '+$line'),
      ].join('\n');
    }
    return '';
  }
}

class _ToolStatusIcon extends StatelessWidget {
  const _ToolStatusIcon({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    if (status == 'pending') {
      return const SizedBox.square(
        dimension: 17,
        child: CupertinoActivityIndicator(radius: 8),
      );
    }
    return Icon(
      status == 'error'
          ? CupertinoIcons.exclamationmark_circle
          : CupertinoIcons.check_mark_circled,
      size: 18,
      color: status == 'error'
          ? Theme.of(context).colorScheme.error
          : Theme.of(context).colorScheme.tertiary,
    );
  }
}

class _MonospaceBlock extends StatelessWidget {
  const _MonospaceBlock({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 320),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: SingleChildScrollView(
        child: SelectableText(
          text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontFamily: 'monospace',
            height: 1.45,
          ),
        ),
      ),
    );
  }
}

class _MiniDiff extends StatelessWidget {
  const _MiniDiff({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final lines = text.split('\n').take(80).toList();
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Column(
        children: lines.map((line) {
          final addition = line.startsWith('+') && !line.startsWith('+++');
          final deletion = line.startsWith('-') && !line.startsWith('---');
          return Container(
            width: double.infinity,
            color: addition
                ? Theme.of(context).colorScheme.tertiary.withValues(alpha: 0.13)
                : deletion
                ? colors.error.withValues(alpha: 0.12)
                : colors.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: SelectableText(
              line,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                height: 1.4,
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_bubble_outline_rounded,
              size: 42,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 14),
            Text(
              'Start a conversation',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              'Messages are queued safely and stay attached to this project.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

MarkdownStyleSheet _markdownStyle(
  BuildContext context, {
  required bool isUser,
}) {
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final foreground = isUser ? colors.onPrimaryContainer : colors.onSurface;
  return MarkdownStyleSheet.fromTheme(theme).copyWith(
    p: theme.textTheme.bodyLarge?.copyWith(color: foreground, height: 1.42),
    h1: theme.textTheme.headlineSmall?.copyWith(
      color: foreground,
      fontWeight: FontWeight.w700,
    ),
    h2: theme.textTheme.titleLarge?.copyWith(
      color: foreground,
      fontWeight: FontWeight.w700,
    ),
    h3: theme.textTheme.titleMedium?.copyWith(
      color: foreground,
      fontWeight: FontWeight.w700,
    ),
    a: theme.textTheme.bodyLarge?.copyWith(
      color: colors.primary,
      decoration: TextDecoration.underline,
    ),
    listBullet: theme.textTheme.bodyLarge?.copyWith(
      color: foreground,
      height: 1.38,
    ),
    code: theme.textTheme.bodyMedium?.copyWith(
      fontFamily: 'monospace',
      color: foreground,
      backgroundColor: colors.surfaceContainerHighest,
    ),
    codeblockDecoration: BoxDecoration(
      color: colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
    ),
    codeblockPadding: const EdgeInsets.all(12),
    blockSpacing: 10,
    tableHead: theme.textTheme.titleSmall?.copyWith(color: foreground),
    tableBody: theme.textTheme.bodyMedium?.copyWith(color: foreground),
    tableHeadAlign: TextAlign.left,
    blockquoteDecoration: BoxDecoration(
      color: colors.surfaceContainerLow,
      border: Border(left: BorderSide(color: colors.primary, width: 3)),
    ),
    blockquotePadding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
    horizontalRuleDecoration: BoxDecoration(
      border: Border(top: BorderSide(color: colors.outlineVariant)),
    ),
    tableBorder: TableBorder(
      horizontalInside: BorderSide(color: colors.outlineVariant),
    ),
    tableCellsPadding: const EdgeInsets.fromLTRB(0, 9, 12, 9),
  );
}

String _pretty(Object? value) {
  try {
    return const JsonEncoder.withIndent('  ').convert(value);
  } catch (_) {
    return value.toString();
  }
}
