import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'native_content.dart';

// Keep only a small number of finished snapshots (diagrams and widgets), and use one
// WebKit renderer at a time. Chat rebuilds and scrolling must not create many native
// web processes.
class SnapshotImages {
  static final _cache = <(String, String, bool), Future<Uint8List>>{};
  static Future<void>? _queue;

  static Future<Uint8List> render(
    (String, String, bool) key,
    Future<Uint8List> Function() draw,
  ) {
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return cached;
    }
    final request = (_queue ?? Future<void>.value()).then((_) => draw());
    late final Future<void> tail;
    void release() {
      if (identical(_queue, tail)) _queue = null;
    }

    tail = request.then<void>(
      (_) => release(),
      onError: (Object _) {
        if (identical(_cache[key], request)) _cache.remove(key);
        release();
      },
    );
    _queue = tail;
    if (_cache.length >= 16) _cache.remove(_cache.keys.first);
    _cache[key] = request;
    return request;
  }
}

class MermaidDiagram extends StatefulWidget {
  const MermaidDiagram({required this.source, required this.onCopy, super.key});
  final String source;
  final VoidCallback onCopy;

  @override
  State<MermaidDiagram> createState() => _MermaidDiagramState();
}

class _MermaidDiagramState extends State<MermaidDiagram> {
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
  void didUpdateWidget(MermaidDiagram oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) _schedule();
  }

  void _schedule() {
    _debounce?.cancel();
    _image = null;
    // A streaming message may still contain an unfinished Mermaid block.
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() {
        final source = widget.source;
        final dark = _dark!;
        _image = SnapshotImages.render((
          'mermaid',
          source,
          dark,
        ), () => NativeContent.renderMermaid(source, dark: dark));
      });
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _open(Uint8List bytes) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Diagram')),
          body: SizedBox.expand(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 12,
              child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
            ),
          ),
        ),
      ),
    );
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
                  const Icon(Icons.account_tree_outlined, size: 18),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('Diagram')),
                  IconButton(
                    tooltip: _showSource
                        ? 'Hide diagram source'
                        : 'Show diagram source',
                    onPressed: () => setState(() => _showSource = !_showSource),
                    icon: const Icon(Icons.code, size: 19),
                  ),
                  IconButton(
                    tooltip: 'Copy diagram code',
                    onPressed: widget.onCopy,
                    icon: const Icon(Icons.copy, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Expand diagram',
                    onPressed: bytes == null ? null : () => _open(bytes),
                    icon: const Icon(Icons.open_in_full, size: 18),
                  ),
                ],
              ),
              if (bytes != null)
                Semantics(
                  label: 'Open diagram',
                  button: true,
                  child: InkWell(
                    onTap: () => _open(bytes),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: 80,
                        maxHeight: 300,
                      ),
                      child: Image.memory(bytes, fit: BoxFit.contain),
                    ),
                  ),
                )
              else if (snapshot.hasError)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'Could not draw this diagram. Its source is shown below.',
                  ),
                )
              else
                const SizedBox(
                  height: 100,
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (_showSource || snapshot.hasError)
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
