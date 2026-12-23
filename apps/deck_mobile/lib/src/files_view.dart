import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

typedef RemoteFileDownload =
    Future<void> Function(
      String path,
      File target, {
      RemoteDownloadProgress? onProgress,
      bool Function()? isCancelled,
    });

class FileViewerScreen extends StatefulWidget {
  const FileViewerScreen({
    this.state,
    required this.entry,
    this.readContent,
    this.download,
    this.projectDir,
    this.onOpenLink,
    super.key,
  }) : assert(state != null || (readContent != null && download != null));

  final DeckMobileState? state;
  final RemoteFileEntry entry;
  final Future<RemoteFileContent> Function(String)? readContent;
  final RemoteFileDownload? download;
  final String? projectDir;
  final Future<void> Function(BuildContext, String)? onOpenLink;

  @override
  State<FileViewerScreen> createState() => _FileViewerScreenState();
}

const _downloadPrefix = 'helmdeck-file-';
bool _removedOldDownloads = false;

class _FileViewerScreenState extends State<FileViewerScreen> {
  RemoteFileContent? content;
  File? downloaded;
  int received = 0;
  int total = 0;
  String error = '';
  String? previewError;
  bool openingPreview = false;
  late final Future<RemoteFileContent> Function(String) reader;
  late final RemoteFileDownload downloader;
  late final String? projectDir;

  ChatLink get _file => ChatLink(ChatLinkKind.file, path: widget.entry.path);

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
    downloader =
        widget.download ??
        (path, target, {onProgress, isCancelled}) {
          if (computer == null || project == null) {
            throw StateError('Computer is offline');
          }
          return computer.client.downloadFile(
            project.id,
            path,
            target,
            onProgress: onProgress,
            isCancelled: isCancelled,
          );
        };
    load();
  }

  @override
  void dispose() {
    _deleteDownload();
    super.dispose();
  }

  void _deleteDownload() {
    final file = downloaded;
    downloaded = null;
    if (file != null) file.parent.deleteSync(recursive: true);
  }

  Future<void> load() async {
    _deleteDownload();
    setState(() {
      error = '';
      content = null;
      previewError = null;
      received = 0;
      total = 0;
    });
    try {
      if (!_file.isPdf && !_file.isVideo && !_file.isHtml) {
        final result = await reader(widget.entry.path);
        if (!mounted) return;
        if (!result.tooLarge) {
          setState(() => content = result);
          return;
        }
      }
      await _download();
      if (mounted) await openPreview();
    } on RemoteDownloadCancelled {
      // The user closed this screen.
    } catch (exception) {
      if (mounted) setState(() => error = _loadError(exception));
    }
  }

  String _loadError(Object exception) {
    final text = exception.toString().replaceFirst('Bad state: ', '');
    return text.startsWith('Unsupported remote method')
        ? 'Update and restart Helmdeck Desktop to open this file.'
        : text;
  }

  /// Large files go to disk in parts, never through memory as one message.
  Future<void> _download() async {
    if (!_removedOldDownloads) {
      // Files stay behind when iOS ends the app while a viewer is open.
      _removedOldDownloads = true;
      for (final old in Directory.systemTemp.listSync()) {
        if (old.path.split('/').last.startsWith(_downloadPrefix)) {
          old.deleteSync(recursive: true);
        }
      }
    }
    final directory = Directory.systemTemp.createTempSync(_downloadPrefix);
    // The iOS viewer picks the format by extension, and it knows .txt for
    // every kind of source text and log.
    final known = _file.isPdf || _file.isVideo || _file.isHtml || _file.isImage;
    final target = File(
      '${directory.path}/${_file.name}${known ? '' : '.txt'}',
    );
    NativeContent.keepAwake(true).ignore();
    try {
      await downloader(
        widget.entry.path,
        target,
        onProgress: (bytes, size) {
          if (!mounted) return;
          setState(() {
            received = bytes;
            total = size;
          });
        },
        isCancelled: () => !mounted,
      );
      if (!mounted) throw const RemoteDownloadCancelled();
      setState(() => downloaded = target);
    } catch (_) {
      directory.deleteSync(recursive: true);
      rethrow;
    } finally {
      NativeContent.keepAwake(false).ignore();
    }
  }

  Future<void> openPreview() async {
    final file = downloaded;
    if (openingPreview || file == null) return;
    setState(() {
      openingPreview = true;
      previewError = null;
    });
    try {
      await NativeContent.previewFile(file.path);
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
              download: downloader,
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

  Widget _progressBody(BuildContext context) {
    if (total == 0) return const Center(child: CircularProgressIndicator());
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(value: received / total),
            const SizedBox(height: 14),
            Text('${_formatBytes(received)} of ${_formatBytes(total)}'),
          ],
        ),
      ),
    );
  }

  Widget _downloadedBody() {
    final (icon, action) = _file.isVideo
        ? (Icons.play_circle_outline, 'Play video')
        : _file.isPdf
        ? (Icons.picture_as_pdf_outlined, 'View PDF')
        : _file.isHtml
        ? (Icons.language, 'View page')
        : (Icons.insert_drive_file_outlined, 'View file');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64),
            const SizedBox(height: 16),
            Text(widget.entry.name, textAlign: TextAlign.center),
            if (previewError != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(previewError!, textAlign: TextAlign.center),
              ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: openingPreview ? null : openPreview,
              icon: Icon(_file.isVideo ? Icons.play_arrow : Icons.open_in_full),
              label: Text(openingPreview ? 'Opening…' : action),
            ),
          ],
        ),
      ),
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
    if (downloaded != null) return _downloadedBody();
    final value = content;
    if (value == null) return _progressBody(context);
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
