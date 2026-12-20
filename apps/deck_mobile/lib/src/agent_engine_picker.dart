import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/cupertino.dart';

class AgentEngineChoice {
  const AgentEngineChoice({required this.engine, required this.mode});

  final String engine;
  final RemoteEngineSwitchMode mode;
}

String projectEngine(RemoteProject project) =>
    project.engine == 'claude' ? 'claude' : 'codex';

String agentEngineLabel(String engine) =>
    engine == 'claude' ? 'Claude Code' : 'Codex';

Future<AgentEngineChoice?> showAgentEnginePicker(
  BuildContext context,
  RemoteProject project,
) async {
  final current = projectEngine(project);
  final target = await showCupertinoModalPopup<String>(
    context: context,
    builder: (context) => CupertinoActionSheet(
      title: const Text('Choose agent'),
      message: Text(
        '${project.name} uses its own agent. You can carry the current conversation across.',
      ),
      actions: [
        _engineAction(
          context,
          engine: 'codex',
          current: current,
          icon: CupertinoIcons.command,
          subtitle: 'OpenAI · ChatGPT subscription',
        ),
        _engineAction(
          context,
          engine: 'claude',
          current: current,
          icon: CupertinoIcons.sparkles,
          subtitle: 'Anthropic · Claude subscription',
        ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ),
  );
  if (target == null || target == current || !context.mounted) return null;

  final mode = await showCupertinoModalPopup<RemoteEngineSwitchMode>(
    context: context,
    builder: (context) => CupertinoActionSheet(
      title: Text('Switch to ${agentEngineLabel(target)}?'),
      message: const Text('Choose how to continue the current conversation.'),
      actions: [
        CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(context, RemoteEngineSwitchMode.full),
          child: const _TransferActionLabel(
            title: 'Full transfer',
            subtitle: 'Send the conversation to the new agent now',
          ),
        ),
        CupertinoActionSheetAction(
          onPressed: () =>
              Navigator.pop(context, RemoteEngineSwitchMode.silent),
          child: const _TransferActionLabel(
            title: 'Silent transfer',
            subtitle: 'Attach context to your next message',
          ),
        ),
        CupertinoActionSheetAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(context, RemoteEngineSwitchMode.fresh),
          child: const _TransferActionLabel(
            title: 'Fresh start',
            subtitle: 'Switch without carrying conversation context',
          ),
        ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ),
  );
  return mode == null ? null : AgentEngineChoice(engine: target, mode: mode);
}

CupertinoActionSheetAction _engineAction(
  BuildContext context, {
  required String engine,
  required String current,
  required IconData icon,
  required String subtitle,
}) {
  final selected = engine == current;
  return CupertinoActionSheetAction(
    isDefaultAction: selected,
    onPressed: () => Navigator.pop(context, engine),
    child: Row(
      children: [
        Icon(icon, size: 21),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(agentEngineLabel(engine)),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  color: CupertinoColors.secondaryLabel,
                ),
              ),
            ],
          ),
        ),
        if (selected) const Icon(CupertinoIcons.check_mark, size: 18),
      ],
    ),
  );
}

class _TransferActionLabel extends StatelessWidget {
  const _TransferActionLabel({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(title),
        const SizedBox(height: 2),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w400,
            color: CupertinoColors.secondaryLabel,
          ),
        ),
      ],
    );
  }
}
