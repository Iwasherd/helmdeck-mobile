import 'dart:convert';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import 'app_state.dart';
import 'chat_links.dart';
import 'native_content.dart';

class FilesView extends StatefulWidget {
  const FilesView({required this.state, required this.projectKey, super.key});

  final DeckMobileState state;
  final String projectKey;

  @override
  State<FilesView> createState() => _FilesViewState();
}

class _FilesViewState extends State<FilesView> {
  List<RemoteFileEntry> root = [];
  bool loading = true;
  String error = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(covariant FilesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.projectKey != widget.projectKey) load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = '';
      root = [];
    });
    try {
      final entries = await widget.state.listDirectory('');
      if (mounted) setState(() => root = entries);
    } catch (exception) {
      if (mounted) setState(() => error = exception.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.state.computerConnected) {
      return const _FilesEmpty(
        icon: Icons.cloud_off_outlined,
        title: 'Computer is offline',
        subtitle: 'The file tree will refresh after reconnection.',
      );
    }
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error.isNotEmpty) {
      return _FilesEmpty(
        icon: Icons.error_outline,
        title: 'Could not load files',
        subtitle: error,
        onRetry: load,
      );
    }
    if (root.isEmpty) {
      return _FilesEmpty(
        icon: Icons.folder_open_outlined,
        title: 'No visible files',
        subtitle: 'This project is empty or all entries are excluded.',
        onRetry: load,
      );
    }
    return RefreshIndicator.adaptive(
      onRefresh: load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 28),
        itemCount: root.length,
        itemBuilder: (context, index) => FileTreeNode(
          key: ValueKey('${widget.projectKey}:${root[index].path}'),
          state: widget.state,
          entry: root[index],
          depth: 0,
        ),
      ),
    );
  }
}

class FileTreeNode extends StatefulWidget {
  const FileTreeNode({
    required this.state,
    required this.entry,
    required this.depth,
    super.key,
  });

  final DeckMobileState state;
  final RemoteFileEntry entry;
  final int depth;

  @override
  State<FileTreeNode> createState() => _FileTreeNodeState();
}

class _FileTreeNodeState extends State<FileTreeNode> {
  bool expanded = false;
  bool loading = false;
  List<RemoteFileEntry>? children;

  Future<void> toggle() async {
    if (!widget.entry.isDirectory) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              FileViewerScreen(state: widget.state, entry: widget.entry),
        ),
      );
      return;
    }
    setState(() => expanded = !expanded);
    if (!expanded || children != null || loading) return;
    setState(() => loading = true);
    try {
      final rows = await widget.state.listDirectory(widget.entry.path);
      if (mounted) setState(() => children = rows);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: toggle,
          child: Padding(
            padding: EdgeInsets.fromLTRB(6 + widget.depth * 14, 5, 8, 5),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: widget.entry.isDirectory
                      ? Icon(
                          expanded
                              ? Icons.keyboard_arrow_down
                              : Icons.keyboard_arrow_right,
                          size: 20,
                        )
                      : null,
                ),
                Icon(
                  widget.entry.isDirectory
                      ? expanded
                            ? Icons.folder_open_rounded
                            : Icons.folder_rounded
                      : _fileIcon(widget.entry.name),
                  size: 20,
                  color: widget.entry.isDirectory
                      ? colors.primary
                      : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    widget.entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontFamily: widget.entry.isDirectory ? null : 'monospace',
                    ),
                  ),
                ),
                if (!widget.entry.isDirectory && widget.entry.size > 0)
                  Text(
                    _formatBytes(widget.entry.size),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (expanded && loading)
          Padding(
            padding: EdgeInsets.only(left: 44 + widget.depth * 14, right: 12),
            child: const LinearProgressIndicator(minHeight: 2),
          ),
        if (expanded)
          for (final child in children ?? const <RemoteFileEntry>[])
            FileTreeNode(
              key: ValueKey(child.path),
              state: widget.state,
              entry: child,
              depth: widget.depth + 1,
            ),
      ],
    );
  }
}

class FileViewerScreen extends StatefulWidget {
  const FileViewerScreen({
    this.state,
    required this.entry,
    this.readContent,
    this.projectDir,
    this.onOpenLink,
    super.key,
  }) : assert(state != null || readContent != null);

  final DeckMobileState? state;
  final RemoteFileEntry entry;
  final Future<RemoteFileContent> Function(String)? readContent;
  final String? projectDir;
  final Future<void> Function(BuildContext, String)? onOpenLink;

  @override
  State<FileViewerScreen> createState() => _FileViewerScreenState();
}

class _FileViewerScreenState extends State<FileViewerScreen> {
  RemoteFileContent? content;
  String error = '';
  String? previewError;
  bool openingPreview = false;
  late final Future<RemoteFileContent> Function(String) reader;
  late final String? projectDir;

  @override
  void initState() {
    super.initState();
    final computer = widget.state?.activeComputer;
    final project = widget.state?.activeProject;
    projectDir = widget.projectDir ?? project?.dir;
    reader =
        widget.readContent ??
        (computer != null && project != null
            ? (path) => computer.client.readFileContent(project.id, path)
            : widget.state!.readFile);
    load();
  }

  Future<void> load() async {
    setState(() {
      error = '';
      content = null;
      previewError = null;
    });
    try {
      final result = await reader(widget.entry.path);
      if (mounted) setState(() => content = result);
      if (mounted &&
          !result.tooLarge &&
          (result.mediaType == 'application/pdf' ||
              result.mediaType == 'text/html' ||
              result.mediaType.startsWith('video/'))) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) openPreview();
        });
      }
    } catch (exception) {
      if (mounted) setState(() => error = exception.toString());
    }
  }

  Future<void> openPreview() async {
    if (openingPreview || content == null) return;
    setState(() {
      openingPreview = true;
      previewError = null;
    });
    try {
      if (content!.mediaType == 'text/html') {
        await NativeContent.previewHtml(widget.entry.name, content!.content);
        return;
      }
      final bytes = base64Decode(content!.contentBase64);
      if (content!.mediaType.startsWith('video/')) {
        await NativeContent.previewVideo(widget.entry.name, bytes);
      } else {
        await NativeContent.previewPdf(widget.entry.name, bytes);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => previewError = error is PlatformException
              ? error.message
              : error.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => openingPreview = false);
    }
  }

  Future<void> openLink(String href) async {
    if (widget.onOpenLink != null) {
      await widget.onOpenLink!(context, href);
      return;
    }
    final link = resolveChatLink(
      href,
      projectDir: projectDir,
      documentPath: widget.entry.path,
    );
    try {
      if (link.kind == ChatLinkKind.web) {
        await NativeContent.openUrl(link.uri!);
      } else if (link.kind == ChatLinkKind.file) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => FileViewerScreen(
              entry: RemoteFileEntry(
                name: link.name,
                path: link.path,
                isDirectory: false,
              ),
              readContent: reader,
              projectDir: projectDir,
            ),
          ),
        );
      } else if (link.kind != ChatLinkKind.anchor) {
        throw StateError(link.reason);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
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
              widget.entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              widget.entry.path,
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
      return _FilesEmpty(
        icon: Icons.error_outline,
        title: 'Could not open file',
        subtitle: error,
        onRetry: load,
      );
    }
    final value = content;
    if (value == null) return const Center(child: CircularProgressIndicator());
    if (value.tooLarge) {
      return _FilesEmpty(
        icon: Icons.data_usage_outlined,
        title: 'File is too large',
        subtitle:
            '${_formatBytes(value.size)} exceeds the remote preview limit.',
      );
    }
    if (value.mediaType == 'text/html') {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.language, size: 64),
              const SizedBox(height: 16),
              Text(widget.entry.name, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              const Text(
                'Open the page with its styles and scripts in the page viewer.',
                textAlign: TextAlign.center,
              ),
              if (previewError != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(previewError!),
                ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: openingPreview ? null : openPreview,
                icon: const Icon(Icons.open_in_full),
                label: Text(openingPreview ? 'Opening…' : 'View page'),
              ),
            ],
          ),
        ),
      );
    }
    final video = value.mediaType.startsWith('video/');
    if (value.mediaType == 'application/pdf' || video) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                video
                    ? Icons.play_circle_outline
                    : Icons.picture_as_pdf_outlined,
                size: 64,
              ),
              const SizedBox(height: 16),
              Text(widget.entry.name, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(
                video
                    ? 'Play, pause, and seek in the video viewer.'
                    : 'Read, zoom, or share this PDF in the document viewer.',
                textAlign: TextAlign.center,
              ),
              if (previewError != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(previewError!),
                ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: openingPreview ? null : openPreview,
                icon: Icon(video ? Icons.play_arrow : Icons.open_in_full),
                label: Text(
                  openingPreview
                      ? 'Opening…'
                      : video
                      ? 'Play video'
                      : 'View PDF',
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (value.mediaType.startsWith('image/') &&
        value.contentBase64.isNotEmpty) {
      try {
        return _RemoteImagePreview(bytes: base64Decode(value.contentBase64));
      } on FormatException {
        return const _FilesEmpty(
          icon: Icons.broken_image_outlined,
          title: 'Could not decode image',
          subtitle: 'The remote preview data is invalid.',
        );
      }
    }
    if (widget.entry.name.toLowerCase().endsWith('.pdf')) {
      return const _FilesEmpty(
        icon: Icons.picture_as_pdf_outlined,
        title: 'PDF preview is unavailable',
        subtitle: 'Update and restart Helmdeck Desktop to enable PDF previews.',
      );
    }
    if (ChatLink(ChatLinkKind.file, path: widget.entry.name).isVideo) {
      return const _FilesEmpty(
        icon: Icons.videocam_outlined,
        title: 'Video preview is unavailable',
        subtitle:
            'Update and restart Helmdeck Desktop to enable video previews.',
      );
    }
    if (value.binary) {
      return _FilesEmpty(
        icon: Icons.insert_drive_file_outlined,
        title: 'Binary file',
        subtitle: '${_formatBytes(value.size)} · text preview is unavailable.',
      );
    }
    final markdown = widget.entry.name.toLowerCase().endsWith('.md');
    return SelectionArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        scrollDirection: Axis.vertical,
        child: markdown
            ? MarkdownBody(
                data: value.content,
                selectable: false,
                onTapLink: (_, href, _) {
                  if (href != null) openLink(href);
                },
              )
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SelectableText(
                  value.content,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontFamily: 'monospace',
                    height: 1.45,
                  ),
                ),
              ),
      ),
    );
  }
}

class _RemoteImagePreview extends StatelessWidget {
  const _RemoteImagePreview({required this.bytes});

  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerLowest,
      child: InteractiveViewer(
        minScale: 0.5,
        maxScale: 8,
        boundaryMargin: const EdgeInsets.all(80),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Image.memory(
              bytes,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
              gaplessPlayback: true,
              errorBuilder: (context, error, stackTrace) => const _FilesEmpty(
                icon: Icons.broken_image_outlined,
                title: 'Could not display image',
                subtitle: 'The image format is damaged or unsupported.',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilesEmpty extends StatelessWidget {
  const _FilesEmpty({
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

IconData _fileIcon(String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.md')) return Icons.article_outlined;
  if (lower.endsWith('.png') ||
      lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg')) {
    return Icons.image_outlined;
  }
  if (lower.endsWith('.json') ||
      lower.endsWith('.yaml') ||
      lower.endsWith('.yml')) {
    return Icons.data_object;
  }
  return Icons.description_outlined;
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
