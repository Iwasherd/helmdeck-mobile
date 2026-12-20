import 'package:markdown/markdown.dart' as md;
import 'package:path/path.dart' as p;

enum ChatLinkKind { web, file, anchor, unsupported }

class ChatLink {
  const ChatLink(this.kind, {this.uri, this.path = '', this.reason = ''});

  final ChatLinkKind kind;
  final Uri? uri;
  final String path;
  final String reason;

  String get name => p.posix.basename(path);
  bool get isPdf => p.posix.extension(path).toLowerCase() == '.pdf';
  bool get isHtml =>
      const {'.html', '.htm'}.contains(p.posix.extension(path).toLowerCase());
  bool get isMarkdown => const {
    '.md',
    '.markdown',
  }.contains(p.posix.extension(path).toLowerCase());
  bool get isVideo => const {
    '.mp4',
    '.m4v',
    '.mov',
  }.contains(p.posix.extension(path).toLowerCase());
  bool get isImage => const {
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.webp',
    '.bmp',
  }.contains(p.posix.extension(path).toLowerCase());
}

ChatLink resolveChatLink(
  String href, {
  String? projectDir,
  String? documentPath,
}) {
  final text = href.trim();
  if (text.startsWith('#')) return const ChatLink(ChatLinkKind.anchor);
  // A bare filename:line looks like a URI scheme to Uri.parse.
  final bareFileLine = RegExp(
    r'^([^/?#:\s]+\.[^/?#:\s]+):\d+(?::\d+)?(?:#.*)?$',
  ).firstMatch(text);
  final uri = Uri.tryParse(bareFileLine?.group(1) ?? text);
  if (uri == null || text.isEmpty) {
    return const ChatLink(ChatLinkKind.unsupported, reason: 'Invalid link.');
  }
  final scheme = uri.scheme.toLowerCase();
  if (const {'http', 'https', 'mailto', 'tel'}.contains(scheme)) {
    if ((scheme == 'http' || scheme == 'https') && uri.host.isEmpty) {
      return const ChatLink(
        ChatLinkKind.unsupported,
        reason: 'Invalid web address.',
      );
    }
    return ChatLink(ChatLinkKind.web, uri: uri);
  }
  if (scheme.isNotEmpty && scheme != 'file') {
    return const ChatLink(
      ChatLinkKind.unsupported,
      reason: 'This link type cannot be opened.',
    );
  }
  if (scheme == 'file' && uri.host.isNotEmpty && uri.host != 'localhost') {
    return const ChatLink(
      ChatLinkKind.unsupported,
      reason: 'This file is on a different computer.',
    );
  }
  if (projectDir == null || projectDir.isEmpty) {
    return const ChatLink(
      ChatLinkKind.unsupported,
      reason: 'Select the computer and project that contain this file.',
    );
  }
  try {
    // URI.path keeps escapes intact. Decode exactly once, before normalization.
    var path = Uri.decodeComponent(uri.path);
    path = path.replaceFirst(RegExp(r':\d+(?::\d+)?$'), '');
    final root = p.posix.normalize(projectDir);
    final base = documentPath == null
        ? root
        : p.posix.dirname(p.posix.join(root, documentPath));
    final absolute = p.posix.normalize(
      p.posix.isAbsolute(path) ? path : p.posix.join(base, path),
    );
    if (!p.posix.isWithin(root, absolute)) {
      return const ChatLink(
        ChatLinkKind.unsupported,
        reason:
            'This file is outside the selected project. Ask the agent to save it in the project and send a link.',
      );
    }
    return ChatLink(
      ChatLinkKind.file,
      path: p.posix.relative(absolute, from: root),
    );
  } on FormatException {
    return const ChatLink(
      ChatLinkKind.unsupported,
      reason: 'Invalid file link.',
    );
  }
}

List<md.Node> parseChatMarkdown(String text) => md.Document(
  extensionSet: md.ExtensionSet.gitHubWeb,
  encodeHtml: false,
).parseLines(text.split('\n'));

class ChatFileReference {
  const ChatFileReference({
    required this.href,
    required this.label,
    required this.link,
  });
  final String href;
  final String label;
  final ChatLink link;
}

List<ChatFileReference> chatFileReferences(
  String text,
  String projectDir, {
  List attachments = const [],
}) {
  final found = <String, ChatFileReference>{};
  void add(String href, String label) {
    final link = resolveChatLink(href, projectDir: projectDir);
    if (link.kind == ChatLinkKind.file &&
        (link.isPdf ||
            link.isImage ||
            link.isVideo ||
            link.isHtml ||
            link.isMarkdown)) {
      found.putIfAbsent(
        link.path,
        () => ChatFileReference(
          href: href,
          label: label.isEmpty ? link.name : label,
          link: link,
        ),
      );
    }
  }

  void walk(md.Node node) {
    if (node is! md.Element) return;
    if (node.tag == 'a') add(node.attributes['href'] ?? '', node.textContent);
    // Markdown images already render as tappable thumbnails.
    for (final child in node.children ?? <md.Node>[]) {
      walk(child);
    }
  }

  for (final node in parseChatMarkdown(text)) {
    walk(node);
  }
  for (final attachment in attachments.whereType<Map>()) {
    add(
      attachment['path']?.toString() ?? '',
      attachment['name']?.toString() ?? '',
    );
  }
  return found.values.toList();
}

String chatPlainText(String markdown) {
  String render(md.Node node) {
    if (node is md.Text) return node.text;
    if (node is! md.Element) return node.textContent;
    if (node.tag == 'ol') {
      var number = int.tryParse(node.attributes['start'] ?? '1') ?? 1;
      return '${(node.children ?? <md.Node>[]).whereType<md.Element>().map((item) {
        final text = (item.children ?? <md.Node>[]).map(render).join().trim();
        return '${number++}. $text\n';
      }).join()}\n';
    }
    final text = (node.children ?? <md.Node>[]).map(render).join();
    return switch (node.tag) {
      'img' => node.attributes['alt'] ?? '',
      'a' =>
        node.attributes['href'] == null || node.attributes['href'] == text
            ? text
            : '$text (${node.attributes['href']})',
      'br' => '\n',
      'li' => '• $text\n',
      'td' || 'th' => '$text\t',
      'p' ||
      'pre' ||
      'h1' ||
      'h2' ||
      'h3' ||
      'h4' ||
      'h5' ||
      'h6' ||
      'blockquote' ||
      'ul' ||
      'ol' => '$text\n\n',
      'tr' => '$text\n',
      _ => text,
    };
  }

  return parseChatMarkdown(markdown).map(render).join().trim();
}
