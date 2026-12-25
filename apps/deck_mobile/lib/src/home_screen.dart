import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'agent_sheet.dart';
import 'app_state.dart';
import 'changes_view.dart';
import 'chat_view.dart';
import 'files_view.dart';
import 'limits_view.dart';
import 'pairing_screen.dart';
import 'project_actions.dart';
import 'tasks_view.dart';
import 'terminal_view.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({required this.state, super.key});

  final DeckMobileState state;

  @override
  Widget build(BuildContext context) {
    final computer = state.activeComputer;
    final project = state.activeProject;
    final chat = state.activeChat;
    final refreshKey = [
      state.activeChatKey,
      state.activeAgentState.busy ? 'busy' : 'idle',
      if (!state.activeAgentState.busy)
        state.activeAgentState.updatedAt?.millisecondsSinceEpoch ?? 0,
    ].join(':');

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: GestureDetector(
          onTap: computer == null ? null : () => showProjects(context),
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            height: 44,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    project?.name ?? 'Choose a project',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  CupertinoIcons.chevron_down,
                  size: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (state.activeAgentState.busy)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(44, 44),
              onPressed: state.interrupt,
              child: Icon(
                CupertinoIcons.stop_circle,
                size: 24,
                semanticLabel: 'Stop agent',
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          LimitsButton(state: state),
          const SizedBox(width: 4),
          AgentPill(
            state: state,
            onShowComputers: () => showComputers(context),
          ),
          const SizedBox(width: 14),
        ],
      ),
      body: SafeArea(
        top: false,
        child: project == null
            ? _NoProject(state: state)
            : IndexedStack(
                index: state.tabIndex,
                children: [
                  ChatView(
                    state: state,
                    chatKey: state.activeChatKey,
                    records: chat?.records ?? const [],
                    questions: chat?.pendingQuestions ?? const [],
                    nextCursor: chat?.nextCursor,
                    loading: chat?.loading ?? false,
                  ),
                  TasksView(state: state),
                  ChangesView(state: state, projectKey: refreshKey),
                  FilesView(state: state, projectKey: refreshKey),
                  if (state.tabIndex == 4)
                    ProjectTerminalView(
                      key: ValueKey(state.activeChatKey),
                      session: computer!.terminalFor(project.id),
                    )
                  else
                    const SizedBox.shrink(),
                ],
              ),
      ),
      bottomNavigationBar: project == null ? null : _TabBar(state: state),
    );
  }

  Future<void> showComputers(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.62,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        builder: (context, controller) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Computers',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (routeContext) => PairingScreen(
                            state: state,
                            onPaired: () => Navigator.pop(routeContext),
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 28),
                itemCount: state.computers.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (context, index) {
                  final computer = state.computers[index];
                  final selected = computer.id == state.activeComputerId;
                  return ListTile(
                    selected: selected,
                    selectedTileColor: Theme.of(
                      context,
                    ).colorScheme.primaryContainer.withValues(alpha: 0.4),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    leading: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        const Icon(Icons.laptop_mac_rounded, size: 28),
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: _StatusDot(
                            color: computer.connected
                                ? Theme.of(context).colorScheme.tertiary
                                : Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                    ),
                    title: Text(computer.name),
                    subtitle: Text(
                      computer.connected
                          ? computer.pendingQuestionCount > 0
                                ? '${computer.projects.length} projects · ${computer.pendingQuestionCount} waiting'
                                : '${computer.projects.length} projects · connected'
                          : computer.error.isEmpty
                          ? 'offline'
                          : computer.error,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: PopupMenuButton<String>(
                      onSelected: (value) async {
                        if (value == 'reconnect') {
                          await state.reconnectComputer(computer.id);
                        } else if (value == 'remove') {
                          await _confirmRemove(context, computer);
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: 'reconnect',
                          child: Text('Reconnect'),
                        ),
                        PopupMenuItem(value: 'remove', child: Text('Remove')),
                      ],
                    ),
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      await state.selectComputer(computer.id);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> showProjects(BuildContext context) async {
    final computer = state.activeComputer;
    if (computer == null) return;
    final pageContext = context;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.92,
        builder: (context, controller) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Projects',
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(computer.name),
                      ],
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: computer.connected
                        ? () async {
                            Navigator.pop(sheetContext);
                            if (!pageContext.mounted) return;
                            await showProjectCreateMenu(pageContext, state);
                          }
                        : null,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New'),
                  ),
                  IconButton(
                    tooltip: 'Refresh projects',
                    onPressed: state.refreshActive,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 28),
                itemCount: computer.projects.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (context, index) {
                  final project = computer.projects[index];
                  final chat = computer.chatFor(project.id);
                  final selected = project.id == computer.activeProjectId;
                  return ListTile(
                    selected: selected,
                    selectedTileColor: Theme.of(
                      context,
                    ).colorScheme.primaryContainer.withValues(alpha: 0.4),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    leading: Icon(
                      project.worktree
                          ? Icons.account_tree_outlined
                          : Icons.folder_outlined,
                    ),
                    title: Text(
                      project.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      project.dir,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (chat.pendingQuestions.isNotEmpty)
                          _QuestionBadge(count: chat.pendingQuestions.length),
                        _ProjectStatus(agent: chat.agentState),
                        PopupMenuButton<String>(
                          tooltip: 'Project actions',
                          onSelected: (value) async {
                            if (value != 'worktree') return;
                            Navigator.pop(sheetContext);
                            if (!pageContext.mounted) return;
                            await showCreateWorktreeDialog(
                              pageContext,
                              state,
                              project,
                            );
                          },
                          itemBuilder: (context) => const [
                            PopupMenuItem(
                              value: 'worktree',
                              child: ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(Icons.account_tree_outlined),
                                title: Text('Create worktree'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      await state.selectProject(project);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmRemove(
    BuildContext context,
    RemoteComputerSession computer,
  ) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog.adaptive(
        title: Text('Remove ${computer.name}?'),
        content: const Text(
          'Stored credentials and queued messages for this computer will be deleted from the phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (remove == true) await state.removeComputer(computer.id);
  }
}

class _TabBar extends StatelessWidget {
  const _TabBar({required this.state});

  static const _tabs = [
    ('Chat', CupertinoIcons.chat_bubble_2, CupertinoIcons.chat_bubble_2_fill),
    ('Tasks', CupertinoIcons.square_list, CupertinoIcons.square_list_fill),
    ('Changes', CupertinoIcons.doc_text, CupertinoIcons.doc_text_fill),
    ('Files', CupertinoIcons.folder, CupertinoIcons.folder_fill),
    ('Terminal', Icons.terminal, Icons.terminal),
  ];

  final DeckMobileState state;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Row(
        children: [
          for (final (index, (label, icon, activeIcon)) in _tabs.indexed)
            Expanded(
              child: Semantics(
                button: true,
                selected: index == state.tabIndex,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    state.setTab(index);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          index == state.tabIndex ? activeIcon : icon,
                          size: 22,
                          color: index == state.tabIndex
                              ? colors.onSurface
                              : colors.onSurfaceVariant,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          label,
                          maxLines: 1,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                fontSize: 11,
                                fontWeight: index == state.tabIndex
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: index == state.tabIndex
                                    ? colors.onSurface
                                    : colors.onSurfaceVariant,
                              ),
                        ),
                      ],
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

class _ProjectStatus extends StatelessWidget {
  const _ProjectStatus({required this.agent});

  final RemoteAgentState agent;

  @override
  Widget build(BuildContext context) {
    if (agent.busy) {
      return const SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return _StatusDot(
      color: agent.connected
          ? Theme.of(context).colorScheme.tertiary
          : Theme.of(context).colorScheme.outline,
    );
  }
}

class _QuestionBadge extends StatelessWidget {
  const _QuestionBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Container(
      margin: const EdgeInsets.only(right: 7),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(CupertinoIcons.question_circle_fill, size: 14, color: color),
          if (count > 1) ...[
            const SizedBox(width: 3),
            Text(
              '$count',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.color});

  static const double size = 10;

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color: Theme.of(context).colorScheme.surface,
          width: 1.5,
        ),
      ),
    );
  }
}

class _NoProject extends StatelessWidget {
  const _NoProject({required this.state});

  final DeckMobileState state;

  @override
  Widget build(BuildContext context) {
    final computer = state.activeComputer;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              computer?.connected == true
                  ? Icons.folder_off_outlined
                  : Icons.cloud_off_outlined,
              size: 46,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 14),
            Text(
              computer?.connected == true
                  ? 'No projects available'
                  : 'Computer is offline',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: computer == null
                  ? null
                  : () => state.reconnectComputer(computer.id),
              icon: const Icon(Icons.refresh),
              label: const Text('Reconnect'),
            ),
          ],
        ),
      ),
    );
  }
}
