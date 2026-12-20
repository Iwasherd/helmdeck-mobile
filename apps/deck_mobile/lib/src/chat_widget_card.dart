import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'mermaid_diagram.dart';
import 'native_content.dart';
import 'widget_document.dart';

/// Shows a ```widget block: a snapshot in the chat, and the live page on tap.
class ChatWidgetCard extends StatefulWidget {
  const ChatWidgetCard({required this.source, required this.onCopy, super.key});

  final String source;
  final VoidCallback onCopy;

  @override
  State<ChatWidgetCard> createState() => _ChatWidgetCardState();
}

class _ChatWidgetCardState extends State<ChatWidgetCard> {
  Timer? _debounce;
  Future<Uint8List>? _image;
  bool? _dark;
  bool _showSource = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (_dark != dark) {
      _dark = dark;
      _schedule();
    }
  }

  @override
  void didUpdateWidget(ChatWidgetCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) _schedule();
  }

  void _schedule() {
    _debounce?.cancel();
    _image = null;
    // A streaming message may still contain an unfinished widget.
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      final source = widget.source;
      final dark = _dark!;
      setState(() {
        _image = SnapshotImages.render(
          ('widget', source, dark),
          () => NativeContent.renderWidget(
            buildWidgetDocument(source, dark: dark),
            dark: dark,
          ),
        );
      });
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      await NativeContent.previewHtml(
        'Widget',
        buildWidgetDocument(widget.source, dark: _dark ?? true),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open the widget: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    key: ValueKey(_image),
    future: _image,
    builder: (context, snapshot) {
      final bytes = snapshot.data;
      return Card.outlined(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.widgets_outlined, size: 18),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('Widget')),
                  IconButton(
                    tooltip: _showSource
                        ? 'Hide widget source'
                        : 'Show widget source',
                    onPressed: () => setState(() => _showSource = !_showSource),
                    icon: const Icon(Icons.code, size: 19),
                  ),
                  IconButton(
                    tooltip: 'Copy widget code',
                    onPressed: widget.onCopy,
                    icon: const Icon(Icons.copy, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Open interactive widget',
                    onPressed: _open,
                    icon: const Icon(Icons.open_in_full, size: 18),
                  ),
                ],
              ),
              if (bytes != null)
                Semantics(
                  label: 'Open interactive widget',
                  button: true,
                  child: InkWell(
                    onTap: _open,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 1400),
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.fitWidth,
                        alignment: Alignment.topCenter,
                      ),
                    ),
                  ),
                )
              else if (snapshot.hasError)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: TextButton.icon(
                    onPressed: _open,
                    icon: const Icon(Icons.touch_app_outlined),
                    label: const Text(
                      'Preview failed. Tap to open the widget.',
                    ),
                  ),
                )
              else
                const SizedBox(
                  height: 100,
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (_showSource)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Text(
                    widget.source,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
