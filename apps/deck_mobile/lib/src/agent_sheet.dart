import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'agent_engine_picker.dart';
import 'agent_model_picker.dart';
import 'app_state.dart';
import 'usage_view.dart';

/// Short state of the agent for the header and the sheet.
String agentStatusLabel(DeckMobileState state) {
  final agent = state.activeAgentState;
  if (state.activeEngineSwitching) {
    return 'Switching to ${agentEngineLabel(state.activeEngineSwitchTarget!)}…';
  }
  if (!state.computerConnected) return 'Computer offline';
  if (!agent.connected) return 'Agent stopped';
  if (!agent.busy) return 'Ready';
  return agent.status == 'queued' ? 'Agent is starting' : 'Agent is working';
}

/// The only status element of the header; everything else is in the sheet.
class AgentPill extends StatelessWidget {
  const AgentPill({
    required this.state,
    required this.onShowComputers,
    super.key,
  });

  final DeckMobileState state;
  final VoidCallback onShowComputers;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final project = state.activeProject;
    final online = state.computerConnected;
    final working = state.activeAgentState.busy || state.activeEngineSwitching;
    return Semantics(
      button: true,
      label: 'Agent settings, ${agentStatusLabel(state)}',
      child: CupertinoButton(
        key: const ValueKey('agent-pill'),
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) =>
              AgentSheet(state: state, onShowComputers: onShowComputers),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: BorderRadius.circular(99),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (online && working)
                CupertinoActivityIndicator(radius: 6, color: colors.primary)
              else
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: online && state.activeAgentState.connected
                        ? colors.tertiary
                        : colors.error,
                  ),
                ),
              const SizedBox(width: 8),
              Text(
                !online
                    ? 'Offline'
                    : project == null
                    ? 'Connected'
                    : agentEngineLabel(projectEngine(project)),
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(width: 5),
              Icon(
                CupertinoIcons.chevron_down,
                size: 11,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AgentSheet extends StatelessWidget {
  const AgentSheet({
    required this.state,
    required this.onShowComputers,
    super.key,
  });

  final DeckMobileState state;
  final VoidCallback onShowComputers;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: state,
    builder: (context, _) {
      final project = state.activeProject;
      final agent = state.activeAgentState;
      final online = state.computerConnected;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                agentStatusLabel(state),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              if (project != null) ...[
                _SheetRow(
                  label: 'Agent',
                  child: _SheetButton(
                    text: agentEngineLabel(projectEngine(project)),
                    onPressed: online && !state.activeEngineSwitching
                        ? () => _switchAgent(context, project)
                        : null,
                  ),
                ),
                _SheetRow(
                  label: 'Model',
                  child: AgentModelButton(state: state),
                ),
                // The desktop reads limits of these two subscriptions only.
                if (const {'claude', 'codex'}.contains(projectEngine(project)))
                  _SheetRow(
                    label: 'Limits',
                    child: UsageButton(state: state),
                  ),
              ],
              _SheetRow(
                label: 'Computer',
                child: _SheetButton(
                  text: state.activeComputer?.name ?? 'Choose',
                  onPressed: () {
                    Navigator.pop(context);
                    onShowComputers();
                  },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: online ? state.refreshActive : null,
                      child: const Text('Refresh'),
                    ),
                  ),
                  if (project != null && online && !agent.connected) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: state.startAgent,
                        child: const Text('Start agent'),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      );
    },
  );

  Future<void> _switchAgent(BuildContext context, RemoteProject project) async {
    final messenger = ScaffoldMessenger.of(context);
    void show(String message) => messenger.showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(message)),
    );
    final choice = await showAgentEnginePicker(
      context,
      project,
      integrationStates: state.activeComputer?.client.integrationStates(),
    );
    if (choice == null) return;
    // The page shows the result: a snack bar would be hidden under this sheet.
    if (context.mounted) Navigator.pop(context);
    try {
      await state.switchEngine(target: choice.engine, mode: choice.mode);
      show('Switched to ${agentEngineLabel(choice.engine)}');
    } catch (error) {
      show(error.toString().replaceFirst('Bad state: ', ''));
    }
  }
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 50),
    child: Row(
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Align(alignment: Alignment.centerRight, child: child),
        ),
      ],
    ),
  );
}

class _SheetButton extends StatelessWidget {
  const _SheetButton({required this.text, required this.onPressed});

  final String text;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => CupertinoButton(
    padding: const EdgeInsets.symmetric(horizontal: 7),
    minimumSize: const Size(0, 44),
    onPressed: onPressed,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15),
          ),
        ),
        const SizedBox(width: 5),
        const Icon(CupertinoIcons.chevron_right, size: 13),
      ],
    ),
  );
}
