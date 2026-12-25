import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:test/test.dart';

void main() {
  test('reads the engine and model of Grok and Google projects', () {
    final grok = RemoteProject.fromJson({
      'engine': 'grok',
      'codexModel': 'other',
      'grokModel': 'grok-4.6',
    });
    expect((grok.agentEngine, grok.selectedModel), ('grok', 'grok-4.6'));
    final google = RemoteProject.fromJson({'engine': 'google'});
    expect((google.agentEngine, google.selectedModel), ('google', ''));
    expect(RemoteProject.fromJson({'engine': 'new'}).agentEngine, 'codex');
  });

  test('project model is engine-specific and backwards compatible', () {
    expect(RemoteProject.fromJson({}).selectedModel, '');
    expect(
      RemoteProject.fromJson({
        'model': 'claude-test',
        'codexModel': 'codex-test',
      }).selectedModel,
      'codex-test',
    );
    expect(
      RemoteProject.fromJson({
        'engine': 'claude',
        'model': 'claude-test',
        'codexModel': 'codex-test',
      }).selectedModel,
      'claude-test',
    );
  });

  test(
    'catalog and mutation RPCs carry project, engine and exact model id',
    () async {
      final client = _Client();
      final models = await client.agentModels('p', engine: 'claude');
      expect(models.single.id, 'model-id');
      expect(models.single.name, 'Model name');
      expect(client.params, {'projectId': 'p', 'engine': 'claude'});
      final projects = await client.setAgentModel(
        'p',
        engine: 'claude',
        model: '',
      );
      expect(client.method, 'model.set');
      expect(client.params, {
        'projectId': 'p',
        'engine': 'claude',
        'model': '',
      });
      expect(projects.single.id, 'p');
    },
  );
}

class _Client extends DeckRemoteClient {
  String? method;
  JsonMap? params;

  @override
  Future<Object?> rpc(String method, [JsonMap params = const {}]) async {
    this.method = method;
    this.params = params;
    if (method == 'engine.models') {
      return [
        {'id': 'model-id', 'name': 'Model name'},
        {'id': '', 'name': 'Invalid'},
      ];
    }
    return {
      'projects': [
        {'id': 'p', 'engine': 'claude', 'model': ''},
      ],
    };
  }
}
