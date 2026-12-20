import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'agent_engine_picker.dart';
import 'app_state.dart';

class AgentModelButton extends StatelessWidget {
  const AgentModelButton({required this.state, super.key});

  final DeckMobileState state;

  @override
  Widget build(BuildContext context) {
    final computer = state.activeComputer;
    final project = state.activeProject;
    if (computer == null || project == null) return const SizedBox.shrink();
    final enabled =
        computer.connected &&
        !state.activeEngineSwitching &&
        !state.activeAgentState.busy;
    return CupertinoButton(
      key: const ValueKey('choose-agent-model'),
      padding: const EdgeInsets.symmetric(horizontal: 7),
      minimumSize: const Size(0, 30),
      onPressed: !enabled
          ? null
          : () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) => AgentModelPicker(
                state: state,
                computer: computer,
                project: project,
              ),
            ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(CupertinoIcons.slider_horizontal_3, size: 14),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Model: ${project.selectedModel.isEmpty ? 'Default' : project.selectedModel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(width: 4),
          const Icon(CupertinoIcons.chevron_up_chevron_down, size: 10),
        ],
      ),
    );
  }
}

class AgentModelPicker extends StatefulWidget {
  const AgentModelPicker({
    required this.state,
    required this.computer,
    required this.project,
    super.key,
  });

  final DeckMobileState state;
  final RemoteComputerSession computer;
  final RemoteProject project;

  @override
  State<AgentModelPicker> createState() => _AgentModelPickerState();
}

class _AgentModelPickerState extends State<AgentModelPicker> {
  late Future<List<RemoteAgentModel>> _models;
  bool _saving = false;
  String? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _models = _load();
  }

  Future<List<RemoteAgentModel>> _load() => widget.computer.client.agentModels(
    widget.project.id,
    engine: projectEngine(widget.project),
  );

  String _errorText(Object error) {
    final message = error.toString().replaceFirst('Bad state: ', '');
    if (message.contains('Unsupported remote method')) {
      return 'This Desktop version does not support model selection. Update and restart Helmdeck Desktop.';
    }
    return message;
  }

  Future<void> _select(String model) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.state.setAgentModel(
        computer: widget.computer,
        project: widget.project,
        model: model,
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = _errorText(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.state,
    builder: (context, _) {
      final current = widget.computer.projects
          .where((project) => project.id == widget.project.id)
          .firstOrNull;
      final changed =
          current == null ||
          projectEngine(current) != projectEngine(widget.project);
      final busy =
          (widget.computer.chats[widget.project.id]?.agentState ??
                  current?.agentState ??
                  const RemoteAgentState())
              .busy;
      final enabled =
          !_saving &&
          !changed &&
          !busy &&
          !widget.computer.removed &&
          widget.computer.connected;
      return SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.72,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${agentEngineLabel(projectEngine(widget.project))} model',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: _saving ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  projectEngine(widget.project) == 'codex'
                      ? 'Shared by all Codex projects on ${widget.computer.name}. Applies from the next turn.'
                      : 'For ${widget.project.name} on ${widget.computer.name}. Applies from the next turn.',
                ),
              ),
              if (_saving) const LinearProgressIndicator(),
              if (!enabled && !_saving)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    changed
                        ? 'Agent changed. Close this picker and open it again.'
                        : busy
                        ? 'Wait for the agent to finish.'
                        : 'Computer offline',
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              Expanded(
                child: FutureBuilder<List<RemoteAgentModel>>(
                  future: _models,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_errorText(snapshot.error!)),
                              TextButton(
                                onPressed: () => setState(() {
                                  _models = _load();
                                }),
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(child: CupertinoActivityIndicator());
                    }
                    final models = {
                      for (final model in snapshot.data!) model.id: model,
                    }.values.toList();
                    final selected =
                        current?.selectedModel ?? widget.project.selectedModel;
                    return Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: TextField(
                            decoration: const InputDecoration(
                              hintText: 'Search models',
                              prefixIcon: Icon(Icons.search),
                            ),
                            onChanged: (value) => setState(() {
                              _query = value.toLowerCase();
                            }),
                          ),
                        ),
                        Expanded(
                          child: ListView(
                            children: [
                              ListTile(
                                title: const Text('Default'),
                                subtitle: const Text(
                                  'Use the agent’s default model',
                                ),
                                trailing: selected.isEmpty
                                    ? const Icon(Icons.check)
                                    : null,
                                enabled: enabled,
                                onTap: () => _select(''),
                              ),
                              if (selected.isNotEmpty &&
                                  !models.any((m) => m.id == selected))
                                ListTile(
                                  title: Text(selected),
                                  subtitle: const Text(
                                    'Current model · not in the available list',
                                  ),
                                  trailing: const Icon(Icons.check),
                                  enabled: false,
                                ),
                              if (models.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.all(20),
                                  child: Text(
                                    'No models returned by Desktop. Check the agent login on the computer.',
                                  ),
                                ),
                              for (final model in models.where(
                                (m) => '${m.name} ${m.id}'
                                    .toLowerCase()
                                    .contains(_query),
                              ))
                                ListTile(
                                  title: Text(model.name),
                                  subtitle: model.id == model.name
                                      ? null
                                      : Text(model.id),
                                  trailing: selected == model.id
                                      ? const Icon(Icons.check)
                                      : null,
                                  enabled: enabled,
                                  onTap: () => _select(model.id),
                                ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
