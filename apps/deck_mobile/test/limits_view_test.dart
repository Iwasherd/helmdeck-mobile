import 'package:deck_mobile/src/home_screen.dart';
import 'package:deck_mobile/src/limits_view.dart';
import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_home_state.dart';

const JsonMap _limits = {
  'claude': {
    'fiveHour': {'utilization': 12},
    'sevenDay': {'utilization': 41},
  },
  'codex': {
    'windows': [
      {'limitId': 'codex', 'label': 'Codex 7-day', 'utilization': 9},
      {'limitId': 'spark', 'label': 'Codex Spark 5-hour', 'utilization': 95},
    ],
  },
};

const JsonMap _withGrok = {
  ..._limits,
  'grok': {
    'windows': [
      {'id': 'grok:period', 'label': 'Grok 7-day', 'utilization': 3},
    ],
  },
};

void main() {
  test('shows the window that blocks the agent first', () {
    expect(tightestLimit(_limits, 'claude'), 41);
    expect(tightestLimit(_limits, 'codex'), 9);
    expect(tightestLimit(_limits, 'grok'), isNull);
    expect(tightestLimit(_withGrok, 'grok'), 3);
    expect(tightestLimit(const {}, 'claude'), isNull);
  });

  test('tells how long until a window resets', () {
    final now = DateTime(2026, 12, 25, 12);
    String label(Duration left) =>
        limitResetLabel(now.add(left).toIso8601String(), now);
    expect(label(const Duration(days: 2, hours: 3)), 'resets in 2d 3h');
    expect(label(const Duration(hours: 4, minutes: 5)), 'resets in 4h 5m');
    expect(label(const Duration(seconds: 20)), 'resets in 1m');
    expect(label(const Duration(minutes: -1)), '');
  });

  test('sends one request in 30 seconds, also for a manual refresh', () async {
    var now = DateTime(2026);
    final client = FakeClient((_, _) => _limits);
    final state = FakeHomeState(client, clock: () => now);
    await Future.wait([state.usageLimits(), state.usageLimits(force: true)]);
    now = now.add(const Duration(seconds: 29));
    await state.usageLimits(force: true);
    expect(client.calls, hasLength(1));
    now = now.add(const Duration(seconds: 1));
    await state.usageLimits();
    expect(client.calls, hasLength(2));
  });

  test('tries again at once after a failed request', () async {
    var fail = true;
    final state = FakeHomeState(
      FakeClient((_, _) => fail ? throw StateError('Closed') : _limits),
    );
    await expectLater(state.usageLimits(), throwsStateError);
    fail = false;
    expect(await state.usageLimits(), _limits);
  });

  testWidgets('shows Grok first in a Grok project', (tester) async {
    Future<void> open(JsonMap limits) async {
      final state = FakeHomeState(
        FakeClient((_, _) => limits),
        project: const RemoteProject(
          id: 'p',
          name: 'P',
          dir: '/p',
          engine: 'grok',
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Scaffold(body: LimitsSheet(state: state)),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open(_withGrok);
    expect(find.text('3%'), findsOne);
    expect(find.textContaining('does not report'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Grok')).dy,
      lessThan(tester.getTopLeft(find.text('Claude Code')).dy),
    );
    await open(_limits); // an older desktop
    expect(find.text('Grok does not report its limits.'), findsOne);
  });

  testWidgets('opens the limits of both providers from the header ring', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = FakeHomeState(
      FakeClient((method, _) => method == 'usage.limits' ? _limits : {}),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedBuilder(
          animation: state,
          builder: (_, _) => HomeScreen(state: state),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('limits-button'));
    expect(find.descendant(of: button, matching: find.text('9')), findsOne);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('41%'), findsOne);
    expect(find.text('95%'), findsOne);
    expect(find.text('Spark 5-hour'), findsOne);
    expect(find.textContaining('Claude 5-hour'), findsNothing);
    expect(find.textContaining('does not report'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
