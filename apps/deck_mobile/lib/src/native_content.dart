import 'package:flutter/services.dart';

class NativeContent {
  static const channel = MethodChannel('deck_mobile/content');

  static Future<void> openUrl(Uri uri) async {
    await channel.invokeMethod<void>('openUrl', {'url': uri.toString()});
  }

  static Future<Uint8List> renderMermaid(
    String source, {
    required bool dark,
  }) async {
    final bytes = await channel.invokeMethod<Uint8List>('renderMermaid', {
      'source': source,
      'dark': dark,
    });
    if (bytes == null || bytes.isEmpty) {
      throw const FormatException('The diagram renderer returned no image.');
    }
    return bytes;
  }

  /// Renders a widget page to a PNG snapshot `width` points wide.
  static Future<Uint8List> renderWidget(
    String html, {
    required bool dark,
    double width = 380,
  }) async {
    final bytes = await channel.invokeMethod<Uint8List>('renderWidget', {
      'html': html,
      'dark': dark,
      'width': width,
    });
    if (bytes == null || bytes.isEmpty) {
      throw const FormatException('The widget renderer returned no image.');
    }
    return bytes;
  }

  /// Opens a downloaded file in the iOS viewer. The caller owns the file.
  static Future<void> previewFile(String path) async {
    await channel.invokeMethod<void>('previewFile', {'path': path});
  }

  /// Keeps the screen on, because iOS stops downloads when it locks.
  static Future<void> keepAwake(bool enabled) async {
    await channel.invokeMethod<void>('keepAwake', {'enabled': enabled});
  }

  static Future<void> previewHtml(String name, String html) async {
    if (html.trim().isEmpty) {
      throw const FormatException('This page is empty.');
    }
    await channel.invokeMethod<void>('previewHtml', {
      'name': name,
      'html': html,
    });
  }
}
