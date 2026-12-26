import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'agent_engine_picker.dart';
import 'app_state.dart';
import 'usage_view.dart';

/// Percent of the window that blocks the agent first; null without data.
int? tightestLimit(UsageMap limits, String engine) {
  final all = usageLimitWindows(limits, engine: engine);
  // Extra Codex quotas belong to single models and do not stop the agent.
  final general = all.where((row) => row['limitId'] == 'codex').toList();
  final used = (general.isEmpty ? all : general)
      .where((row) => row['utilization'] != null)
      .map((row) => usageNumber(row['utilization']).round());
  return used.isEmpty ? null : used.reduce(max);
}

String limitResetLabel(Object? value, DateTime now) {
  final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (date == null || !date.isAfter(now)) return '';
  final left = date.difference(now);
  if (left.inDays > 0) return 'resets in ${left.inDays}d ${left.inHours % 24}h';
  if (left.inHours > 0) {
    return 'resets in ${left.inHours}h ${left.inMinutes % 60}m';
  }
  return 'resets in ${max(1, left.inMinutes)}m';
}

Color _limitColor(ColorScheme colors, num percent) => percent >= 90
    ? colors.error
    : percent >= 70
    ? (colors.brightness == Brightness.dark
          ? const Color(0xffe3b365)
          : const Color(0xffb7791f))
    : colors.tertiary;

class LimitRing extends StatelessWidget {
  const LimitRing({
    required this.percent,
    required this.size,
    this.suffix = '',
    super.key,
  });

  final int? percent;
  final double size;
  final String suffix;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final value = percent;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: (value ?? 0).clamp(0, 100) / 100),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
      builder: (_, progress, child) => CustomPaint(
        size: Size.square(size),
        painter: _RingPainter(
          progress: progress,
          color: _limitColor(colors, value ?? 0),
          track: colors.surfaceContainerHighest,
        ),
        child: child,
      ),
      child: SizedBox.square(
        dimension: size,
        child: Center(
          child: Text(
            value == null ? '–' : '$value$suffix',
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontSize: size * (suffix.isEmpty && value != 100 ? 0.32 : 0.25),
              height: 1,
              letterSpacing: 0,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: value == null ? colors.onSurfaceVariant : colors.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.color,
    required this.track,
  });

  final double progress;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width * 0.095;
    final rect = Offset.zero & size;
    final arc = rect.deflate(width / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width
      ..color = track;
    canvas.drawArc(arc, 0, 2 * pi, false, paint);
    if (progress > 0) {
      canvas.drawArc(
        arc,
        -pi / 2,
        2 * pi * progress,
        false,
        paint..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.color != color || old.track != track;
}

/// The limit of the current provider in the header.
class LimitsButton extends StatefulWidget {
  const LimitsButton({required this.state, super.key});

  final DeckMobileState state;

  @override
  State<LimitsButton> createState() => _LimitsButtonState();
}

class _LimitsButtonState extends State<LimitsButton> {
  Timer? timer;
  String loadedFor = '';

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(minutes: 1), (_) => refresh());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    if (!mounted || !widget.state.computerConnected) return;
    try {
      await widget.state.usageLimits();
    } catch (_) {
      // The ring keeps its last value; the sheet shows the error.
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final computer = state.activeComputer;
    final project = state.activeProject;
    if (computer == null || project == null) return const SizedBox.shrink();
    final source = '${computer.id}:${computer.connected}';
    if (source != loadedFor) {
      loadedFor = source;
      WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
    }
    final engine = projectEngine(project);
    final percent = tightestLimit(computer.limits, engine);
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: percent == null
          ? 'Limits'
          : '${agentEngineLabel(engine)} limit, $percent percent used',
      child: CupertinoButton(
        key: const ValueKey('limits-button'),
        padding: EdgeInsets.zero,
        minimumSize: const Size(48, 44),
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => LimitsSheet(state: state),
        ),
        child: LimitRing(percent: percent, size: 34),
      ),
    );
  }
}

class LimitsSheet extends StatefulWidget {
  const LimitsSheet({required this.state, super.key});

  final DeckMobileState state;

  @override
  State<LimitsSheet> createState() => _LimitsSheetState();
}

class _LimitsSheetState extends State<LimitsSheet> {
  String error = '';

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    try {
      await widget.state.usageLimits(force: true);
      if (mounted) setState(() => error = '');
    } catch (exception) {
      if (!mounted) return;
      setState(
        () => error = exception.toString().replaceFirst('Bad state: ', ''),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.state,
    builder: (context, _) {
      final theme = Theme.of(context);
      final muted = theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      );
      final limits = widget.state.activeComputer?.limits ?? const {};
      final project = widget.state.activeProject;
      final current = project == null ? '' : projectEngine(project);
      // Grok is there only with a sign-in; Google AI has no data at all.
      final providers = [
        for (final engine in ['claude', 'codex', 'grok'])
          if (engine != 'grok' ||
              usageLimitWindows(limits, engine: engine).isNotEmpty)
            engine,
      ];
      if (providers.remove(current)) providers.insert(0, current);
      final notice = error.isNotEmpty ? error : usageLimitNotice(limits);
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Text('Limits', style: theme.textTheme.titleLarge),
              ),
              if (limits.isEmpty && error.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(36),
                  child: CupertinoActivityIndicator(),
                ),
              if (limits.isNotEmpty)
                for (final engine in providers)
                  _ProviderLimits(
                    engine: engine,
                    current: engine == current,
                    windows: usageLimitWindows(limits, engine: engine),
                  ),
              if (limits.isNotEmpty &&
                  current.isNotEmpty &&
                  !providers.contains(current))
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                  child: Text(
                    '${agentEngineLabel(current)} does not report its limits.',
                    style: muted,
                  ),
                ),
              if (notice.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                  child: Text(notice, style: muted),
                ),
              const SizedBox(height: 4),
              FilledButton.tonal(
                onPressed: () => Navigator.of(context).push(
                  CupertinoPageRoute<void>(
                    builder: (_) => UsageScreen(state: widget.state),
                  ),
                ),
                child: const Text('Token history'),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _ProviderLimits extends StatelessWidget {
  const _ProviderLimits({
    required this.engine,
    required this.current,
    required this.windows,
  });

  final String engine;
  final bool current;
  final List<UsageMap> windows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final prefix = engine == 'claude'
        ? 'Claude '
        : '${agentEngineLabel(engine)} ';
    final now = DateTime.now();
    final known = windows.where((row) => row['utilization'] != null).toList();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  agentEngineLabel(engine),
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (current) Text('This project', style: muted),
            ],
          ),
          const SizedBox(height: 14),
          if (known.isEmpty)
            Text('No data yet', style: muted)
          else
            LayoutBuilder(
              builder: (_, constraints) => Wrap(
                runSpacing: 16,
                children: [
                  for (final window in known)
                    SizedBox(
                      width: constraints.maxWidth / 2,
                      child: Row(
                        children: [
                          LimitRing(
                            percent: usageNumber(window['utilization']).round(),
                            size: 62,
                            suffix: '%',
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${window['label'] ?? ''}'.replaceFirst(
                                    prefix,
                                    '',
                                  ),
                                  style: theme.textTheme.titleSmall,
                                ),
                                Text(
                                  limitResetLabel(window['resetsAt'], now),
                                  style: muted,
                                ),
                              ],
                            ),
                          ),
                        ],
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
