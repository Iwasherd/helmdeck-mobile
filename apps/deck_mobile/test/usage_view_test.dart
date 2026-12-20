import 'package:deck_mobile/src/usage_view.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formats usage tokens for compact mobile cards', () {
    expect(formatUsageTokens(950), '950');
    expect(formatUsageTokens(12500), '12.5k');
    expect(formatUsageTokens(250000), '250k');
    expect(formatUsageTokens(1400000), '1.4m');
  });

  test('sums provider token buckets and reports cache reuse', () {
    final usage = <String, Object?>{
      'input_tokens': 100,
      'output_tokens': 20,
      'cache_read_tokens': 300,
      'cache_creation_tokens': 100,
    };

    expect(usageTotalTokens(usage), 520);
    expect(usageCacheRate(usage), 60);
  });

  test('does not label unavailable provider cache data as low reuse', () {
    final usage = <String, Object?>{
      'input_tokens': 500000,
      'cache_metrics_calls': 0,
      'cache_metrics_missing_calls': 4,
    };

    expect(usageCacheStats(usage).rate, isNull);
    expect(usageCacheDiagnosis(usage), contains('unavailable'));
    expect(usageCacheSubtitle(usage), contains('unavailable'));
  });

  test('uses measured cache buckets and distinguishes warm-up', () {
    final usage = <String, Object?>{
      'input_tokens': 999999,
      'cache_metrics_calls': 1,
      'cache_metrics_missing_calls': 3,
      'cache_measured_input_tokens': 100,
      'cache_measured_read_tokens': 300,
      'cache_measured_creation_tokens': 100,
    };

    expect(usageCacheStats(usage).rate, 60);
    expect(usageCacheStats(usage).warming, isTrue);
    expect(usageCacheDiagnosis(usage), contains('warming up'));
    expect(usageCacheSubtitle(usage), contains('3 calls unmeasured'));
  });

  test('explains that high cache reuse is healthy but not free', () {
    final usage = <String, Object?>{
      'cache_metrics_calls': 5,
      'cache_measured_input_tokens': 20,
      'cache_measured_read_tokens': 980,
      'cache_measured_creation_tokens': 0,
    };

    expect(usageCacheDiagnosis(usage), contains('healthy'));
    expect(usageCacheDiagnosis(usage), contains('still rereads'));
  });

  test('turns a stale 429 response into a non-blocking limit notice', () {
    final notice = usageLimitNotice(<String, Object?>{
      'fetchedAt': 1786982400000,
      'stale': true,
      'error': <String, Object?>{'status': 429, 'retryAt': 1786983000000},
    });

    expect(notice, contains('rate-limited'));
    expect(notice, contains('saved sample'));
    expect(notice, contains('Auto-retry'));
  });

  test('shows Claude and every Codex quota window with engine filters', () {
    final status = <String, Object?>{
      'claude': <String, Object?>{
        'fiveHour': <String, Object?>{'utilization': 7},
        'sevenDay': <String, Object?>{'utilization': 13},
      },
      'codex': <String, Object?>{
        'planType': 'pro',
        'windows': <Object?>[
          <String, Object?>{
            'id': 'codex:primary',
            'label': 'Codex 7-day',
            'windowDurationMins': 10080,
            'utilization': 9,
          },
          <String, Object?>{
            'id': 'spark:primary',
            'label': 'Codex Spark 5-hour',
            'windowDurationMins': 300,
            'utilization': 2,
          },
        ],
      },
    };

    expect(usageLimitWindows(status), hasLength(4));
    expect(
      usageLimitWindows(status, engine: 'codex').map((row) => row['label']),
      <Object?>['Codex 7-day', 'Codex Spark 5-hour'],
    );
    expect(usageShortWindow(300), '5h');
    expect(usageShortWindow(10080), '7d');
  });

  test('reports stale providers independently', () {
    final notice = usageLimitNotice(<String, Object?>{
      'claude': <String, Object?>{'stale': false},
      'codex': <String, Object?>{
        'stale': true,
        'error': <String, Object?>{'message': 'offline'},
      },
    });
    expect(notice, contains('Codex live limits'));
    expect(notice, isNot(contains('Claude live limits')));
  });
}
