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

  static Future<void> previewPdf(String name, Uint8List bytes) async {
    if (bytes.length > 8 * 1024 * 1024) {
      throw const FormatException('PDF exceeds the 8 MB preview limit.');
    }
    if (bytes.length < 5 || String.fromCharCodes(bytes.take(5)) != '%PDF-') {
      throw const FormatException('This file is not a valid PDF.');
    }
    await channel.invokeMethod<void>('previewPdf', {
      'name': name,
      'bytes': bytes,
    });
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

  static Future<void> previewVideo(String name, Uint8List bytes) async {
    if (bytes.isEmpty) {
      throw const FormatException('This video file is empty.');
    }
    if (bytes.length > 8 * 1024 * 1024) {
      throw const FormatException('Video exceeds the 8 MB preview limit.');
    }
    await channel.invokeMethod<void>('previewVideo', {
      'name': name,
      'bytes': bytes,
    });
  }
}
