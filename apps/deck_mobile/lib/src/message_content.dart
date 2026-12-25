import 'dart:convert';
import 'dart:io';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import 'app_state.dart';
import 'chat_links.dart';
import 'files_view.dart';
import 'chat_widget_card.dart';
import 'mermaid_diagram.dart';
import 'native_content.dart';

// Keep file reads tied to the computer/project that produced the message, even
// if the user changes projects while a preview is loading.
class ChatFileSource {
  ChatFileSource({required this.computer, required this.project});
  final RemoteComputerSession computer;
  final RemoteProject project;
  final _cache = <String, Future<RemoteFileContent>>{};

  Future<RemoteFileContent> readFresh(String path) => read(path, refresh: true);

  Future<RemoteFileContent> read(String path, {bool refresh = false}) {
    final cached = _cache[path];
    if (cached != null && (!refresh || !computer.connected)) return cached;
    if (!computer.connected || computer.removed) {
      return Future.error(
        StateError('The computer is offline. Reconnect to open this file.'),
      );
    }
    if (_cache.length >= 12) _cache.remove(_cache.keys.first);
    final request = computer.client.readFileContent(project.id, path);
    _cache[path] = request;
    // Failed reads must remain retryable after reconnecting.
    return request.then(
      (value) {
        return value;
      },
      onError: (Object error, StackTrace stack) {
        if (identical(_cache[path], request)) _cache.remove(path);
        Error.throwWithStackTrace(error, stack);
      },
    );
  }

  Future<void> download(
    String path,
    File target, {
    RemoteTransferProgress? onProgress,
    bool Function()? isCancelled,
  }) => computer.client.downloadFile(
    project.id,
    path,
    target,
    onProgress: onProgress,
    isCancelled: isCancelled,
  );
}

Future<void> openChatLink(
  BuildContext context,
  String href, {
  ChatFileSource? source,
  String? documentPath,
}) async {
  final link = resolveChatLink(
    href,
    projectDir: source?.project.dir,
    documentPath: documentPath,
  );
  try {
    switch (link.kind) {
      case ChatLinkKind.web:
        await NativeContent.openUrl(link.uri!);
      case ChatLinkKind.file:
        if (source == null) {
          throw StateError('Select a connected project to open this file.');
        }
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => FileViewerScreen(
              entry: RemoteFileEntry(
                name: link.name,
                path: link.path,
                isDirectory: false,
              ),
              readContent: link.isImage ? source.read : source.readFresh,
              download: source.download,
              projectDir: source.project.dir,
              onOpenLink: (fileContext, href) => openChatLink(
                fileContext,
                href,
                source: source,
                documentPath: link.path,
              ),
            ),
          ),
        );
      case ChatLinkKind.anchor:
        // In-document headings don't refer to a file on the phone.
        return;
      case ChatLinkKind.unsupported:
        throw StateError(link.reason);
    }
  } catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(contentError(error))));
  }
}

String contentError(Object error) => switch (error) {
  PlatformException() => error.message ?? 'Could not open this content.',
  MissingPluginException() =>
    'This preview requires an updated Helmdeck Mobile app on iPhone.',
  _ =>
    error
        .toString()
        .replaceFirst('Bad state: ', '')
        .replaceFirst('FormatException: ', ''),
};

class ChatMarkdown extends StatelessWidget {
  const ChatMarkdown({
    required this.data,
    this.source,
    this.styleSheet,
    super.key,
  });
  final String data;
  final ChatFileSource? source;
  final MarkdownStyleSheet? styleSheet;

  @override
  Widget build(BuildContext context) => SelectionArea(
    child: MarkdownBody(
      data: data,
      selectable: false,
      softLineBreak: true,
      extensionSet: md.ExtensionSet.gitHubWeb,
      styleSheet: styleSheet,
      onTapLink: (_, href, _) {
        if (href != null) openChatLink(context, href, source: source);
      },
      imageBuilder: (uri, title, alt) => ChatImage(
        href: uri.toString(),
        label: alt ?? title ?? 'Image',
        source: source,
      ),
      builders: {'pre': _CodeBuilder()},
    ),
  );
}

class ChatFileCard extends StatelessWidget {
  const ChatFileCard({required this.file, required this.source, super.key});
  final ChatFileReference file;
  final ChatFileSource source;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openChatLink(context, file.href, source: source),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(
                file.link.isPdf
                    ? Icons.picture_as_pdf_outlined
                    : file.link.isVideo
                    ? Icons.play_circle_outline
                    : file.link.isHtml
                    ? Icons.language
                    : file.link.isMarkdown
                    ? Icons.article_outlined
                    : Icons.image_outlined,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      file.link.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.open_in_full, size: 18),
            ],
          ),
        ),
      ),
    ),
  );
}

class ChatImage extends StatefulWidget {
  const ChatImage({
    required this.href,
    required this.label,
    this.source,
    super.key,
  });
  final String href;
  final String label;
  final ChatFileSource? source;
  @override
  State<ChatImage> createState() => _ChatImageState();
}

class _ChatImageState extends State<ChatImage> {
  Future<RemoteFileContent>? _content;
  late ChatLink _link;

  void _load() {
    _link = resolveChatLink(
      widget.href,
      projectDir: widget.source?.project.dir,
    );
    _content = _link.kind == ChatLinkKind.file
        ? widget.source?.read(_link.path)
        : null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ChatImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.href != widget.href || oldWidget.source != widget.source) {
      _load();
    }
  }

  Widget _failure(String reason) => OutlinedButton.icon(
    onPressed: () => openChatLink(context, widget.href, source: widget.source),
    icon: const Icon(Icons.image_outlined),
    label: Text(
      '${widget.label}\n$reason',
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    ),
  );

  @override
  Widget build(BuildContext context) {
    Widget image;
    if (_content != null) {
      image = FutureBuilder<RemoteFileContent>(
        future: _content,
        builder: (context, snapshot) {
          if (snapshot.hasError) return _failure(contentError(snapshot.error!));
          if (!snapshot.hasData) {
            return const SizedBox(
              height: 100,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final value = snapshot.data!;
          if (value.tooLarge ||
              value.contentBase64.isEmpty ||
              !value.mediaType.startsWith('image/')) {
            return _failure('Image preview is unavailable.');
          }
          try {
            return Image.memory(
              base64Decode(value.contentBase64),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => _failure('Could not display image.'),
            );
          } on FormatException {
            return _failure('Could not decode image.');
          }
        },
      );
    } else if (_link.kind == ChatLinkKind.web &&
        const {'http', 'https'}.contains(_link.uri?.scheme)) {
      image = Image.network(
        _link.uri.toString(),
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => _failure('Could not load image.'),
      );
    } else {
      return _failure(_link.reason);
    }
    return Semantics(
      label: 'Open image: ${widget.label}',
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => openChatLink(context, widget.href, source: widget.source),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: 80,
            minWidth: 120,
            maxHeight: 280,
            maxWidth: 600,
          ),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(10)),
          child: image,
        ),
      ),
    );
  }
}

Future<void> copyChatText(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)),
    );
  }
}

/// Tasks that the agent put on the board; the Tasks tab holds the live state.
class _TaskBlock extends StatelessWidget {
  const _TaskBlock({required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    var tasks = const <RemoteTask>[];
    try {
      final value = jsonDecode(source);
      final rows = value is Map ? value['tasks'] : value;
      if (rows is List) {
        tasks = RemoteTaskBoard.fromJson({
          'tasks': rows,
        }).tasks.where((task) => task.label.isNotEmpty).toList();
      }
    } on FormatException {
      // The answer is not complete yet.
    }
    if (tasks.isEmpty) {
      return Text('Updating tasks…', style: theme.textTheme.bodySmall);
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'On the task board',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          for (final task in tasks)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text.rich(
                TextSpan(
                  children: [
                    if (task.key.isNotEmpty)
                      TextSpan(
                        text: '${task.key}  ',
                        style: TextStyle(
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    TextSpan(text: task.title),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
        ],
      ),
    );
  }
}

class _CodeBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    if (element.tag != 'pre') return null;
    final text = element.textContent;
    final code = element.children?.whereType<md.Element>().firstOrNull;
    final classes = code?.attributes['class']?.split(' ') ?? const <String>[];
    if (classes.contains('language-widget')) {
      return ChatWidgetCard(
        source: text,
        onCopy: () => copyChatText(context, text),
      );
    }
    if (classes.contains('language-tasks')) {
      return _TaskBlock(source: text);
    }
    if (classes.contains('language-mermaid')) {
      return MermaidDiagram(
        source: text,
        onCopy: () => copyChatText(context, text),
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              tooltip: 'Copy code',
              visualDensity: VisualDensity.compact,
              onPressed: () => copyChatText(context, text),
              icon: const Icon(Icons.copy, size: 17),
            ),
          ),
          // A text for a person, not code: it wraps and uses the normal font.
          if (classes.contains('language-message'))
            Text(
              text.trim(),
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(height: 1.5),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  height: 1.5,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
