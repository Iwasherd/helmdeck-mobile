import 'package:deck_mobile/src/chat_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const root = '/Users/me/project';
  test('opens full URLs without losing query parameters or fragments', () {
    const href = 'https://example.test/report?a=1&b=two#page=3';
    final link = resolveChatLink(href, projectDir: root);
    expect(link.kind, ChatLinkKind.web);
    expect(link.uri.toString(), href);
    expect(resolveChatLink('mailto:me@example.test').kind, ChatLinkKind.web);
  });

  test('normalizes project-relative, absolute, encoded and file:// links', () {
    for (final href in [
      'reports/My%20Report.pdf',
      '/Users/me/project/reports/My%20Report.pdf',
      'file:///Users/me/project/reports/My%20Report.pdf',
      './reports/../reports/My%20Report.pdf#page=2',
    ]) {
      final link = resolveChatLink(href, projectDir: root);
      expect(link.kind, ChatLinkKind.file, reason: href);
      expect(link.path, 'reports/My Report.pdf');
      expect(link.isPdf, isTrue);
    }
    expect(
      resolveChatLink(
        '/Users/me/project/src/app.dart:42:3',
        projectDir: root,
      ).path,
      'src/app.dart',
    );
    expect(resolveChatLink('README.md:12', projectDir: root).path, 'README.md');
    expect(
      resolveChatLink(
        '../image.png',
        projectDir: root,
        documentPath: 'docs/readme.md',
      ).path,
      'image.png',
    );
  });

  test('blocks path escapes and executable or foreign file schemes', () {
    for (final href in [
      '../secret.pdf',
      '%2e%2e/secret.pdf',
      '/Users/me/project-other/a.pdf',
      'file:///etc/passwd',
      'file://other-host/a.pdf',
      'javascript:alert(1)',
      'data:text/html,test',
    ]) {
      expect(
        resolveChatLink(href, projectDir: root).kind,
        ChatLinkKind.unsupported,
        reason: href,
      );
    }
    expect(resolveChatLink('report.pdf').kind, ChatLinkKind.unsupported);
    expect(resolveChatLink('#heading').kind, ChatLinkKind.anchor);
  });

  test('finds actual PDF/image attachments once, excluding code examples', () {
    const text =
        '[Report](docs/a.pdf) [Report again](./docs/a.pdf) [Image](images/a.png)\n'
        '![Inline](images/b.png)\n```md\n[not an attachment](fake.pdf)\n```';
    final files = chatFileReferences(
      text,
      root,
      attachments: [
        {'path': 'docs/a.pdf', 'name': 'a.pdf'},
      ],
    );
    expect(files.map((file) => file.link.path), ['docs/a.pdf', 'images/a.png']);
  });

  test('copies readable text, lists and code without Markdown formatting', () {
    final text = chatPlainText(
      '# Title\n\n**Bold** and [link](https://example.test)\n\n- one\n- two\n\n```sh\necho hello\n```',
    );
    expect(text, contains('Title'));
    expect(text, contains('Bold and link'));
    expect(text, contains('https://example.test'));
    expect(text, contains('• one'));
    expect(text, contains('echo hello'));
    expect(text, isNot(contains('```')));
    expect(text, isNot(contains('**')));
    expect(
      chatPlainText('Use `a < b && c > d` and **A & B**'),
      'Use a < b && c > d and A & B',
    );
    expect(
      chatPlainText('1. first\n2. second'),
      contains('1. first\n2. second'),
    );
  });

  test(
    'recognizes movie links and attachments without relaxing project scope',
    () {
      final files = chatFileReferences(
        '[Exercise](output/snatch_front_nude_phone.mp4) [Again](./output/snatch_front_nude_phone.mp4)\n'
        '[Movie](output/Movie.MOV) [Other format](output/clip.m4v)\n'
        '[Outside](../outside.mp4) [Unrelated](output/movie.mp4.txt)\n'
        '```md\n[Example](not-real.mp4)\n```',
        root,
        attachments: [
          {'path': 'output/clip.m4v', 'name': 'clip.m4v'},
        ],
      );
      expect(files.map((file) => file.link.path), [
        'output/snatch_front_nude_phone.mp4',
        'output/Movie.MOV',
        'output/clip.m4v',
      ]);
      expect(files.every((file) => file.link.isVideo), isTrue);
    },
  );

  test('lists HTML pages and Markdown documents as attachment cards', () {
    final files = chatFileReferences(
      '[Preview](chats-preview.html) [Old page](output/page.HTM)\n'
      '[Notes](docs/notes.md) [Spec](docs/spec.markdown) [Source](src/app.ts)\n'
      '```md\n[Example](fake.html)\n```',
      root,
    );
    expect(files.map((file) => file.link.path), [
      'chats-preview.html',
      'output/page.HTM',
      'docs/notes.md',
      'docs/spec.markdown',
    ]);
    expect(files.take(2).every((file) => file.link.isHtml), isTrue);
    expect(files.skip(2).every((file) => file.link.isMarkdown), isTrue);
  });
}
