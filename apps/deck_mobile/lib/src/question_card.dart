import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef QuestionAnswerCallback =
    Future<bool> Function(
      RemoteQuestionRequest question,
      Map<String, String> answers,
    );

class RemoteQuestionCard extends StatefulWidget {
  const RemoteQuestionCard({
    required this.request,
    required this.onAnswer,
    super.key,
  });

  final RemoteQuestionRequest request;
  final QuestionAnswerCallback onAnswer;

  @override
  State<RemoteQuestionCard> createState() => _RemoteQuestionCardState();
}

class _RemoteQuestionCardState extends State<RemoteQuestionCard> {
  late List<Set<String>> selections;
  late List<TextEditingController> customAnswers;
  bool submitting = false;

  @override
  void initState() {
    super.initState();
    _resetAnswers();
  }

  @override
  void didUpdateWidget(covariant RemoteQuestionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request.requestId != widget.request.requestId) {
      _disposeControllers();
      _resetAnswers();
    }
  }

  void _resetAnswers() {
    selections = List.generate(
      widget.request.questions.length,
      (_) => <String>{},
    );
    customAnswers = List.generate(
      widget.request.questions.length,
      (_) => TextEditingController(),
    );
  }

  void _disposeControllers() {
    for (final controller in customAnswers) {
      controller.dispose();
    }
  }

  @override
  void dispose() {
    _disposeControllers();
    super.dispose();
  }

  bool get canSubmit {
    for (var index = 0; index < widget.request.questions.length; index += 1) {
      if (selections[index].isEmpty &&
          customAnswers[index].text.trim().isEmpty) {
        return false;
      }
    }
    return widget.request.questions.isNotEmpty && !submitting;
  }

  void _choose(int questionIndex, RemoteQuestionOption option) {
    final question = widget.request.questions[questionIndex];
    HapticFeedback.selectionClick();
    setState(() {
      final selected = selections[questionIndex];
      if (question.multiSelect) {
        if (!selected.remove(option.label)) selected.add(option.label);
      } else {
        selected
          ..clear()
          ..add(option.label);
      }
    });
  }

  Future<void> _submit() async {
    if (!canSubmit) return;
    final answers = <String, String>{};
    for (var index = 0; index < widget.request.questions.length; index += 1) {
      final question = widget.request.questions[index];
      final custom = customAnswers[index].text.trim();
      final selected = selections[index].toList();
      answers[question.question] = question.multiSelect
          ? [...selected, if (custom.isNotEmpty) custom].join(', ')
          : custom.isNotEmpty
          ? custom
          : selected.firstOrNull ?? '';
    }
    setState(() => submitting = true);
    try {
      final accepted = await widget.onAnswer(widget.request, answers);
      if (!accepted && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This question was already answered')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: dark ? const Color(0xff1c1c1e) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.22 : 0.07),
            blurRadius: 18,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(CupertinoIcons.question_circle_fill, color: colors.primary),
              const SizedBox(width: 8),
              Text(
                '${widget.request.engineLabel} is asking',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ],
          ),
          const SizedBox(height: 14),
          for (
            var index = 0;
            index < widget.request.questions.length;
            index += 1
          )
            _QuestionSection(
              question: widget.request.questions[index],
              selected: selections[index],
              customController: customAnswers[index],
              onChoose: (option) => _choose(index, option),
              onCustomChanged: (_) => setState(() {}),
            ),
          SizedBox(
            width: double.infinity,
            child: CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(vertical: 11),
              borderRadius: BorderRadius.circular(12),
              onPressed: canSubmit ? _submit : null,
              child: submitting
                  ? const CupertinoActivityIndicator(color: Colors.white)
                  : const Text('Answer'),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuestionSection extends StatelessWidget {
  const _QuestionSection({
    required this.question,
    required this.selected,
    required this.customController,
    required this.onChoose,
    required this.onCustomChanged,
  });

  final RemoteQuestionPrompt question;
  final Set<String> selected;
  final TextEditingController customController;
  final ValueChanged<RemoteQuestionOption> onChoose;
  final ValueChanged<String> onCustomChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            question.question,
            style: Theme.of(
              context,
            ).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 9),
          for (final option in question.options)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: GestureDetector(
                onTap: () => onChoose(option),
                behavior: HitTestBehavior.opaque,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: selected.contains(option.label)
                        ? colors.primary.withValues(alpha: 0.13)
                        : dark
                        ? const Color(0xff2c2c2e)
                        : const Color(0xfff2f2f7),
                    borderRadius: BorderRadius.circular(12),
                    border: selected.contains(option.label)
                        ? Border.all(color: colors.primary, width: 1.2)
                        : null,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        selected.contains(option.label)
                            ? question.multiSelect
                                  ? CupertinoIcons.checkmark_square_fill
                                  : CupertinoIcons.largecircle_fill_circle
                            : question.multiSelect
                            ? CupertinoIcons.square
                            : CupertinoIcons.circle,
                        size: 20,
                        color: selected.contains(option.label)
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(option.label),
                            if (option.description.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                option.description,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          TextField(
            controller: customController,
            onChanged: onCustomChanged,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
              hintText: 'Other…',
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 11,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
