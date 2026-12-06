import 'package:cfbrowser/services/background/keepalive_health.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final logged = <Map<String, dynamic>>[];

  setUp(() {
    logged.clear();
    KeepAliveHealth.resetForTesting();
    KeepAliveHealth.logSinkForTesting = logged.add;
  });

  tearDown(() {
    KeepAliveHealth.resetForTesting();
  });

  test('失败写结构化 lifecycle 日志并保留最近一次失败', () {
    KeepAliveHealth.reportFailure(
      stage: 'enable_foreground_service',
      error: StateError('ForegroundServiceStartNotAllowedException'),
    );

    expect(logged, hasLength(1));
    final entry = logged.single;
    expect(entry['level'], 'warning');
    expect(entry['type'], 'lifecycle');
    expect(entry['event'], 'background_keepalive_failed');
    expect(entry['stage'], 'enable_foreground_service');
    expect(entry['message'], contains('后台保活失败'));
    expect(KeepAliveHealth.lastFailure.value, isNotNull);
    expect(
      KeepAliveHealth.lastFailure.value!.stage,
      'enable_foreground_service',
    );
  });

  test('回前台提示只取一次', () {
    KeepAliveHealth.reportFailure(
      stage: 'enter_background_mode',
      error: Exception('boom'),
    );

    final first = KeepAliveHealth.takePendingNotice();
    expect(first, isNotNull);
    expect(first!.stage, 'enter_background_mode');
    expect(KeepAliveHealth.takePendingNotice(), isNull);
  });

  test('摘要截断避免超长一行日志', () {
    KeepAliveHealth.reportFailure(
      stage: 'enable_foreground_service',
      error: Exception('x' * 500),
    );

    final summary = KeepAliveHealth.lastFailure.value!.summary;
    expect(summary.length, lessThanOrEqualTo(81));
  });
}
