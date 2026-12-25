import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'deck_dictation.dart';

class DictationLocaleOption {
  const DictationLocaleOption({required this.id, required this.name});

  final String id;
  final String name;
}

class DictationLanguageChoice {
  const DictationLanguageChoice(this.localeId);

  final String? localeId;
}

Future<DictationLanguageChoice?> showDictationLanguagePicker(
  BuildContext context, {
  required List<DictationLocaleOption> locales,
  required String? selectedLocaleId,
  DictationLocaleOption? systemLocale,
  Widget? header,
}) {
  return showModalBottomSheet<DictationLanguageChoice>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _DictationLanguageSheet(
      locales: locales,
      selectedLocaleId: selectedLocaleId,
      systemLocale: systemLocale,
      header: header,
    ),
  );
}

class _DictationLanguageSheet extends StatefulWidget {
  const _DictationLanguageSheet({
    required this.locales,
    required this.selectedLocaleId,
    required this.systemLocale,
    this.header,
  });

  final List<DictationLocaleOption> locales;
  final String? selectedLocaleId;
  final DictationLocaleOption? systemLocale;
  final Widget? header;

  @override
  State<_DictationLanguageSheet> createState() =>
      _DictationLanguageSheetState();
}

class _DictationLanguageSheetState extends State<_DictationLanguageSheet> {
  String query = '';

  List<DictationLocaleOption> get filteredLocales {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return widget.locales;
    return widget.locales
        .where(
          (locale) =>
              locale.name.toLowerCase().contains(clean) ||
              locale.id.toLowerCase().contains(clean),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final rows = filteredLocales;
    return FractionallySizedBox(
      heightFactor: 0.78,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Dictation Language',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
          if (widget.header != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: widget.header,
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: CupertinoSearchTextField(
              placeholder: 'Search languages',
              onChanged: (value) => setState(() => query = value),
            ),
          ),
          Expanded(
            child: ListView.builder(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
              itemCount: rows.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  final detail = widget.systemLocale == null
                      ? 'Detect the language of each phrase'
                      : 'System · ${widget.systemLocale!.name}';
                  return _LanguageRow(
                    title: 'Automatic',
                    detail: detail,
                    selected: widget.selectedLocaleId == null,
                    onTap: () => Navigator.pop(
                      context,
                      const DictationLanguageChoice(null),
                    ),
                  );
                }
                final locale = rows[index - 1];
                return _LanguageRow(
                  title: locale.name,
                  detail: locale.id,
                  selected: locale.id == widget.selectedLocaleId,
                  onTap: () => Navigator.pop(
                    context,
                    DictationLanguageChoice(locale.id),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Row(
              children: [
                Icon(
                  CupertinoIcons.mic_fill,
                  size: 15,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'The selected language is used for the next recording.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LanguageRow extends StatelessWidget {
  const _LanguageRow({
    required this.title,
    required this.detail,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      minTileHeight: 54,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: Text(title),
      subtitle: Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: selected
          ? Icon(CupertinoIcons.checkmark, color: colors.primary, size: 20)
          : const SizedBox(width: 20),
      onTap: onTap,
    );
  }
}

/// Shows whether the computer's Whisper service runs and lets the user start or stop it.
class WhisperServiceControl extends StatefulWidget {
  const WhisperServiceControl({required this.rpc, super.key});

  final DeckRpc rpc;

  @override
  State<WhisperServiceControl> createState() => _WhisperServiceControlState();
}

class _WhisperServiceControlState extends State<WhisperServiceControl> {
  Map<String, Object?>? status;
  String? error;
  bool busy = false;
  Timer? poll;

  bool get running => status?['running'] == true;
  bool get starting => status?['starting'] == true;

  /// Whisper is not used in this mode, so there is nothing to start.
  bool get openAi => status?['engine'] == 'openai';

  @override
  void initState() {
    super.initState();
    unawaited(refresh());
  }

  @override
  void dispose() {
    poll?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final next = await widget.rpc('stt.status');
      if (!mounted) return;
      setState(() {
        status = next;
        error = null;
      });
      if (next['starting'] == true) {
        poll ??= Timer.periodic(const Duration(seconds: 2), (_) => refresh());
      } else {
        poll?.cancel();
        poll = null;
      }
    } catch (err) {
      if (mounted) setState(() => error = err.toString());
    }
  }

  Future<void> toggle() async {
    setState(() => busy = true);
    try {
      final next = await widget.rpc(running ? 'stt.stop' : 'stt.start');
      if (mounted) setState(() => status = next);
      await refresh();
    } catch (err) {
      if (mounted) setState(() => error = err.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String get detail {
    if (error != null) return error!;
    final current = status;
    if (current == null) return 'Checking…';
    if (openAi) return 'The computer sends speech to OpenAI';
    if (current['local'] == false) {
      return 'The computer uses a remote Whisper service';
    }
    if (starting) return 'Starting…';
    if (!running) return 'Stopped · GPU memory is free · dictation starts it';
    final stopAt = DateTime.tryParse(current['idleStopAt'] as String? ?? '');
    final minutes = (current['idleMinutes'] as num?)?.toInt() ?? 30;
    if (stopAt == null) return 'Running · stops after $minutes min without use';
    final local = stopAt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return 'Running · stops at $hh:$mm if unused';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final canToggle =
        !busy && !starting && status != null && status?['local'] != false;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.waveform,
            size: 20,
            color: running ? colors.primary : colors.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  openAi
                      ? 'OpenAI · ChatGPT subscription'
                      : 'Whisper on computer',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (busy || starting)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: CupertinoActivityIndicator(),
            )
          else if (!openAi)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              onPressed: canToggle ? toggle : null,
              child: Text(running ? 'Stop' : 'Start'),
            ),
        ],
      ),
    );
  }
}
