import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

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
    ),
  );
}

class _DictationLanguageSheet extends StatefulWidget {
  const _DictationLanguageSheet({
    required this.locales,
    required this.selectedLocaleId,
    required this.systemLocale,
  });

  final List<DictationLocaleOption> locales;
  final String? selectedLocaleId;
  final DictationLocaleOption? systemLocale;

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
                    'Your computer sends the speech to OpenAI. '
                    'The language is used for the next recording.',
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
