import 'dart:async';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/foundation.dart';
import 'package:xterm/xterm.dart';

/// A project's terminal survives tab changes, but never replays command input
/// after a disconnect: a lost acknowledgement may still mean it was executed.
class RemoteTerminalSession extends ChangeNotifier {
  RemoteTerminalSession({required this.client, required this.projectId}) {
    terminal.onOutput = sendInput;
    terminal.onResize = (cols, rows, _, _) => _scheduleResize();
    _events = client.events.listen(_onEvent);
    _connections = client.connectionStates.listen(_onConnection);
  }

  final DeckRemoteClient client;
  final String projectId;
  final Terminal terminal = Terminal(maxLines: 5000);
  late final StreamSubscription<RemoteEvent> _events;
  late final StreamSubscription<RemoteConnectionState> _connections;
  Timer? _resizeTimer;
  Timer? _inputTimer;
  String _pendingInput = '';
  int _generation = 0;
  int? _sendingGeneration;
  bool _visible = false;
  bool _disposed = false;
  bool opening = false;
  bool opened = false;
  int? exitCode;
  String error = '';

  bool get connected => client.connected;
  bool get canInput => !_disposed && connected && opened && !opening;

  void setVisible(bool visible) {
    _visible = visible;
    if (!visible) _resizeTimer?.cancel();
    if (visible && connected) {
      if (opened) {
        _scheduleResize();
      } else {
        unawaited(open());
      }
    }
  }

  Future<void> open() async {
    if (_disposed || opening || opened) return;
    if (!connected) {
      error = 'Computer is offline';
      notifyListeners();
      return;
    }
    final generation = ++_generation;
    opening = true;
    exitCode = null;
    error = '';
    notifyListeners();
    try {
      await client.openTerminal(
        projectId,
        cols: terminal.viewWidth,
        rows: terminal.viewHeight,
      );
      if (!_isCurrent(generation)) return;
      opened = true;
      // term.open can attach to a PTY already open on Desktop. Resize that
      // existing PTY too, including when the phone keyboard changes height.
      _scheduleResize();
    } catch (exception) {
      if (_isCurrent(generation)) error = _errorText(exception);
    } finally {
      if (_isCurrent(generation)) {
        opening = false;
        notifyListeners();
      }
    }
  }

  void sendInput(String data) {
    if (!canInput || data.isEmpty) return;
    _pendingInput += data;
    _inputTimer ??= Timer(const Duration(milliseconds: 16), () {
      _inputTimer = null;
      unawaited(_flushInput());
    });
  }

  Future<void> _flushInput() async {
    if (!canInput || _sendingGeneration != null) return;
    final generation = _generation;
    _sendingGeneration = generation;
    try {
      while (_isCurrent(generation) && canInput && _pendingInput.isNotEmpty) {
        final data = _pendingInput;
        _pendingInput = '';
        // Serialize writes so asynchronous encryption/RPC cannot reorder keys.
        await client.sendTerminalInput(projectId, data);
      }
    } catch (exception) {
      if (_isCurrent(generation)) {
        _invalidate();
        error = 'Input was not confirmed. ${_errorText(exception)}';
        notifyListeners();
      }
    } finally {
      if (_sendingGeneration == generation) _sendingGeneration = null;
    }
  }

  void _scheduleResize() {
    _resizeTimer?.cancel();
    if (!_visible || _disposed) return;
    _resizeTimer = Timer(const Duration(milliseconds: 100), () {
      if (!canInput || !_visible) return;
      unawaited(_resize());
    });
  }

  Future<void> _resize() async {
    final generation = _generation;
    try {
      await client.resizeTerminal(
        projectId,
        cols: terminal.viewWidth,
        rows: terminal.viewHeight,
      );
    } catch (exception) {
      if (_isCurrent(generation)) {
        error = _errorText(exception);
        notifyListeners();
      }
    }
  }

  void _onEvent(RemoteEvent event) {
    if (_disposed || event.projectId != projectId || (!opened && !opening)) {
      return;
    }
    if (event.event == 'term:data' && event.data is String) {
      terminal.write(event.data as String);
    } else if (event.event == 'term:exit') {
      _invalidate();
      exitCode = (event.data as num?)?.toInt() ?? 0;
      terminal.write('\r\n[Session ended, code $exitCode]\r\n');
      notifyListeners();
    }
  }

  void _onConnection(RemoteConnectionState connection) {
    if (_disposed) return;
    if (!connection.isConnected) {
      if (opened || opening) {
        terminal.write('\r\n[Disconnected — output may be missing]\r\n');
      }
      _invalidate();
    } else if (_visible) {
      unawaited(open());
    }
    notifyListeners();
  }

  void _invalidate() {
    _generation += 1;
    opening = false;
    opened = false;
    _pendingInput = '';
    _sendingGeneration = null;
    _inputTimer?.cancel();
    _inputTimer = null;
    _resizeTimer?.cancel();
  }

  bool _isCurrent(int generation) => !_disposed && generation == _generation;

  String _errorText(Object exception) =>
      exception.toString().replaceFirst('Bad state: ', '');

  @override
  void dispose() {
    _disposed = true;
    _invalidate();
    terminal.onOutput = null;
    terminal.onResize = null;
    unawaited(_events.cancel());
    unawaited(_connections.cancel());
    // Do not term.detach: the PTY is shared with Desktop and other devices.
    super.dispose();
  }
}
