import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_state.dart';

typedef UsageMap = Map<String, Object?>;

UsageMap usageMap(Object? value) =>
    value is Map ? value.cast<String, Object?>() : <String, Object?>{};

List<UsageMap> usageRows(Object? value) => (value as List? ?? const [])
    .whereType<Map>()
    .map((row) => row.cast<String, Object?>())
    .toList();

num usageNumber(Object? value) =>
    value is num ? value : num.tryParse(value?.toString() ?? '') ?? 0;

int usageTotalTokens(Map<String, Object?> row) => [
  'input_tokens',
  'output_tokens',
  'cache_read_tokens',
  'cache_creation_tokens',
].fold<int>(0, (total, key) => total + usageNumber(row[key]).round());

int usageEstimatedToolInputTokens(Map<String, Object?> row) {
  if (row['estimated_input_tokens'] != null) {
    return usageNumber(row['estimated_input_tokens']).round();
  }
  return (usageNumber(row['result_chars']) / 4).ceil();
}

class UsageCacheStats {
  const UsageCacheStats({
    required this.available,
    required this.rate,
    required this.readTokens,
    required this.measuredCalls,
    required this.missingCalls,
  });

  final bool available;
  final int? rate;
  final num readTokens;
  final int measuredCalls;
  final int missingCalls;

  bool get warming => available && measuredCalls > 0 && measuredCalls < 2;
}

UsageCacheStats usageCacheStats(Map<String, Object?> row) {
  final hasAvailability = row.containsKey('cache_metrics_calls');
  final measuredCalls = usageNumber(row['cache_metrics_calls']).round();
  final missingCalls = usageNumber(row['cache_metrics_missing_calls']).round();
  final cached = usageNumber(
    row['cache_measured_read_tokens'] ?? row['cache_read_tokens'],
  ).toDouble();
  final fresh =
      usageNumber(
        row['cache_measured_input_tokens'] ?? row['input_tokens'],
      ).toDouble() +
      usageNumber(
        row['cache_measured_creation_tokens'] ?? row['cache_creation_tokens'],
      ).toDouble();
  final total = cached + fresh;
  final available = hasAvailability ? measuredCalls > 0 : total > 0;
  return UsageCacheStats(
    available: available,
    rate: available && total > 0 ? (cached / total * 100).round() : null,
    readTokens: cached,
    measuredCalls: measuredCalls,
    missingCalls: missingCalls,
  );
}

int usageCacheRate(Map<String, Object?> row) => usageCacheStats(row).rate ?? 0;

String usageCacheDiagnosis(Map<String, Object?> row) {
  final cache = usageCacheStats(row);
  if (!cache.available) {
    return 'Cache reuse data is unavailable for this provider or range.';
  }
  if (cache.warming) {
    return 'Cache is warming up; more measured requests are needed.';
  }
  if ((cache.rate ?? 0) < 50) {
    return 'Low cache reuse is rebuilding more context.';
  }
  return 'Cache reuse is healthy. Reused context is cheaper, but every model call still rereads it and consumes limits.';
}

String usageLimitNotice(Map<String, Object?> status) {
  final hasProviders = status['claude'] is Map || status['codex'] is Map;
  final providers = hasProviders
      ? <(String, UsageMap)>[
          ('Claude', usageMap(status['claude'])),
          ('Codex', usageMap(status['codex'])),
        ]
      : <(String, UsageMap)>[('Claude', status)];
  final notices = <String>[];
  for (final (name, provider) in providers) {
    if (provider.isEmpty) continue;
    final error = usageMap(provider['error']);
    if (provider['stale'] != true && error.isEmpty) continue;
    final code = usageNumber(error['status']).round();
    final reason = code == 429
        ? '$name rate-limited limit refreshes.'
        : '$name live limits are temporarily unavailable.';
    final fetched = usageNumber(provider['fetchedAt']).round();
    final sample = fetched > 0
        ? 'Showing the saved sample from ${_when(fetched)}.'
        : 'No saved sample is available.';
    final retryAt = usageNumber(error['retryAt']).round();
    final retry = retryAt > 0 ? ' Auto-retry after ${_clock(retryAt)}.' : '';
    notices.add('$reason $sample$retry');
  }
  return notices.join(' ');
}

List<UsageMap> usageLimitWindows(
  Map<String, Object?> status, {
  String engine = '',
}) {
  final rows = <UsageMap>[];
  final claude = status['claude'] is Map ? usageMap(status['claude']) : status;
  if (engine.isEmpty || engine == 'claude') {
    rows.add(<String, Object?>{
      'id': 'claude:five-hour',
      'provider': 'claude',
      'label': 'Claude 5-hour',
      ...usageMap(claude['fiveHour']),
    });
    rows.add(<String, Object?>{
      'id': 'claude:seven-day',
      'provider': 'claude',
      'label': 'Claude 7-day',
      ...usageMap(claude['sevenDay']),
    });
  }
  if (engine.isEmpty || engine == 'codex') {
    final codex = usageMap(status['codex']);
    for (final window in usageRows(codex['windows'])) {
      rows.add(<String, Object?>{
        'provider': 'codex',
        'planType': codex['planType'],
        ...window,
      });
    }
  }
  return rows;
}

String usageShortWindow(Object? value) {
  final minutes = usageNumber(value).round();
  if (minutes > 0 && minutes % 1440 == 0) return '${minutes ~/ 1440}d';
  if (minutes > 0 && minutes % 60 == 0) return '${minutes ~/ 60}h';
  return minutes > 0 ? '${minutes}m' : 'limit';
}

String usageCacheSubtitle(Map<String, Object?> row) {
  final cache = usageCacheStats(row);
  if (!cache.available) return 'Provider cache split unavailable';
  final suffix = cache.missingCalls > 0
      ? ' · ${cache.missingCalls} calls unmeasured'
      : cache.warming
      ? ' · warming up'
      : '';
  return '${formatUsageTokens(cache.readTokens)} cached input$suffix';
}

String formatUsageTokens(Object? value) {
  final amount = usageNumber(value).toDouble();
  if (amount >= 1000000) {
    return '${(amount / 1000000).toStringAsFixed(amount >= 10000000 ? 0 : 1)}m';
  }
  if (amount >= 1000) {
    return '${(amount / 1000).toStringAsFixed(amount >= 100000 ? 0 : 1)}k';
  }
  return amount.round().toString();
}

class UsageButton extends StatefulWidget {
  const UsageButton({required this.state, super.key});

  final DeckMobileState state;

  @override
  State<UsageButton> createState() => _UsageButtonState();
}

class _UsageButtonState extends State<UsageButton> {
  Timer? _timer;
  UsageMap? _limits;
  String? _computerId;
  bool _connected = false;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _refresh());
  }

  void _syncComputer() {
    final next = widget.state.activeComputer?.id;
    final connected = widget.state.computerConnected;
    if (_computerId == next && _connected == connected) return;
    _computerId = next;
    _connected = connected;
    _limits = null;
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _refresh();
    });
  }

  Future<void> _refresh() async {
    if (!mounted || !widget.state.computerConnected) return;
    final expectedComputer = widget.state.activeComputer?.id;
    try {
      final limits = await widget.state.usageLimits();
      if (!mounted || expectedComputer != widget.state.activeComputer?.id) {
        return;
      }
      setState(() => _limits = limits);
    } catch (_) {
      // The full screen shows actionable RPC errors. Keep the header quiet.
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncComputer();
    if (widget.state.activeComputer == null) return const SizedBox.shrink();
    final engine = widget.state.activeProject?.engine ?? 'claude';
    // The desktop reads subscription limits of Claude and Codex only.
    if (engine != 'claude' && engine != 'codex') return const SizedBox.shrink();
    final allWindows = _limits == null
        ? <UsageMap>[]
        : usageLimitWindows(_limits!, engine: engine);
    final windows = engine == 'codex'
        ? (() {
            final general = allWindows
                .where((row) => row['limitId'] == 'codex')
                .toList();
            return general.isNotEmpty ? general : allWindows;
          })()
        : allWindows;
    final hot = windows.any(
      (window) => usageNumber(window['utilization']) >= 80,
    );
    final firstUtilization = windows.isNotEmpty
        ? usageNumber(windows.first['utilization']).round()
        : 0;
    final secondUtilization = windows.length > 1
        ? usageNumber(windows[1]['utilization']).round()
        : 0;
    final hasLimits = _limits != null;
    final colors = Theme.of(context).colorScheme;

    return CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      onPressed: widget.state.computerConnected
          ? () => Navigator.of(context).push(
              CupertinoPageRoute<void>(
                builder: (_) => UsageScreen(state: widget.state),
              ),
            )
          : null,
      child: Container(
        constraints: const BoxConstraints(minWidth: 52),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
        decoration: BoxDecoration(
          color: hot
              ? colors.errorContainer
              : colors.surfaceContainerHighest.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(10),
        ),
        child: hasLimits
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    engine == 'codex' ? 'Codex' : '5h $firstUtilization%',
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.05,
                      fontWeight: FontWeight.w700,
                      color: hot ? colors.onErrorContainer : colors.onSurface,
                    ),
                  ),
                  Text(
                    engine == 'codex'
                        ? windows
                              .take(2)
                              .map(
                                (window) =>
                                    '${usageShortWindow(window['windowDurationMins'])} ${usageNumber(window['utilization']).round()}%',
                              )
                              .join(' · ')
                        : '7d $secondUtilization%',
                    style: TextStyle(
                      fontSize: 9,
                      height: 1.15,
                      color: hot
                          ? colors.onErrorContainer
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ],
              )
            : Icon(
                CupertinoIcons.chart_bar_alt_fill,
                size: 20,
                color: widget.state.computerConnected
                    ? colors.primary
                    : colors.onSurfaceVariant,
              ),
      ),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

class UsageScreen extends StatefulWidget {
  const UsageScreen({required this.state, super.key});

  final DeckMobileState state;

  @override
  State<UsageScreen> createState() => _UsageScreenState();
}

class _UsageScreenState extends State<UsageScreen> {
  static const _pageSize = 50;

  UsageMap _dashboard = <String, Object?>{};
  UsageMap _limits = <String, Object?>{};
  UsageMap? _details;
  String _range = '7';
  String _projectId = '';
  String _engine = '';
  String _selectedTurnId = '';
  String _error = '';
  String _limitNotice = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh({bool forceLimits = false, bool append = false}) async {
    if (_loading && append) return;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final history = usageRows(_dashboard['history']);
      if (append) {
        final next = await widget.state.usageDashboard(
          range: _range,
          projectId: _projectId,
          engine: _engine,
          limit: _pageSize,
          offset: history.length,
        );
        if (!mounted) return;
        setState(() {
          _dashboard = <String, Object?>{
            ...next,
            'history': [...history, ...usageRows(next['history'])],
          };
        });
      } else {
        final dashboard = await widget.state.usageDashboard(
          range: _range,
          projectId: _projectId,
          engine: _engine,
          limit: _pageSize,
        );
        UsageMap? limits;
        var limitNotice = '';
        try {
          limits = await widget.state.usageLimits(force: forceLimits);
          limitNotice = usageLimitNotice(limits);
        } catch (error) {
          limitNotice =
              'Live limits are temporarily unavailable. Token history is still current.';
        }
        if (!mounted) return;
        setState(() {
          _dashboard = dashboard;
          if (limits != null) _limits = limits;
          _limitNotice = limitNotice;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error
            .toString()
            .replaceFirst('Bad state: ', '')
            .replaceFirst('StateError: ', '');
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _selectTurn(String turnId) async {
    if (_selectedTurnId == turnId) {
      setState(() {
        _selectedTurnId = '';
        _details = null;
      });
      return;
    }
    setState(() {
      _selectedTurnId = turnId;
      _details = null;
    });
    try {
      final details = await widget.state.usageTurn(turnId);
      if (mounted && _selectedTurnId == turnId) {
        setState(() => _details = details);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  void _setFilter({String? range, String? projectId, String? engine}) {
    setState(() {
      if (range != null) _range = range;
      if (projectId != null) _projectId = projectId;
      if (engine != null) _engine = engine;
      _selectedTurnId = '';
      _details = null;
    });
    unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    final summary = usageMap(_dashboard['summary']);
    final projects = usageRows(_dashboard['projects']);
    final models = usageRows(_dashboard['models']);
    final tools = usageRows(_dashboard['tools']);
    final days = usageRows(_dashboard['days']);
    final history = usageRows(_dashboard['history']);
    final cache = usageCacheStats(summary);
    final limitWindows = usageLimitWindows(_limits, engine: _engine);
    final activeComputer = widget.state.activeComputer;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Token usage'),
        actions: [
          IconButton(
            tooltip: 'Refresh usage',
            onPressed: _loading ? null : () => _refresh(forceLimits: true),
            icon: const Icon(CupertinoIcons.refresh),
          ),
        ],
        bottom: _loading
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
          children: [
            Text(
              activeComputer?.name ?? 'Helmdeck desktop',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            _RangePicker(
              value: _range,
              onChanged: (value) => _setFilter(range: value),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _SelectBox(
                    value: _projectId,
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('All projects'),
                      ),
                      ...?activeComputer?.projects.map(
                        (project) => DropdownMenuItem(
                          value: project.id,
                          child: Text(
                            project.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) => _setFilter(projectId: value ?? ''),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _SelectBox(
                    value: _engine,
                    items: const [
                      DropdownMenuItem(
                        value: '',
                        child: Text('Claude + Codex'),
                      ),
                      DropdownMenuItem(value: 'claude', child: Text('Claude')),
                      DropdownMenuItem(value: 'codex', child: Text('Codex')),
                    ],
                    onChanged: (value) => _setFilter(engine: value ?? ''),
                  ),
                ),
              ],
            ),
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 10),
              _ErrorCard(message: _error),
            ],
            if (_limitNotice.isNotEmpty) ...[
              const SizedBox(height: 10),
              _NoticeCard(message: _limitNotice),
            ],
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.35,
              children: [
                ...limitWindows.map(
                  (window) => _LimitCard(
                    title: window['label']?.toString() ?? 'Provider limit',
                    window: window,
                  ),
                ),
                _MetricCard(
                  title: 'Total tokens',
                  value: formatUsageTokens(usageTotalTokens(summary)),
                  subtitle:
                      '${usageNumber(summary['api_calls']).round()} model calls',
                ),
                _MetricCard(
                  title: 'Claude cost',
                  value: _money(summary['cost_usd']),
                  subtitle: usageNumber(summary['cost_baseline_turns']) > 0
                      ? '${usageNumber(summary['cost_baseline_turns']).round()} baseline turns excluded'
                      : 'SDK session-cost deltas',
                ),
                _MetricCard(
                  title: 'Cache reuse',
                  value: cache.rate == null ? 'N/A' : '${cache.rate}%',
                  subtitle: usageCacheSubtitle(summary),
                ),
                _MetricCard(
                  title: 'Subagent work',
                  value: formatUsageTokens(summary['subagent_tokens']),
                  subtitle:
                      '${usageNumber(summary['subagent_calls']).round()} model calls · no count cap',
                ),
              ],
            ),
            if (projects.isNotEmpty) ...[
              const SizedBox(height: 12),
              _DriverCard(
                project: projects.first,
                cacheDiagnosis: usageCacheDiagnosis(summary),
              ),
            ],
            if (days.isNotEmpty) ...[
              const SizedBox(height: 12),
              _DailyUsage(days: days),
            ],
            if (projects.isNotEmpty) ...[
              const SizedBox(height: 12),
              _UsageSection(
                title: 'Projects',
                children: projects
                    .map(
                      (row) => _UsageRow(
                        title: row['project_name']?.toString() ?? 'Project',
                        subtitle:
                            '${row['engine']} · ${usageNumber(row['turns']).round()} turns',
                        trailing: formatUsageTokens(row['tokens']),
                      ),
                    )
                    .toList(),
              ),
            ],
            if (models.isNotEmpty) ...[
              const SizedBox(height: 12),
              _UsageSection(
                title: 'Models',
                children: models
                    .map(
                      (row) => _UsageRow(
                        title: row['model']?.toString().isNotEmpty == true
                            ? row['model'].toString()
                            : row['engine'].toString(),
                        subtitle:
                            '${usageNumber(row['api_calls']).round()} calls · ${_money(row['cost_usd'])}',
                        trailing: formatUsageTokens(row['tokens']),
                      ),
                    )
                    .toList(),
              ),
            ],
            if (tools.isNotEmpty) ...[
              const SizedBox(height: 12),
              _UsageSection(
                title: 'Operations',
                note: 'Approximate context added by tool results.',
                children: tools
                    .map(
                      (row) => _UsageRow(
                        title: row['tool_name']?.toString() ?? 'Tool',
                        subtitle:
                            '${usageNumber(row['calls']).round()} calls · ${formatUsageTokens(row['result_chars'])} result chars',
                        trailing:
                            '≈${formatUsageTokens(usageEstimatedToolInputTokens(row))} input',
                      ),
                    )
                    .toList(),
              ),
            ],
            const SizedBox(height: 12),
            _HistorySection(
              history: history,
              selectedTurnId: _selectedTurnId,
              details: _details,
              onSelect: _selectTurn,
            ),
            if (_dashboard['historyHasMore'] == true) ...[
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: _loading ? null : () => _refresh(append: true),
                child: const Text('Load older turns'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RangePicker extends StatelessWidget {
  const _RangePicker({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => SegmentedButton<String>(
    showSelectedIcon: false,
    segments: const [
      ButtonSegment(value: '1', label: Text('Today')),
      ButtonSegment(value: '7', label: Text('7 days')),
      ButtonSegment(value: '30', label: Text('30 days')),
      ButtonSegment(value: 'all', label: Text('All')),
    ],
    selected: {value},
    onSelectionChanged: (values) => onChanged(values.first),
  );
}

class _SelectBox extends StatelessWidget {
  const _SelectBox({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String value;
  final List<DropdownMenuItem<String>> items;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    height: 44,
    padding: const EdgeInsets.symmetric(horizontal: 11),
    decoration: BoxDecoration(
      color: Theme.of(context).cardTheme.color,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(
        color: Theme.of(context).dividerColor.withValues(alpha: 0.35),
      ),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: value,
        isExpanded: true,
        items: items,
        onChanged: onChanged,
      ),
    ),
  );
}

class _LimitCard extends StatelessWidget {
  const _LimitCard({required this.title, required this.window});

  final String title;
  final UsageMap window;

  @override
  Widget build(BuildContext context) {
    final utilization = usageNumber(window['utilization']).toDouble();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.labelMedium),
            const Spacer(),
            Text(
              window.isEmpty ? '—' : '${utilization.round()}%',
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 7),
            LinearProgressIndicator(value: utilization.clamp(0, 100) / 100),
            const SizedBox(height: 5),
            Text(
              _resetLabel(window['resetsAt']),
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.title,
    required this.value,
    required this.subtitle,
  });

  final String title;
  final String value;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelMedium),
          const Spacer(),
          Text(
            value,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 5),
          Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ],
      ),
    ),
  );
}

class _DriverCard extends StatelessWidget {
  const _DriverCard({required this.project, required this.cacheDiagnosis});

  final UsageMap project;
  final String cacheDiagnosis;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    color: Theme.of(
      context,
    ).colorScheme.primaryContainer.withValues(alpha: 0.55),
    child: ListTile(
      leading: const Icon(CupertinoIcons.lightbulb_fill),
      title: Text('Largest driver: ${project['project_name']}'),
      subtitle: Text(
        '${formatUsageTokens(project['tokens'])} tokens. $cacheDiagnosis',
      ),
    ),
  );
}

class _DailyUsage extends StatelessWidget {
  const _DailyUsage({required this.days});

  final List<UsageMap> days;

  @override
  Widget build(BuildContext context) {
    final maxTokens = days.fold<double>(1, (max, row) {
      final value = usageNumber(row['tokens']).toDouble();
      return value > max ? value : max;
    });
    return _UsageSection(
      title: 'Daily spikes',
      children: days.map((day) {
        final tokens = usageNumber(day['tokens']).toDouble();
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(
            children: [
              SizedBox(
                width: 48,
                child: Text(day['day']?.toString().substring(5) ?? ''),
              ),
              Expanded(
                child: LinearProgressIndicator(
                  value: tokens / maxTokens,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 48,
                child: Text(
                  formatUsageTokens(tokens),
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

class _UsageSection extends StatelessWidget {
  const _UsageSection({
    required this.title,
    required this.children,
    this.note = '',
  });

  final String title;
  final String note;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          if (note.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(note, style: Theme.of(context).textTheme.labelSmall),
          ],
          const SizedBox(height: 7),
          ...children,
        ],
      ),
    ),
  );
}

class _UsageRow extends StatelessWidget {
  const _UsageRow({
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  final String title;
  final String subtitle;
  final String trailing;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
    trailing: Text(
      trailing,
      style: const TextStyle(fontWeight: FontWeight.w700),
    ),
  );
}

class _HistorySection extends StatelessWidget {
  const _HistorySection({
    required this.history,
    required this.selectedTurnId,
    required this.details,
    required this.onSelect,
  });

  final List<UsageMap> history;
  final String selectedTurnId;
  final UsageMap? details;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) => _UsageSection(
    title: 'Turn history',
    note: 'Tap a turn to inspect its model requests and tools.',
    children: history.isEmpty
        ? [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text('History starts with the next model response.'),
            ),
          ]
        : history.expand<Widget>((turn) {
            final id = turn['id']?.toString() ?? '';
            final turnCost = turn['cost_usd'];
            return [
              ListTile(
                key: ValueKey('usage-turn-$id'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                onTap: () => onSelect(id),
                title: Text(turn['project_name']?.toString() ?? 'Project'),
                isThreeLine:
                    turn['prompt_preview']?.toString().isNotEmpty == true,
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (turn['prompt_preview']?.toString().isNotEmpty == true)
                      Text(
                        turn['prompt_preview'].toString(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    Text(
                      '${_when(turn['started_at'])} · ${turn['model']?.toString().isNotEmpty == true ? turn['model'] : turn['engine']}',
                    ),
                  ],
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      turnCost == null
                          ? formatUsageTokens(usageTotalTokens(turn))
                          : '+${_money(turnCost)}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      turnCost == null
                          ? '${usageNumber(turn['tool_calls']).round()} tools'
                          : '${formatUsageTokens(usageTotalTokens(turn))} · ${usageNumber(turn['tool_calls']).round()} tools',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              if (selectedTurnId == id)
                _TurnDetails(details: details, turn: turn),
            ];
          }).toList(),
  );
}

class _TurnDetails extends StatelessWidget {
  const _TurnDetails({required this.details, required this.turn});

  final UsageMap? details;
  final UsageMap turn;

  @override
  Widget build(BuildContext context) {
    if (details == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: CupertinoActivityIndicator()),
      );
    }
    final steps = usageRows(details!['steps']);
    final tools = usageRows(details!['tools']);
    final diagnosis = usageMap(details!['diagnosis']);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Theme.of(
          context,
        ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (diagnosis.isNotEmpty) ...[
            _TurnDiagnosis(diagnosis: diagnosis),
            const SizedBox(height: 10),
          ],
          Text(
            'Why each model call happened (${steps.length})',
            style: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          for (var index = 0; index < steps.length; index++)
            _RequestDetail(step: steps[index], fallbackSequence: index + 1),
          if (tools.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              dense: true,
              title: Text('Tools (${tools.length})'),
              children: [
                for (final tool in tools)
                  _DetailLine(
                    label:
                        '${tool['tool_name']}${tool['input_preview']?.toString().isNotEmpty == true ? ' · ${tool['input_preview']}' : ''} · ${formatUsageTokens(tool['result_chars'])} result chars${usageNumber(tool['is_error']) > 0 ? ' · error' : ''}',
                    value:
                        '≈${formatUsageTokens((usageNumber(tool['result_chars']) / 4).ceil())} input',
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _TurnDiagnosis extends StatelessWidget {
  const _TurnDiagnosis({required this.diagnosis});

  final UsageMap diagnosis;

  @override
  Widget build(BuildContext context) {
    final calls = usageNumber(diagnosis['calls']).round();
    final average = formatUsageTokens(diagnosis['average_context_tokens']);
    final cacheRead = formatUsageTokens(diagnosis['cache_read_tokens']);
    final newContext = formatUsageTokens(
      usageNumber(diagnosis['fresh_input_tokens']) +
          usageNumber(diagnosis['cache_creation_tokens']),
    );
    final resultChars = formatUsageTokens(diagnosis['tool_result_chars']);
    final resultTokens = formatUsageTokens(
      diagnosis['estimated_tool_result_tokens'],
    );
    final turnCost = diagnosis['cost_usd'];
    final sessionCost = diagnosis['cumulative_cost_usd'];
    final driver = diagnosis['main_driver']?.toString();
    final explanation = switch (driver) {
      'subagent_work' =>
        'Main driver: ${usageNumber(diagnosis['subagent_calls']).round()} subagent model calls used ${formatUsageTokens(diagnosis['subagent_tokens'])} tokens. Their count is not capped.',
      'long_context_loop' =>
        'Main driver: the existing long context was reread after every model/tool round trip.',
      'cache_build' => 'Main driver: new prompt cache entries were created.',
      'large_tool_results' =>
        'Main driver: large tool results expanded the following model calls.',
      'large_output' => 'Main driver: the model response itself was large.',
      _ => 'Main driver: repeated model calls.',
    };
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.primary.withValues(alpha: 0.32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'What consumed the limit',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            turnCost == null
                ? 'Turn cost baseline unavailable'
                : '${_money(turnCost)} added this turn',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: colors.primary,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text('$calls real model calls · about $average context each.'),
          Text('$cacheRead reused across calls · $newContext new context.'),
          Text(
            '$explanation Tools returned only $resultChars chars (≈$resultTokens tokens).',
          ),
          if (usageNumber(diagnosis['calls_over_guardian']) > 0) ...[
            const SizedBox(height: 5),
            Text(
              '${usageNumber(diagnosis['calls_over_guardian']).round()} calls exceeded the ${formatUsageTokens(diagnosis['guardian_threshold_tokens'])} context guardian. About ${formatUsageTokens(diagnosis['avoidable_cache_read_tokens'])} repeated cache tokens were above it; new sessions auto-compact there.',
            ),
          ],
          if (usageRows(diagnosis['cost_breakdown']).isNotEmpty) ...[
            const SizedBox(height: 8),
            const Divider(height: 1),
            const SizedBox(height: 5),
            for (final bucket in usageRows(diagnosis['cost_breakdown']))
              _DetailLine(
                label: bucket['label']?.toString() ?? 'Tokens',
                value:
                    '${formatUsageTokens(bucket['tokens'])} · ≈${usageNumber(bucket['share']).round()}%${bucket['allocated_cost_usd'] == null ? '' : ' · ${_money(bucket['allocated_cost_usd'])}'}',
              ),
          ],
          if (sessionCost != null) ...[
            const SizedBox(height: 5),
            Text(
              'Session total after this turn: ${_money(sessionCost)}. Per-call cost below is an approximate allocation.',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ],
      ),
    );
  }
}

class _RequestDetail extends StatelessWidget {
  const _RequestDetail({required this.step, required this.fallbackSequence});

  final UsageMap step;
  final int fallbackSequence;

  @override
  Widget build(BuildContext context) {
    final sequence = usageNumber(step['sequence'] ?? fallbackSequence).round();
    final operation = step['operation']?.toString().isNotEmpty == true
        ? step['operation'].toString()
        : 'Model request · details unavailable';
    final contextTokens = usageNumber(
      step['context_tokens'] ??
          (usageNumber(step['input_tokens']) +
              usageNumber(step['cache_read_tokens']) +
              usageNumber(step['cache_creation_tokens'])),
    ).round();
    final contextWindow = usageNumber(step['context_window']).round();
    final contextDelta = usageNumber(step['context_delta']).round();
    final firstLine = <String>[
      _clock(step['created_at']),
      '${formatUsageTokens(contextTokens)} context (${_signedUsageTokens(contextDelta)})',
      if (contextWindow > 0)
        '${(contextTokens / contextWindow * 100).round()}% window',
    ].join(' · ');
    final secondLine = <String>[
      '${formatUsageTokens(step['cache_read_tokens'])} reused',
      '${formatUsageTokens(step['cache_creation_tokens'])} newly cached',
      '${formatUsageTokens(step['input_tokens'])} fresh',
      '${formatUsageTokens(step['output_tokens'])} response',
      if (usageNumber(step['tool_errors']) > 0)
        '${usageNumber(step['tool_errors']).round()} errors',
    ].join(' · ');
    final resultChars = usageNumber(step['tool_result_chars']).round();
    final impactAvailable = step['impact_share'] != null;
    final impactShare = usageNumber(step['impact_share']).round();
    final allocatedCost = step['allocated_cost_usd'];
    final causes = usageRows(step['related_tools']);
    final calls = usageRows(step['called_tools']);
    final operationDetail = causes.isNotEmpty
        ? 'Triggered after ${causes.map(_toolPreview).join(', ')}'
        : calls.isNotEmpty
        ? 'Model called ${calls.map(_toolPreview).join(', ')}'
        : '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '#$sequence · $operation',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(firstLine, style: Theme.of(context).textTheme.labelSmall),
                Text(secondLine, style: Theme.of(context).textTheme.labelSmall),
                if (operationDetail.isNotEmpty)
                  Text(
                    operationDetail,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                if (resultChars > 0)
                  Text(
                    '${formatUsageTokens(resultChars)} chars from the previous tool triggered this call',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                if (!impactAvailable)
                  Text(
                    'Restart Helmdeck Desktop to calculate this call\'s impact.',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                impactAvailable ? '$impactShare%' : '—',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              if (allocatedCost != null)
                Text(
                  '≈${_money(allocatedCost)}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        const SizedBox(width: 8),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
      ],
    ),
  );
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.errorContainer,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      message,
      style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
    ),
  );
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.tertiaryContainer,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(CupertinoIcons.info_circle_fill, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(message)),
      ],
    ),
  );
}

String _toolPreview(UsageMap tool) {
  final name =
      tool['name']?.toString() ?? tool['tool_name']?.toString() ?? 'Tool';
  final preview = tool['input_preview']?.toString() ?? '';
  return preview.isEmpty ? name : '$name: $preview';
}

String _money(Object? value) {
  final amount = usageNumber(value).toDouble();
  return '\$${amount.toStringAsFixed(amount >= 10 ? 0 : 2)}';
}

String _resetLabel(Object? value) {
  final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (date == null) return 'Reset —';
  return 'Reset ${date.month}/${date.day} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

String _when(Object? value) {
  final millis = usageNumber(value).round();
  if (millis <= 0) return '—';
  final date = DateTime.fromMillisecondsSinceEpoch(millis);
  return '${date.month}/${date.day} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

String _clock(Object? value) {
  final millis = usageNumber(value).round();
  if (millis <= 0) return '—';
  final date = DateTime.fromMillisecondsSinceEpoch(millis);
  return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}:${date.second.toString().padLeft(2, '0')}';
}

String _signedUsageTokens(Object? value) {
  final amount = usageNumber(value).round();
  return '${amount >= 0 ? '+' : '−'}${formatUsageTokens(amount.abs())}';
}
