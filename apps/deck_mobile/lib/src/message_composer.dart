import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mime/mime.dart';

import 'app_state.dart';
import 'deck_dictation.dart';
import 'dictation_language_picker.dart';
import 'outbox_store.dart';

class MessageComposer extends StatefulWidget {
  const MessageComposer({
    required this.state,
    this.dictation,
    this.picker,
    this.task,
    super.key,
  });

  final DeckMobileState state;

  /// Messages go to this board task instead of the project chat.
  final RemoteTask? task;
  final DictationEngine? dictation;
  final ImagePicker? picker;

  @override
  State<MessageComposer> createState() => _MessageComposerState();
}

class _MessageComposerState extends State<MessageComposer> {
  static const maxAttachments = 6;

  final text = TextEditingController();
  final focusNode = FocusNode();
  late final picker = widget.picker ?? ImagePicker();
  late final DictationEngine dictation;
  final List<AttachmentDraft> attachments = [];
  final LayerLink attachmentMenuLink = LayerLink();
  OverlayEntry? attachmentMenu;
  bool sending = false;
  bool voicePressed = false;
  bool voiceListening = false;
  int voiceSession = 0;
  String dictationBase = '';

  @override
  void initState() {
    super.initState();
    dictation = widget.dictation ?? DeckWhisperDictation(widget.state.deckRpc);
  }

  @override
  void dispose() {
    attachmentMenu?.remove();
    unawaited(dictation.cancel());
    text.dispose();
    focusNode.dispose();
    super.dispose();
  }

  void showAttachmentMenu() {
    if (attachmentMenu != null) {
      closeAttachmentMenu();
      return;
    }
    HapticFeedback.selectionClick();
    attachmentMenu = OverlayEntry(
      builder: (context) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: closeAttachmentMenu,
              child: const SizedBox.expand(),
            ),
          ),
          CompositedTransformFollower(
            link: attachmentMenuLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.topLeft,
            followerAnchor: Alignment.bottomLeft,
            offset: const Offset(0, -8),
            child: _AttachmentPopover(
              onCamera: () {
                closeAttachmentMenu();
                takePhoto();
              },
              onVideo: () {
                closeAttachmentMenu();
                recordVideo();
              },
              onPhotos: () {
                closeAttachmentMenu();
                choosePhotos();
              },
              onFiles: () {
                closeAttachmentMenu();
                chooseFiles();
              },
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(attachmentMenu!);
  }

  void closeAttachmentMenu() {
    attachmentMenu?.remove();
    attachmentMenu = null;
  }

  Future<void> takePhoto() async {
    final image = await picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 90,
      maxWidth: 2400,
      requestFullMetadata: false,
    );
    if (image == null) return;
    await addPath(image.path, image.name, deleteSourceAfterCopy: true);
  }

  Future<void> recordVideo() async {
    try {
      final video = await picker.pickVideo(
        source: ImageSource.camera,
        // Without a value iOS stops the recording after 10 minutes.
        maxDuration: const Duration(hours: 12),
      );
      if (video == null) return;
      await addPath(video.path, video.name, deleteSourceAfterCopy: true);
    } on PlatformException catch (error) {
      if (mounted) showError(error.message ?? 'Could not open the camera');
    }
  }

  Future<void> choosePhotos() async {
    final media = await picker.pickMultipleMedia(
      imageQuality: 90,
      maxWidth: 2400,
      requestFullMetadata: false,
    );
    for (final item in media) {
      if (attachments.length >= maxAttachments) break;
      await addPath(item.path, item.name, deleteSourceAfterCopy: true);
    }
  }

  Future<void> chooseFiles() async {
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      type: FileType.any,
    );
    if (result == null) return;
    for (final file in result.files) {
      if (attachments.length >= maxAttachments) break;
      final path = file.path;
      if (path == null) continue;
      // iOS gives the app its own copy of each picked file.
      await addPath(path, file.name, deleteSourceAfterCopy: true);
    }
  }

  Future<void> addPath(
    String path,
    String name, {
    bool deleteSourceAfterCopy = false,
  }) async {
    if (attachments.length >= maxAttachments) {
      showError('You can attach up to $maxAttachments items');
      return;
    }
    final file = File(path);
    final size = await file.length();
    final header = await file
        .openRead(0, size.clamp(0, 32).toInt())
        .fold<List<int>>([], (bytes, chunk) => bytes..addAll(chunk));
    attachments.add(
      AttachmentDraft(
        name: name,
        mediaType:
            lookupMimeType(name, headerBytes: header) ??
            'application/octet-stream',
        size: size,
        sourcePath: path,
        deleteSourceAfterCopy: deleteSourceAfterCopy,
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> send() async {
    if (sending ||
        widget.state.activeEngineSwitching ||
        (!voicePressed && text.text.trim().isEmpty && attachments.isEmpty)) {
      return;
    }
    setState(() => sending = true);
    try {
      if (voicePressed) await finishDictationBeforeSend();
      if (text.text.trim().isEmpty && attachments.isEmpty) return;
      await widget.state.enqueueMessage(
        text.text,
        List.of(attachments),
        taskId: widget.task?.id ?? '',
      );
      HapticFeedback.lightImpact();
      text.clear();
      attachments.clear();
      // The answer matters now, so give it the whole screen.
      focusNode.unfocus();
    } catch (error) {
      showError(error.toString());
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> startDictation() async {
    if (voicePressed || sending) return;
    final session = ++voiceSession;
    dictationBase = text.text.trimRight();
    setState(() => voicePressed = true);
    try {
      await dictation.start(
        language: whisperLanguageFor(widget.state.dictationLocaleId),
        onUpdate: (spoken, status) {
          if (!mounted || session != voiceSession) return;
          showDictationText(spoken);
          setState(() => voiceListening = voicePressed && status == 'ready');
        },
        onError: (message) {
          if (mounted && session == voiceSession) showError(message);
        },
      );
      if (!voicePressed || session != voiceSession) return;
      HapticFeedback.mediumImpact();
    } catch (error) {
      await dictation.cancel();
      if (mounted) showError(error.toString().replaceFirst('Bad state: ', ''));
      if (mounted && session == voiceSession) {
        setState(() {
          voicePressed = false;
          voiceListening = false;
        });
      }
    }
  }

  void showDictationText(String spoken) {
    final combined = [
      if (dictationBase.isNotEmpty) dictationBase,
      if (spoken.isNotEmpty) spoken,
    ].join(' ');
    if (combined == text.text) return;
    text.value = TextEditingValue(
      text: combined,
      selection: TextSelection.collapsed(offset: combined.length),
    );
  }

  Future<void> stopDictation() async {
    if (!voicePressed) return;
    HapticFeedback.lightImpact();
    await finishDictationBeforeSend();
  }

  /// Stops recording and waits until Helmdeck returns the last phrases.
  Future<void> finishDictationBeforeSend() async {
    if (!voicePressed) return;
    final session = voiceSession;
    setState(() {
      voicePressed = false;
      voiceListening = false;
    });
    try {
      final spoken = await dictation.stop();
      if (mounted && session == voiceSession) showDictationText(spoken);
    } catch (error) {
      if (mounted) showError(error.toString());
    } finally {
      voiceSession += 1;
    }
  }

  Future<void> chooseDictationLanguage() async {
    try {
      final choice = await showDictationLanguagePicker(
        context,
        locales: [
          for (final (id, name) in whisperLanguages)
            DictationLocaleOption(id: id, name: name),
        ],
        selectedLocaleId: widget.state.dictationLocaleId == null
            ? null
            : whisperLanguageFor(widget.state.dictationLocaleId),
        header: WhisperServiceControl(rpc: widget.state.deckRpc),
      );
      if (choice == null) return;
      await widget.state.setDictationLocale(choice.localeId);
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) showError(error.toString().replaceFirst('Bad state: ', ''));
    }
  }

  String get dictationLanguageBadge {
    final language = whisperLanguageFor(widget.state.dictationLocaleId);
    return language.isEmpty ? 'AUTO' : language.toUpperCase();
  }

  void showError(String message) {
    if (!mounted) return;
    final colors = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          duration: const Duration(seconds: 3),
          backgroundColor: colors.inverseSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          content: Text(
            message,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: colors.onInverseSurface),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final queue = widget.state.activeOutbox;
    // The buttons belong to the text field: they must not hide the keyboard.
    return TextFieldTapRegion(
      child: Container(
        color: colors.surface.withValues(alpha: 0.96),
        child: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (queue.isNotEmpty) _OutboxStrip(state: widget.state),
              if (attachments.isNotEmpty)
                SizedBox(
                  height: 64,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    scrollDirection: Axis.horizontal,
                    itemCount: attachments.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final attachment = attachments[index];
                      return _AttachmentChip(
                        attachment: attachment,
                        onRemove: () =>
                            setState(() => attachments.removeAt(index)),
                      );
                    },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 50),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(25),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      CompositedTransformTarget(
                        link: attachmentMenuLink,
                        child: CupertinoButton(
                          padding: const EdgeInsets.only(left: 5, right: 1),
                          minimumSize: const Size(45, 48),
                          onPressed: showAttachmentMenu,
                          child: Icon(
                            CupertinoIcons.plus,
                            size: 25,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Expanded(
                        child: TextField(
                          controller: text,
                          focusNode: focusNode,
                          minLines: 1,
                          maxLines: 7,
                          style: Theme.of(
                            context,
                          ).textTheme.bodyLarge?.copyWith(fontSize: 17),
                          textCapitalization: TextCapitalization.sentences,
                          keyboardType: TextInputType.multiline,
                          decoration: InputDecoration(
                            hintText: widget.state.activeEngineSwitching
                                ? 'Switching agent…'
                                : widget.state.activeAgentState.busy
                                ? 'Message will be queued'
                                : widget.task == null
                                ? 'Message'
                                : 'Message about ${widget.task!.label}',
                            filled: false,
                            isDense: true,
                            contentPadding: const EdgeInsets.fromLTRB(
                              2,
                              13,
                              3,
                              12,
                            ),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                          ),
                        ),
                      ),
                      _DictationButton(
                        label: dictationLanguageBadge,
                        pressed: voicePressed,
                        listening: voiceListening,
                        enabled:
                            !sending && !widget.state.activeEngineSwitching,
                        onStart: startDictation,
                        onStop: stopDictation,
                        onChooseLanguage: chooseDictationLanguage,
                      ),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: text,
                        builder: (context, value, _) {
                          final hasContent =
                              value.text.trim().isNotEmpty ||
                              attachments.isNotEmpty;
                          return AnimatedSwitcher(
                            duration: const Duration(milliseconds: 160),
                            switchInCurve: Curves.easeOutBack,
                            switchOutCurve: Curves.easeIn,
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: ScaleTransition(
                                    scale: animation,
                                    child: child,
                                  ),
                                ),
                            child: hasContent || voicePressed || sending
                                ? Padding(
                                    key: const ValueKey('send'),
                                    padding: const EdgeInsets.fromLTRB(
                                      0,
                                      7,
                                      7,
                                      7,
                                    ),
                                    child: CupertinoButton(
                                      key: const ValueKey('send-message'),
                                      padding: EdgeInsets.zero,
                                      minimumSize: const Size(36, 36),
                                      onPressed:
                                          !sending &&
                                              !widget
                                                  .state
                                                  .activeEngineSwitching
                                          ? send
                                          : null,
                                      child: Container(
                                        width: 36,
                                        height: 36,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: colors.primary,
                                        ),
                                        alignment: Alignment.center,
                                        child: sending
                                            ? CupertinoActivityIndicator(
                                                radius: 9,
                                                color: colors.onPrimary,
                                              )
                                            : Icon(
                                                CupertinoIcons.arrow_up,
                                                size: 21,
                                                color: colors.onPrimary,
                                              ),
                                      ),
                                    ),
                                  )
                                : const SizedBox(
                                    key: ValueKey('no-send'),
                                    width: 4,
                                  ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DictationButton extends StatefulWidget {
  const _DictationButton({
    required this.label,
    required this.pressed,
    required this.listening,
    required this.enabled,
    required this.onStart,
    required this.onStop,
    required this.onChooseLanguage,
  });

  final String label;
  final bool pressed;
  final bool listening;
  final bool enabled;
  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback onChooseLanguage;

  @override
  State<_DictationButton> createState() => _DictationButtonState();
}

class _DictationButtonState extends State<_DictationButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController wave;

  @override
  void initState() {
    super.initState();
    wave = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 920),
    );
    if (widget.pressed) wave.repeat();
  }

  @override
  void didUpdateWidget(covariant _DictationButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pressed == oldWidget.pressed) return;
    if (widget.pressed) {
      wave.repeat();
    } else {
      wave
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final active = widget.pressed;
    return Semantics(
      button: true,
      enabled: widget.enabled || active,
      label: active
          ? 'Stop dictation'
          : 'Dictation ${widget.label}: tap to start, long press to choose language',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: active
            ? widget.onStop
            : widget.enabled
            ? widget.onStart
            : null,
        onLongPress: !active && widget.enabled
            ? () {
                HapticFeedback.selectionClick();
                widget.onChooseLanguage();
              }
            : null,
        child: SizedBox(
          width: 44,
          height: 48,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            switchInCurve: Curves.easeOutBack,
            switchOutCurve: Curves.easeIn,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(scale: animation, child: child),
            ),
            child: active
                ? CustomPaint(
                    key: const ValueKey('voice-wave'),
                    painter: _VoiceWavePainter(
                      animation: wave,
                      listening: widget.listening,
                      color: colors.error,
                    ),
                    child: const SizedBox.expand(),
                  )
                : Icon(
                    key: const ValueKey('voice-idle'),
                    CupertinoIcons.mic_fill,
                    size: 21,
                    color: colors.onSurfaceVariant,
                  ),
          ),
        ),
      ),
    );
  }
}

class _VoiceWavePainter extends CustomPainter {
  _VoiceWavePainter({
    required this.animation,
    required this.listening,
    required this.color,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final bool listening;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final phase = animation.value * math.pi * 2;
    final pulse = (math.sin(phase) + 1) / 2;
    final ringPaint = Paint()
      ..color = color.withValues(alpha: 0.12 + pulse * 0.08)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 17 + pulse * 3, ringPaint);

    final buttonPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 16, buttonPaint);

    final barPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    const barWidth = 2.5;
    const gap = 2.5;
    const bars = 4;
    final totalWidth = bars * barWidth + (bars - 1) * gap;
    final startX = center.dx - totalWidth / 2;
    final energy = listening ? 1.0 : 0.48;
    for (var index = 0; index < bars; index += 1) {
      final movement = (math.sin(phase * 1.45 + index * 1.35) + 1) / 2;
      final height = 5 + movement * 9 * energy;
      final left = startX + index * (barWidth + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, center.dy - height / 2, barWidth, height),
        const Radius.circular(barWidth),
      );
      canvas.drawRRect(rect, barPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _VoiceWavePainter oldDelegate) {
    return oldDelegate.listening != listening || oldDelegate.color != color;
  }
}

class _OutboxStrip extends StatelessWidget {
  const _OutboxStrip({required this.state});

  final DeckMobileState state;

  @override
  Widget build(BuildContext context) {
    final queue = state.activeOutbox;
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 5, 8, 4),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.42),
      ),
      child: Row(
        children: [
          Icon(CupertinoIcons.clock, size: 16, color: colors.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${queue.length} queued · ${_queueStatus(queue.first)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
          if (queue.first.status == OutboxStatus.failed)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(36, 32),
              onPressed: () => state.retryMessage(queue.first.id),
              child: const Icon(CupertinoIcons.refresh, size: 18),
            ),
          if (queue.first.status != OutboxStatus.sending)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(36, 32),
              onPressed: () {
                HapticFeedback.mediumImpact();
                state.forceSend(queue.first.id);
              },
              child: const Icon(CupertinoIcons.bolt_fill, size: 18),
            ),
          if (state.uploadProgress.containsKey(queue.first.id) ||
              queue.first.status == OutboxStatus.failed)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(36, 32),
              onPressed: () => state.discardMessage(queue.first.id),
              child: const Icon(
                CupertinoIcons.xmark,
                size: 18,
                semanticLabel: 'Discard message',
              ),
            ),
        ],
      ),
    );
  }

  String _queueStatus(QueuedMessage message) {
    return switch (message.status) {
      OutboxStatus.queued => 'waiting for agent',
      OutboxStatus.sending => switch (state.uploadProgress[message.id]) {
        null => 'sending',
        final sent => 'uploading ${(sent * 100).floor()}%',
      },
      OutboxStatus.failed => message.error.isEmpty ? 'failed' : message.error,
    };
  }
}

class _AttachmentPopover extends StatefulWidget {
  const _AttachmentPopover({
    required this.onCamera,
    required this.onVideo,
    required this.onPhotos,
    required this.onFiles,
  });

  final VoidCallback onCamera;
  final VoidCallback onVideo;
  final VoidCallback onPhotos;
  final VoidCallback onFiles;

  @override
  State<_AttachmentPopover> createState() => _AttachmentPopoverState();
}

class _AttachmentPopoverState extends State<_AttachmentPopover>
    with SingleTickerProviderStateMixin {
  late final AnimationController controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  )..forward();
  late final Animation<double> animation = CurvedAnimation(
    parent: controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.92, end: 1).animate(animation),
        alignment: Alignment.bottomLeft,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              width: 286,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Theme.of(
                  context,
                ).colorScheme.surfaceContainerHigh.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(26),
                border: Border.all(
                  color: dark
                      ? Colors.white.withValues(alpha: 0.1)
                      : Colors.black.withValues(alpha: 0.08),
                  width: 0.6,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x40000000),
                    blurRadius: 28,
                    offset: Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _AttachmentMenuItem(
                    icon: CupertinoIcons.camera,
                    label: 'Camera',
                    onPressed: widget.onCamera,
                  ),
                  _AttachmentMenuItem(
                    icon: CupertinoIcons.videocam,
                    label: 'Video',
                    onPressed: widget.onVideo,
                  ),
                  _AttachmentMenuItem(
                    icon: CupertinoIcons.photo_on_rectangle,
                    label: 'Photos',
                    onPressed: widget.onPhotos,
                  ),
                  _AttachmentMenuItem(
                    icon: CupertinoIcons.paperclip,
                    label: 'Files',
                    onPressed: widget.onFiles,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AttachmentMenuItem extends StatelessWidget {
  const _AttachmentMenuItem({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(0, 66),
      onPressed: onPressed,
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.surfaceContainerHighest,
            ),
            child: Icon(icon, size: 25, color: colors.onSurface),
          ),
          const SizedBox(width: 16),
          Text(
            label,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: colors.onSurface,
              fontSize: 20,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

class _AttachmentChip extends StatelessWidget {
  const _AttachmentChip({required this.attachment, required this.onRemove});

  final AttachmentDraft attachment;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(maxWidth: 190),
      padding: const EdgeInsets.fromLTRB(10, 5, 4, 5),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            attachment.mediaType.startsWith('image/')
                ? CupertinoIcons.photo
                : attachment.mediaType.startsWith('video/')
                ? CupertinoIcons.videocam
                : CupertinoIcons.doc,
            size: 16,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              attachment.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
          CupertinoButton(
            padding: const EdgeInsets.all(3),
            minimumSize: const Size(24, 24),
            onPressed: onRemove,
            child: Icon(
              CupertinoIcons.xmark_circle_fill,
              size: 17,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
