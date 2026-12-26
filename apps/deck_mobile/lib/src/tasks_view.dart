import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_state.dart';
import 'chat_view.dart';
import 'message_composer.dart';
import 'message_content.dart';
import 'question_card.dart';

void openTask(BuildContext context, DeckMobileState state, String taskId) {
  Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => TaskScreen(state: state, taskId: taskId),
    ),
  );
}

String _progress(RemoteTask task) => task.done
    ? 'Done'
    : 'Step ${task.step + 1} of ${task.steps.length} · ${task.stepName}';

class TasksView extends StatelessWidget {
  const TasksView({required this.state, super.key});

  final DeckMobileState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final chat = state.activeChat;
    final tasks = chat?.board?.tasks ?? const <RemoteTask>[];
    final sections = [
      ('In progress', tasks.where((task) => !task.done && !task.waiting)),
      ('Waiting for others', tasks.where((task) => task.waiting)),
      ('Done', tasks.where((task) => task.done)),
    ];
    return RefreshIndicator.adaptive(
      onRefresh: state.loadTasks,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          if (chat?.boardError.isNotEmpty == true)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(chat!.boardError, style: muted),
            )
          else if (tasks.isEmpty) ...[
            const SizedBox(height: 110),
            Text(
              'No tasks yet',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              'Ask the agent what you have to do. It puts the tasks here, '
              'and they stay until you close them.',
              textAlign: TextAlign.center,
              style: muted,
            ),
            const SizedBox(height: 18),
            Center(
              child: FilledButton(
                onPressed: () async {
                  state.setTab(0);
                  await state.enqueueMessage(
                    'What tasks do I have? Put them on the task board.',
                    const [],
                  );
                },
                child: const Text('Ask the agent'),
              ),
            ),
          ],
          for (final (title, items) in sections)
            if (items.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 14, 2, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(title, style: muted),
                    Text('${items.length}', style: muted),
                  ],
                ),
              ),
              for (final task in items)
                TaskCard(
                  task: task,
                  working:
                      state.activeAgentState.busy &&
                      state.activeBoard.currentTaskId == task.id,
                  onTap: () => openTask(context, state, task.id),
                ),
            ],
        ],
      ),
    );
  }
}

class TaskCard extends StatelessWidget {
  const TaskCard({
    required this.task,
    required this.working,
    required this.onTap,
    super.key,
  });

  final RemoteTask task;
  final bool working;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (task.key.isNotEmpty)
                  Text(
                    task.key,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.primary,
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        task.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: task.done ? colors.onSurfaceVariant : null,
                        ),
                      ),
                    ),
                    if (task.pinned)
                      Icon(
                        CupertinoIcons.pin_fill,
                        size: 14,
                        color: colors.primary,
                      ),
                    if (working) const CupertinoActivityIndicator(radius: 8),
                  ],
                ),
                const SizedBox(height: 9),
                TaskProgress(task: task),
                const SizedBox(height: 7),
                Text(
                  _progress(task),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TaskProgress extends StatelessWidget {
  const TaskProgress({required this.task, super.key});

  final RemoteTask task;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (var index = 0; index < task.steps.length; index += 1) ...[
          if (index > 0) const SizedBox(width: 4),
          Expanded(
            child: Container(
              height: 4,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                color: task.done || index < task.step
                    ? colors.tertiary
                    : index == task.step
                    ? colors.primary
                    : colors.surfaceContainerHighest,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// The pinned task above the chat composer.
class PinnedTaskStrip extends StatelessWidget {
  const PinnedTaskStrip({required this.state, super.key});

  final DeckMobileState state;

  @override
  Widget build(BuildContext context) {
    final task = state.activeBoard.pinned;
    if (task == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
      child: Material(
        color: colors.primaryContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openTask(context, state, task.id),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
            child: Row(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 190),
                  child: Text(
                    task.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(fontSize: 14),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    task.stepName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 13,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One task: its state stays on top, its own conversation scrolls below.
class TaskScreen extends StatefulWidget {
  const TaskScreen({required this.state, required this.taskId, super.key});

  final DeckMobileState state;
  final String taskId;

  @override
  State<TaskScreen> createState() => _TaskScreenState();
}

class _TaskScreenState extends State<TaskScreen> {
  late final String chatKey = widget.state.activeChatKey;
  List<ChatRecord>? messages;
  String error = '';
  int loadedCount = -1;
  bool loading = false;
  bool? detailsOpen;

  DeckMobileState get state => widget.state;
  RemoteTask? get task => state.activeChatKey == chatKey
      ? state.activeBoard.byId(widget.taskId)
      : null;

  @override
  void initState() {
    super.initState();
    state.addListener(sync);
    sync();
  }

  @override
  void dispose() {
    state.removeListener(sync);
    super.dispose();
  }

  /// Loads the conversation again when the board reports a new message.
  Future<void> sync() async {
    final current = task;
    if (current == null || loading || current.messageCount == loadedCount) {
      return;
    }
    if (!state.computerConnected) return;
    loading = true;
    final count = current.messageCount;
    try {
      final rows = await state.taskMessages(current.id);
      if (!mounted) return;
      setState(() {
        messages = rows;
        error = '';
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() => error = contentError(exception));
    } finally {
      loadedCount = count;
      loading = false;
    }
    if (mounted) await sync();
  }

  Future<void> change(JsonMap patch) =>
      run(() => state.updateTask(widget.taskId, patch));

  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(contentError(exception)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: state,
    builder: (context, _) {
      final current = task;
      return Scaffold(
        appBar: AppBar(
          title: Text(current?.label ?? 'Task'),
          actions: [
            if (current != null)
              PopupMenuButton<VoidCallback>(
                tooltip: 'Task actions',
                icon: const Icon(CupertinoIcons.ellipsis),
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  if (current.url.isNotEmpty)
                    PopupMenuItem(
                      value: () => openChatLink(context, current.url),
                      child: const Text('Open in tracker'),
                    ),
                  if (!current.done && current.step > 0)
                    PopupMenuItem(
                      value: () => change({'step': current.step - 1}),
                      child: const Text('Previous step'),
                    ),
                  if (!current.done)
                    PopupMenuItem(
                      value: () => change({
                        'state': current.waiting ? 'active' : 'waiting',
                      }),
                      child: Text(
                        current.waiting ? 'In progress' : 'Waiting for others',
                      ),
                    ),
                  PopupMenuItem(
                    value: () async {
                      final navigator = Navigator.of(context);
                      if (await confirmRemove(current)) {
                        await run(() async {
                          await state.removeTask(current.id);
                          navigator.pop();
                        });
                      }
                    },
                    child: const Text('Remove from board'),
                  ),
                ],
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: current == null
              ? const Center(child: Text('This task is no longer on the board'))
              : Column(
                  children: [
                    _header(context, current),
                    Expanded(child: _conversation(context, current)),
                    MessageComposer(state: state, task: current),
                  ],
                ),
        ),
      );
    },
  );

  Future<bool> confirmRemove(RemoteTask task) async =>
      await showCupertinoDialog<bool>(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: Text('Remove ${task.label}?'),
          content: const Text(
            'Its card and conversation are deleted from the board. '
            'The ticket in the tracker does not change.',
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remove'),
            ),
          ],
        ),
      ) ??
      false;

  Widget _header(BuildContext context, RemoteTask task) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // The keyboard takes the place of the details, and on a small screen also
    // of the buttons. Otherwise the message field ends up under the keyboard.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final roomy =
        keyboard == 0 || MediaQuery.sizeOf(context).height - keyboard > 500;
    // The details are open until the task has its own conversation.
    final open = keyboard == 0 && (detailsOpen ?? task.messageCount == 0);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            key: const ValueKey('task-details'),
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => detailsOpen = !open),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        task.title,
                        maxLines: open ? 4 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      open
                          ? CupertinoIcons.chevron_up
                          : CupertinoIcons.chevron_down,
                      size: 14,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
                const SizedBox(height: 9),
                TaskProgress(task: task),
                const SizedBox(height: 7),
                Text(
                  task.waiting
                      ? '${_progress(task)} · waiting for others'
                      : _progress(task),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (open)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.34,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var index = 0; index < task.steps.length; index += 1)
                      _StepRow(
                        name: task.steps[index],
                        done: task.done || index < task.step,
                        current: !task.done && index == task.step,
                      ),
                    if (task.summary.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        'Known so far',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 3),
                      ChatMarkdown(data: task.summary),
                    ],
                  ],
                ),
              ),
            ),
          if (roomy) const SizedBox(height: 12),
          if (roomy)
            Row(
              children: [
                if (task.done)
                  _button('Reopen', () => change({'state': 'active'}))
                else ...[
                  if (!task.lastStep) ...[
                    _button(
                      'Next step',
                      () => change({'step': task.step + 1, 'state': 'active'}),
                      primary: true,
                    ),
                    const SizedBox(width: 8),
                  ],
                  _button(
                    'Done',
                    () => change({'state': 'done'}),
                    primary: task.lastStep,
                  ),
                  const SizedBox(width: 8),
                  _button(
                    task.pinned ? 'Unpin' : 'Pin',
                    () => change({'pinned': !task.pinned}),
                  ),
                ],
              ],
            ),
          if (roomy && !task.done) _actions(task),
        ],
      ),
    );
  }

  /// Sends a prepared prompt; a second tap does nothing until it is delivered.
  Future<void> runPrompt(RemoteTask task, RemoteTaskPrompt item) async {
    if (state.activeOutbox.any(
      (message) => message.taskId == task.id && message.text == item.prompt,
    )) {
      return;
    }
    HapticFeedback.lightImpact();
    await run(
      () => state.enqueueMessage(item.prompt, const [], taskId: task.id),
    );
  }

  Future<void> editPrompt([RemoteTaskPrompt? item]) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => _PromptSheet(
          item: item,
          onSave: state.saveTaskPrompt,
          onRemove: state.removeTaskPrompt,
        ),
      );

  Widget _actions(RemoteTask task) {
    final prompts = state.activeBoard.prompts;
    if (task.actions.isEmpty && prompts == null) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    Widget chip(
      String text,
      VoidCallback onPressed, {
      VoidCallback? onLongPress,
      bool add = false,
    }) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        minimumSize: const Size(0, 38),
        borderRadius: BorderRadius.circular(19),
        color: add
            ? colors.surfaceContainerHighest
            : colors.primaryContainer.withValues(alpha: 0.6),
        onPressed: state.computerConnected ? onPressed : null,
        onLongPress: onLongPress,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (add) ...[
              Icon(
                CupertinoIcons.add,
                size: 14,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 5),
            ],
            Text(
              text,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: add ? colors.onSurfaceVariant : colors.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          for (final item in task.actions)
            chip(item.label, () => runPrompt(task, item)),
          for (final item in prompts ?? const <RemoteTaskPrompt>[])
            chip(
              item.label,
              () => runPrompt(task, item),
              onLongPress: () => editPrompt(item),
            ),
          if (prompts != null) chip('Prompt', editPrompt, add: true),
        ],
      ),
    );
  }

  Widget _button(String text, VoidCallback onPressed, {bool primary = false}) {
    final colors = Theme.of(context).colorScheme;
    return Expanded(
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(0, 44),
        borderRadius: BorderRadius.circular(12),
        color: primary ? colors.primary : colors.surfaceContainerHighest,
        onPressed: state.computerConnected ? onPressed : null,
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: primary ? colors.onPrimary : colors.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _conversation(BuildContext context, RemoteTask task) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final rows = messages;
    if (rows == null && error.isEmpty) {
      return Center(
        child: state.computerConnected
            ? const CupertinoActivityIndicator()
            : Text('Computer is offline', style: muted),
      );
    }
    final working =
        state.activeAgentState.busy &&
        state.activeBoard.currentTaskId == task.id;
    final chat = state.activeChat;
    final last = chat?.records.lastOrNull;
    final streaming = working && last?.raw['streaming'] == true ? last : null;
    final project = state.activeProject;
    final computer = state.activeComputer;
    final source = project == null || computer == null
        ? null
        : ChatFileSource(computer: computer, project: project);
    // Newest first: the list is reversed, so it opens and stays at the end.
    final items = <Widget>[
      if (working)
        for (final question
            in (chat?.pendingQuestions ?? const <RemoteQuestionRequest>[])
                .reversed)
          RemoteQuestionCard(
            key: ValueKey(question.requestId),
            request: question,
            onAnswer: state.answerQuestion,
          ),
      if (working && streaming == null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              const CupertinoActivityIndicator(radius: 8),
              const SizedBox(width: 9),
              Text('Agent is working', style: muted),
            ],
          ),
        ),
      if (streaming != null)
        ChatRecordView(record: streaming, fileSource: source),
      for (final record in (rows ?? const <ChatRecord>[]).reversed)
        ChatRecordView(
          key: ValueKey(record.raw['id']),
          record: record,
          fileSource: source,
        ),
      if (error.isNotEmpty) Text(error, style: muted),
    ];
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(
            'Messages about this task stay here',
            textAlign: TextAlign.center,
            style: muted,
          ),
        ),
      );
    }
    return ListView.builder(
      reverse: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      itemCount: items.length,
      itemBuilder: (_, index) => items[index],
    );
  }
}

/// Creates or changes a prompt of the user.
class _PromptSheet extends StatefulWidget {
  const _PromptSheet({
    required this.item,
    required this.onSave,
    required this.onRemove,
  });

  final RemoteTaskPrompt? item;
  final Future<void> Function(RemoteTaskPrompt prompt) onSave;
  final Future<void> Function(String id) onRemove;

  @override
  State<_PromptSheet> createState() => _PromptSheetState();
}

class _PromptSheetState extends State<_PromptSheet> {
  late final label = TextEditingController(text: widget.item?.label);
  late final prompt = TextEditingController(text: widget.item?.prompt);
  bool saving = false;
  String error = '';

  @override
  void dispose() {
    label.dispose();
    prompt.dispose();
    super.dispose();
  }

  /// The sheet stays open after an error, so the text is not lost.
  Future<void> submit(Future<void> Function() action) async {
    setState(() => saving = true);
    try {
      await action();
      if (mounted) Navigator.pop(context);
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = contentError(exception);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = widget.item;
    final ready =
        !saving &&
        label.text.trim().isNotEmpty &&
        prompt.text.trim().isNotEmpty;
    return SafeArea(
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              item == null ? 'New prompt' : 'Edit prompt',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              'A button in every task of this project. '
              'Hold the button to change it.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: label,
              autofocus: item == null,
              maxLength: 40,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Button name',
                counterText: '',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: prompt,
              minLines: 3,
              maxLines: 8,
              maxLength: 4000,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'What the agent must do',
                alignLabelWithHint: true,
                counterText: '',
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (error.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(error, style: TextStyle(color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                if (item != null)
                  TextButton(
                    onPressed: saving
                        ? null
                        : () => submit(() => widget.onRemove(item.id)),
                    child: const Text('Delete'),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: ready
                      ? () => submit(
                          () => widget.onSave(
                            RemoteTaskPrompt(
                              id: item?.id ?? '',
                              label: label.text.trim(),
                              prompt: prompt.text.trim(),
                            ),
                          ),
                        )
                      : null,
                  child: const Text('Save'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.name,
    required this.done,
    required this.current,
  });

  final String name;
  final bool done;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done ? colors.tertiary : null,
              border: Border.all(
                width: 2,
                color: done
                    ? colors.tertiary
                    : current
                    ? colors.primary
                    : colors.outline,
              ),
            ),
            child: done
                ? Icon(Icons.check, size: 13, color: colors.onTertiary)
                : null,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              name,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: current ? FontWeight.w600 : null,
                color: current ? null : colors.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
