import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import 'terminal_session.dart';

class ProjectTerminalView extends StatefulWidget {
  const ProjectTerminalView({required this.session, super.key});

  final RemoteTerminalSession session;

  @override
  State<ProjectTerminalView> createState() => _ProjectTerminalViewState();
}

class _ProjectTerminalViewState extends State<ProjectTerminalView> {
  final _focus = FocusNode();
  final _controller = TerminalController();

  @override
  void initState() {
    super.initState();
    widget.session.setVisible(true);
  }

  @override
  void didUpdateWidget(ProjectTerminalView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.setVisible(false);
      _controller.clearSelection();
      widget.session.setVisible(true);
    }
  }

  @override
  void dispose() {
    widget.session.setVisible(false);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final session = widget.session;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || widget.session != session || !session.canInput) return;
    if (data?.text case final text?) session.terminal.paste(text);
    _focus.requestFocus();
  }

  Future<void> _copy() async {
    final selection = _controller.selection;
    if (selection == null) return;
    final text = widget.session.terminal.buffer.getText(selection);
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) _controller.clearSelection();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.session,
      builder: (context, _) {
        final session = widget.session;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      !session.connected
                          ? 'Computer is offline'
                          : session.opening
                          ? 'Opening terminal…'
                          : session.opened
                          ? 'Terminal'
                          : session.exitCode != null
                          ? 'Session ended (${session.exitCode})'
                          : 'Terminal is closed',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (!session.opened && !session.opening)
                    TextButton(
                      onPressed: session.connected ? session.open : null,
                      child: const Text('Open terminal'),
                    ),
                  ListenableBuilder(
                    listenable: _controller,
                    builder: (context, _) => IconButton(
                      tooltip: 'Copy selection',
                      onPressed: _controller.selection == null ? null : _copy,
                      icon: const Icon(Icons.copy, size: 20),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Paste',
                    onPressed: session.canInput ? _paste : null,
                    icon: const Icon(Icons.content_paste, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Toggle keyboard',
                    onPressed: !session.canInput
                        ? null
                        : () => _focus.hasFocus
                              ? _focus.unfocus()
                              : _focus.requestFocus(),
                    icon: const Icon(Icons.keyboard, size: 22),
                  ),
                ],
              ),
            ),
            if (session.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Text(
                  session.error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (session.opening) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: TerminalView(
                session.terminal,
                controller: _controller,
                focusNode: _focus,
                readOnly: !session.canInput,
                textStyle: const TerminalStyle(fontSize: 13),
                padding: const EdgeInsets.all(8),
                keyboardType: TextInputType.visiblePassword,
                deleteDetection: true,
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _key('Ctrl+C', TerminalKey.keyC, ctrl: true),
                  _key('Tab', TerminalKey.tab),
                  _key('Esc', TerminalKey.escape),
                  _key('↑', TerminalKey.arrowUp, tooltip: 'Previous command'),
                  _key('↓', TerminalKey.arrowDown, tooltip: 'Next command'),
                  _key('←', TerminalKey.arrowLeft, tooltip: 'Cursor left'),
                  _key('→', TerminalKey.arrowRight, tooltip: 'Cursor right'),
                  _key('Enter', TerminalKey.enter),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _key(
    String label,
    TerminalKey key, {
    bool ctrl = false,
    String? tooltip,
  }) {
    return Tooltip(
      message: tooltip ?? label,
      child: TextButton(
        style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
        onPressed: widget.session.canInput
            ? () {
                widget.session.terminal.keyInput(key, ctrl: ctrl);
              }
            : null,
        child: Text(label),
      ),
    );
  }
}
