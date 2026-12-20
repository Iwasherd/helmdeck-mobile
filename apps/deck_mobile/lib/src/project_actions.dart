import 'dart:async';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_state.dart';

const _projectsRootLabel = '~/Projects';

Future<void> showProjectCreateMenu(
  BuildContext context,
  DeckMobileState state,
) async {
  final choice = await showCupertinoModalPopup<String>(
    context: context,
    builder: (context) => CupertinoActionSheet(
      title: const Text('Add Project'),
      actions: [
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(context, 'new'),
          child: const _ProjectAction(
            icon: CupertinoIcons.folder_badge_plus,
            title: 'New project',
            subtitle: 'Create it inside ~/Projects',
          ),
        ),
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(context, 'existing'),
          child: const _ProjectAction(
            icon: CupertinoIcons.folder_open,
            title: 'Add existing folder',
            subtitle: 'Register a folder from the remote computer',
          ),
        ),
      ],
      cancelButton: CupertinoActionSheetAction(
        isDefaultAction: true,
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ),
  );
  if (!context.mounted) return;
  if (choice == 'new') {
    await Navigator.of(context).push<bool>(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (_) => _NewProjectScreen(state: state),
      ),
    );
  } else if (choice == 'existing') {
    await Navigator.of(context).push<bool>(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (_) => _ExistingProjectScreen(state: state),
      ),
    );
  }
}

Future<void> showCreateWorktreeDialog(
  BuildContext context,
  DeckMobileState state,
  RemoteProject project,
) async {
  RemoteWorktreeOptions options;
  try {
    options = await state.worktreeOptions(project);
  } catch (error) {
    if (context.mounted) _showError(context, error);
    return;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push<bool>(
    CupertinoPageRoute(
      fullscreenDialog: true,
      builder: (_) =>
          _WorktreeScreen(state: state, project: project, options: options),
    ),
  );
}

class _NewProjectScreen extends StatefulWidget {
  const _NewProjectScreen({required this.state});

  final DeckMobileState state;

  @override
  State<_NewProjectScreen> createState() => _NewProjectScreenState();
}

class _NewProjectScreenState extends State<_NewProjectScreen> {
  final name = TextEditingController();
  bool initGit = true;
  bool saving = false;
  String error = '';

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (name.text.trim().isEmpty || saving) return;
    setState(() {
      saving = true;
      error = '';
    });
    try {
      await widget.state.createProject(
        name: name.text.trim(),
        initGit: initGit,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (value) {
      if (mounted) setState(() => error = _errorText(value));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cleanName = name.text.trim();
    final preview = cleanName.isEmpty ? 'project-name' : cleanName;
    return _FormPage(
      title: 'New Project',
      actionLabel: 'Create',
      saving: saving,
      actionEnabled: cleanName.isNotEmpty,
      onSubmit: submit,
      children: [
        _FormSection(
          label: 'PROJECT',
          child: TextField(
            controller: name,
            autofocus: true,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => submit(),
            decoration: const InputDecoration(
              hintText: 'Project name',
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
            ),
          ),
        ),
        _FormSection(
          label: 'LOCATION',
          footer:
              'New projects always stay inside ~/Projects. This location cannot be changed.',
          child: _ValueRow(
            icon: CupertinoIcons.folder,
            title: '$_projectsRootLabel/$preview',
            subtitle: widget.state.activeComputer?.name ?? 'Remote computer',
          ),
        ),
        _FormSection(
          label: 'OPTIONS',
          child: _SwitchRow(
            title: 'Initialize Git',
            subtitle: 'Creates a repository with main as the initial branch',
            value: initGit,
            onChanged: saving
                ? null
                : (value) => setState(() => initGit = value),
          ),
        ),
        if (error.isNotEmpty) _FormError(error),
      ],
    );
  }
}

class _ExistingProjectScreen extends StatefulWidget {
  const _ExistingProjectScreen({required this.state});

  final DeckMobileState state;

  @override
  State<_ExistingProjectScreen> createState() => _ExistingProjectScreenState();
}

class _ExistingProjectScreenState extends State<_ExistingProjectScreen> {
  String selectedPath = '';
  bool saving = false;
  String error = '';

  Future<void> chooseFolder() async {
    final path = await Navigator.of(context).push<String>(
      CupertinoPageRoute(
        builder: (_) => _RemoteDirectoryPickerScreen(
          state: widget.state,
          initialPath: selectedPath,
        ),
      ),
    );
    if (path != null && mounted) setState(() => selectedPath = path);
  }

  Future<void> submit() async {
    if (selectedPath.isEmpty || saving) return;
    setState(() {
      saving = true;
      error = '';
    });
    try {
      await widget.state.addExistingProject(selectedPath);
      if (mounted) Navigator.pop(context, true);
    } catch (value) {
      if (mounted) setState(() => error = _errorText(value));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _FormPage(
      title: 'Existing Folder',
      actionLabel: 'Add',
      saving: saving,
      actionEnabled: selectedPath.isNotEmpty,
      onSubmit: submit,
      children: [
        _FormSection(
          label: 'FOLDER ON COMPUTER',
          footer:
              'Browse real folders on the computer. Adding one does not move or modify it.',
          child: _TappableValueRow(
            title: 'Folder',
            value: selectedPath.isEmpty ? 'Choose…' : selectedPath,
            onTap: saving ? null : chooseFolder,
          ),
        ),
        _FormSection(
          label: 'COMPUTER',
          child: _ValueRow(
            icon: CupertinoIcons.device_laptop,
            title: widget.state.activeComputer?.name ?? 'Remote computer',
            subtitle: 'The path is resolved on this computer',
          ),
        ),
        if (error.isNotEmpty) _FormError(error),
      ],
    );
  }
}

class _WorktreeScreen extends StatefulWidget {
  const _WorktreeScreen({
    required this.state,
    required this.project,
    required this.options,
  });

  final DeckMobileState state;
  final RemoteProject project;
  final RemoteWorktreeOptions options;

  @override
  State<_WorktreeScreen> createState() => _WorktreeScreenState();
}

class _WorktreeScreenState extends State<_WorktreeScreen> {
  final branch = TextEditingController();
  late String baseDir;
  late String base;
  bool provision = true;
  bool saving = false;
  String error = '';

  @override
  void initState() {
    super.initState();
    baseDir = widget.options.worktreesDir;
    final branches = widget.options.branches;
    base = branches.contains('main')
        ? 'main'
        : branches.contains('master')
        ? 'master'
        : widget.options.currentBranch;
  }

  @override
  void dispose() {
    branch.dispose();
    super.dispose();
  }

  Future<void> chooseLocation() async {
    final path = await Navigator.of(context).push<String>(
      CupertinoPageRoute(
        builder: (_) => _RemoteDirectoryPickerScreen(
          state: widget.state,
          initialPath: baseDir,
        ),
      ),
    );
    if (path != null && mounted) setState(() => baseDir = path);
  }

  Future<void> chooseBase() async {
    final bases = <String>{
      if (widget.options.currentBranch.isNotEmpty) widget.options.currentBranch,
      ...widget.options.branches,
    }.toList();
    if (bases.isEmpty) return;
    var selected = bases.contains(base) ? bases.indexOf(base) : 0;
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (context) => Container(
        height: 330,
        color: CupertinoColors.systemBackground.resolveFrom(context),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              SizedBox(
                height: 48,
                child: Row(
                  children: [
                    CupertinoButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const Spacer(),
                    const Text(
                      'Create From',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const Spacer(),
                    CupertinoButton(
                      onPressed: () {
                        setState(() => base = bases[selected]);
                        Navigator.pop(context);
                      },
                      child: const Text('Done'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: CupertinoPicker(
                  itemExtent: 38,
                  scrollController: FixedExtentScrollController(
                    initialItem: selected,
                  ),
                  onSelectedItemChanged: (index) => selected = index,
                  children: [
                    for (final value in bases) Center(child: Text(value)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> submit() async {
    if (branch.text.trim().isEmpty || saving) return;
    setState(() {
      saving = true;
      error = '';
    });
    try {
      await widget.state.createWorktree(
        parent: widget.project,
        branch: branch.text.trim(),
        base: base,
        baseDir: baseDir,
        provision: provision,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (value) {
      if (mounted) setState(() => error = _errorText(value));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _FormPage(
      title: 'New Worktree',
      actionLabel: 'Create',
      saving: saving,
      actionEnabled: branch.text.trim().isNotEmpty,
      onSubmit: submit,
      children: [
        _FormSection(
          label: 'SOURCE PROJECT',
          child: _ValueRow(
            icon: CupertinoIcons.folder,
            title: widget.project.name,
            subtitle: widget.project.dir,
          ),
        ),
        _FormSection(
          label: 'BRANCH',
          child: Column(
            children: [
              TextField(
                controller: branch,
                autofocus: true,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: 'feature/my-task',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                ),
              ),
              _SoftDivider(),
              _TappableValueRow(
                title: 'Create from',
                value: base.isEmpty ? 'Current HEAD' : base,
                onTap: saving ? null : chooseBase,
              ),
            ],
          ),
        ),
        _FormSection(
          label: 'LOCATION',
          footer: 'The branch folder will be created inside this directory.',
          child: _TappableValueRow(
            title: 'Worktrees folder',
            value: baseDir.isEmpty ? 'Choose…' : baseDir,
            onTap: saving ? null : chooseLocation,
          ),
        ),
        _FormSection(
          label: 'ENVIRONMENT',
          child: _SwitchRow(
            title: 'Prepare with agent',
            subtitle: 'Copies env files and configures isolated ports',
            value: provision,
            onChanged: saving
                ? null
                : (value) => setState(() => provision = value),
          ),
        ),
        if (error.isNotEmpty) _FormError(error),
      ],
    );
  }
}

class _RemoteDirectoryPickerScreen extends StatefulWidget {
  const _RemoteDirectoryPickerScreen({
    required this.state,
    this.initialPath = '',
  });

  final DeckMobileState state;
  final String initialPath;

  @override
  State<_RemoteDirectoryPickerScreen> createState() =>
      _RemoteDirectoryPickerScreenState();
}

class _RemoteDirectoryPickerScreenState
    extends State<_RemoteDirectoryPickerScreen> {
  RemoteDirectoryListing? listing;
  bool loading = true;
  String error = '';

  @override
  void initState() {
    super.initState();
    unawaited(load(widget.initialPath));
  }

  Future<void> load(String path, {bool fallbackToHome = true}) async {
    setState(() {
      loading = true;
      error = '';
    });
    try {
      final next = await widget.state.listDirectories(path);
      if (mounted) setState(() => listing = next);
    } catch (value) {
      if (path.isNotEmpty && fallbackToHome) {
        await load('', fallbackToHome: false);
        return;
      }
      if (mounted) setState(() => error = _errorText(value));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = listing;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leadingWidth: 86,
        leading: CupertinoButton(
          padding: const EdgeInsets.only(left: 14),
          alignment: Alignment.centerLeft,
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        title: const Text('Choose Folder'),
        actions: [
          SizedBox(
            width: 86,
            child: CupertinoButton(
              padding: const EdgeInsets.only(right: 14),
              alignment: Alignment.centerRight,
              onPressed: current == null || loading
                  ? null
                  : () => Navigator.pop(context, current.path),
              child: const Text(
                'Choose',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (current != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                color: colors.surfaceContainerHighest.withValues(alpha: 0.22),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.folder_fill,
                      size: 17,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _displayRemotePath(current.path, current.homePath),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(child: _directoryBody(context, current)),
          ],
        ),
      ),
    );
  }

  Widget _directoryBody(BuildContext context, RemoteDirectoryListing? current) {
    final colors = Theme.of(context).colorScheme;
    if (loading && current == null) {
      return const Center(child: CupertinoActivityIndicator(radius: 12));
    }
    if (error.isNotEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.exclamationmark_triangle,
                size: 38,
                color: colors.error,
              ),
              const SizedBox(height: 12),
              Text(error, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              CupertinoButton(
                onPressed: () => load(''),
                child: const Text('Try Again'),
              ),
            ],
          ),
        ),
      );
    }
    if (current == null) return const SizedBox.shrink();
    final hasParent = current.parentPath != null;
    final count = current.entries.length + (hasParent ? 1 : 0);
    if (count == 0) {
      return Center(
        child: Text(
          'No folders inside',
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
      );
    }
    return Stack(
      children: [
        ListView.builder(
          padding: const EdgeInsets.only(top: 6, bottom: 24),
          itemCount: count,
          itemBuilder: (context, index) {
            if (hasParent && index == 0) {
              return _DirectoryRow(
                icon: CupertinoIcons.arrow_up_left,
                name: 'Parent Folder',
                subtitle: _displayRemotePath(
                  current.parentPath!,
                  current.homePath,
                ),
                onTap: () => load(current.parentPath!),
              );
            }
            final entry = current.entries[index - (hasParent ? 1 : 0)];
            return _DirectoryRow(
              icon: CupertinoIcons.folder_fill,
              name: entry.name,
              subtitle: _displayRemotePath(entry.path, current.homePath),
              onTap: () => load(entry.path),
            );
          },
        ),
        if (loading)
          const Positioned(
            top: 8,
            right: 14,
            child: CupertinoActivityIndicator(radius: 8),
          ),
      ],
    );
  }
}

class _DirectoryRow extends StatelessWidget {
  const _DirectoryRow({
    required this.icon,
    required this.name,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String name;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      onPressed: onTap,
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 22, color: colors.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(
            CupertinoIcons.chevron_right,
            size: 15,
            color: colors.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

String _displayRemotePath(String path, String homePath) {
  if (path == homePath) return '~';
  if (path.startsWith('$homePath/')) {
    return '~${path.substring(homePath.length)}';
  }
  return path;
}

class _FormPage extends StatelessWidget {
  const _FormPage({
    required this.title,
    required this.actionLabel,
    required this.saving,
    required this.actionEnabled,
    required this.onSubmit,
    required this.children,
  });

  final String title;
  final String actionLabel;
  final bool saving;
  final bool actionEnabled;
  final VoidCallback onSubmit;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leadingWidth: 86,
          leading: CupertinoButton(
            padding: const EdgeInsets.only(left: 14),
            alignment: Alignment.centerLeft,
            onPressed: saving ? null : () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          title: Text(title),
          actions: [
            SizedBox(
              width: 86,
              child: CupertinoButton(
                padding: const EdgeInsets.only(right: 14),
                alignment: Alignment.centerRight,
                onPressed: actionEnabled && !saving ? onSubmit : null,
                child: saving
                    ? const CupertinoActivityIndicator(radius: 9)
                    : Text(
                        actionLabel,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 36),
            children: children,
          ),
        ),
        backgroundColor: colors.surface,
      ),
    );
  }
}

class _FormSection extends StatelessWidget {
  const _FormSection({required this.label, required this.child, this.footer});

  final String label;
  final Widget child;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 14, bottom: 7),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                letterSpacing: 0.2,
              ),
            ),
          ),
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: dark ? const Color(0xff1c1c1e) : Colors.white,
              borderRadius: BorderRadius.circular(14),
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 7, 14, 0),
              child: Text(
                footer!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ValueRow extends StatelessWidget {
  const _ValueRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Icon(icon, size: 21, color: colors.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          CupertinoSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _TappableValueRow extends StatelessWidget {
  const _TappableValueRow({
    required this.title,
    required this.value,
    required this.onTap,
  });

  final String title;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Text(title),
            const Spacer(),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: 7),
            Icon(
              CupertinoIcons.chevron_right,
              size: 15,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _SoftDivider extends StatelessWidget {
  const _SoftDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 0.5,
      margin: const EdgeInsets.only(left: 14),
      color: Theme.of(context).dividerColor,
    );
  }
}

class _FormError extends StatelessWidget {
  const _FormError(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: colors.errorContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(CupertinoIcons.exclamationmark_circle, color: colors.error),
          const SizedBox(width: 9),
          Expanded(child: Text(message)),
        ],
      ),
    );
  }
}

class _ProjectAction extends StatelessWidget {
  const _ProjectAction({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 24),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 12,
                  color: CupertinoColors.secondaryLabel,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

void _showError(BuildContext context, Object error) {
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(_errorText(error))));
}

String _errorText(Object error) => error
    .toString()
    .replaceFirst('Bad state: ', '')
    .replaceFirst('StateError: ', '');
