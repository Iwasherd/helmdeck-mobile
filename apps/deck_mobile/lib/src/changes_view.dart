import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/material.dart';

import 'app_state.dart';

class ChangesView extends StatefulWidget {
  const ChangesView({required this.state, required this.projectKey, super.key});

  final DeckMobileState state;
  final String projectKey;

  @override
  State<ChangesView> createState() => _ChangesViewState();
}

class _ChangesViewState extends State<ChangesView> {
  List<RemoteGitChange> changes = [];
  final Set<String> collapsed = {};
  bool loading = true;
  String error = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(covariant ChangesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.projectKey != widget.projectKey) load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = '';
    });
    try {
      final rows = await widget.state.gitStatus();
      if (mounted) setState(() => changes = rows);
    } catch (exception) {
      if (mounted) setState(() => error = exception.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.state.computerConnected) {
      return const _ChangesEmpty(
        icon: Icons.cloud_off_outlined,
        title: 'Computer is offline',
        subtitle: 'Changes will refresh after reconnection.',
      );
    }
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error.isNotEmpty) {
      return _ChangesEmpty(
        icon: Icons.error_outline,
        title: 'Could not load changes',
        subtitle: error,
        onRetry: load,
      );
    }
    if (changes.isEmpty) {
      return _ChangesEmpty(
        icon: Icons.check_circle_outline,
        title: 'Working tree is clean',
        subtitle: 'No local changes to review.',
        onRetry: load,
      );
    }
    return RefreshIndicator.adaptive(
      onRefresh: load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 30),
        children: [
          for (final group in groupChangesByRepo(changes))
            ChangesRepoCard(
              key: ValueKey(group.repo),
              group: group,
              collapsed: collapsed.contains(group.repo),
              onToggle: () => setState(() {
                if (!collapsed.remove(group.repo)) collapsed.add(group.repo);
              }),
              onOpen: openDiff,
            ),
        ],
      ),
    );
  }

  Future<void> openDiff(RemoteGitChange change) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DiffViewerScreen(state: widget.state, change: change),
      ),
    );
  }
}

class RepoChanges {
  RepoChanges(this.repo, this.branch);

  final String repo;
  final String branch;

  /// Folder inside the repository -> its changed files.
  final Map<String, List<RemoteGitChange>> folders = {};

  int get count =>
      folders.values.fold(0, (total, files) => total + files.length);
}

/// Position of the slash before the name; an untracked folder ends with "/".
int _nameStart(String path) =>
    path.length < 2 ? 0 : path.lastIndexOf('/', path.length - 2) + 1;

List<RepoChanges> groupChangesByRepo(List<RemoteGitChange> changes) {
  final groups = <String, RepoChanges>{};
  final sorted = [...changes]..sort((a, b) => a.path.compareTo(b.path));
  for (final change in sorted) {
    final group = groups.putIfAbsent(
      change.repo,
      () => RepoChanges(change.repo, change.branch),
    );
    final path = change.repo.isEmpty
        ? change.path
        : change.path.substring(change.repo.length + 1);
    final start = _nameStart(path);
    final folder = start == 0 ? '' : path.substring(0, start - 1);
    group.folders.putIfAbsent(folder, () => []).add(change);
  }
  return groups.values.toList()..sort((a, b) => a.repo.compareTo(b.repo));
}

class ChangesRepoCard extends StatelessWidget {
  const ChangesRepoCard({
    required this.group,
    required this.collapsed,
    required this.onToggle,
    required this.onOpen,
    super.key,
  });

  final RepoChanges group;
  final bool collapsed;
  final VoidCallback onToggle;
  final void Function(RemoteGitChange change) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant,
      fontFamily: 'monospace',
    );
    final nested = group.repo.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (nested)
            InkWell(
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            group.repo,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            group.branch,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text('${group.count}', style: theme.textTheme.labelLarge),
                    const SizedBox(width: 6),
                    Icon(
                      collapsed ? Icons.expand_more : Icons.expand_less,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          if (!collapsed)
            for (final folder in group.folders.entries) ...[
              if (folder.key.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
                  child: Text(
                    folder.key,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                ),
              for (final change in folder.value)
                InkWell(
                  onTap: () => onOpen(change),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 7, 12, 7),
                    child: Row(
                      children: [
                        _StatusBadge(status: change.status),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            change.path.substring(_nameStart(change.path)),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: colors.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          if (!collapsed) const SizedBox(height: 6),
        ],
      ),
    );
  }
}

class DiffViewerScreen extends StatefulWidget {
  const DiffViewerScreen({
    required this.state,
    required this.change,
    super.key,
  });

  final DeckMobileState state;
  final RemoteGitChange change;

  @override
  State<DiffViewerScreen> createState() => _DiffViewerScreenState();
}

class _DiffViewerScreenState extends State<DiffViewerScreen> {
  String? diff;
  String error = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final value = await widget.state.gitDiff(widget.change);
      if (mounted) setState(() => diff = value);
    } catch (exception) {
      if (mounted) setState(() => error = exception.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.change.path.split('/').last,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              widget.change.path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (error.isNotEmpty) {
      return _ChangesEmpty(
        icon: Icons.error_outline,
        title: 'Could not load diff',
        subtitle: error,
        onRetry: load,
      );
    }
    final text = diff;
    if (text == null) return const Center(child: CircularProgressIndicator());
    if (text.trim().isEmpty) {
      return const _ChangesEmpty(
        icon: Icons.notes_outlined,
        title: 'No textual diff',
        subtitle: 'The file may be binary or unchanged relative to HEAD.',
      );
    }
    final lines = parseUnifiedDiff(text);
    return SelectionArea(
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 40),
        itemCount: lines.length,
        itemBuilder: (context, index) => DiffLineTile(line: lines[index]),
      ),
    );
  }
}

enum DiffLineKind { header, hunk, context, addition, deletion }

class DiffLine {
  const DiffLine({
    required this.kind,
    required this.text,
    this.oldLine,
    this.newLine,
  });

  final DiffLineKind kind;
  final String text;
  final int? oldLine;
  final int? newLine;
}

List<DiffLine> parseUnifiedDiff(String source) {
  final result = <DiffLine>[];
  var oldLine = 0;
  var newLine = 0;
  final hunk = RegExp(r'^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@');
  for (final line in source.split('\n')) {
    final match = hunk.firstMatch(line);
    if (match != null) {
      oldLine = int.parse(match.group(1)!);
      newLine = int.parse(match.group(2)!);
      result.add(DiffLine(kind: DiffLineKind.hunk, text: line));
      continue;
    }
    if (line.startsWith('diff --git') ||
        line.startsWith('index ') ||
        line.startsWith('--- ') ||
        line.startsWith('+++ ')) {
      result.add(DiffLine(kind: DiffLineKind.header, text: line));
      continue;
    }
    if (line.startsWith('+')) {
      result.add(
        DiffLine(
          kind: DiffLineKind.addition,
          text: line.substring(1),
          newLine: newLine++,
        ),
      );
      continue;
    }
    if (line.startsWith('-')) {
      result.add(
        DiffLine(
          kind: DiffLineKind.deletion,
          text: line.substring(1),
          oldLine: oldLine++,
        ),
      );
      continue;
    }
    result.add(
      DiffLine(
        kind: DiffLineKind.context,
        text: line.startsWith(' ') ? line.substring(1) : line,
        oldLine: oldLine++,
        newLine: newLine++,
      ),
    );
  }
  return result;
}

class DiffLineTile extends StatelessWidget {
  const DiffLineTile({required this.line, super.key});

  final DiffLine line;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final background = switch (line.kind) {
      DiffLineKind.addition => Theme.of(
        context,
      ).colorScheme.tertiary.withValues(alpha: 0.13),
      DiffLineKind.deletion => colors.error.withValues(alpha: 0.12),
      DiffLineKind.hunk => colors.primaryContainer.withValues(alpha: 0.55),
      DiffLineKind.header => colors.surfaceContainerHighest,
      DiffLineKind.context => colors.surface,
    };
    final prefix = switch (line.kind) {
      DiffLineKind.addition => '+',
      DiffLineKind.deletion => '−',
      _ => ' ',
    };
    return Container(
      color: background,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 92,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              color: colors.surfaceContainerLow.withValues(alpha: 0.72),
              child: Text(
                '${line.oldLine ?? ''}'.padLeft(4) +
                    ' ${line.newLine ?? ''}'.padLeft(4),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(
                '$prefix${line.text}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final letter = status == '??'
        ? '?'
        : status.isEmpty
        ? '?'
        : status.substring(0, 1);
    final color = switch (letter) {
      'A' => Theme.of(context).colorScheme.tertiary,
      'D' => Theme.of(context).colorScheme.error,
      'R' => Theme.of(context).colorScheme.secondary,
      '?' => Theme.of(context).colorScheme.primary,
      _ => const Color(0xffd28b22),
    };
    return Container(
      width: 30,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        letter,
        style: TextStyle(color: color, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _ChangesEmpty extends StatelessWidget {
  const _ChangesEmpty({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onRetry,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 42,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 14),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              FilledButton.tonal(
                onPressed: onRetry,
                child: const Text('Retry'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
