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

  test('同一阶段持续失败只记录并提示一次', () {
    KeepAliveHealth.reportFailure(
      stage: 'enable_foreground_service',
      error: StateError('not allowed'),
    );
    KeepAliveHealth.reportFailure(
      stage: 'enable_foreground_service',
      error: StateError('not allowed'),
    );

    expect(logged, hasLength(1));
    expect(KeepAliveHealth.takePendingNotice(), isNotNull);
    // 第一次提示取走后，后续同阶段失败不再重新排队。
    expect(KeepAliveHealth.takePendingNotice(), isNull);
    expect(KeepAliveHealth.lastFailure.value, isNotNull);
  });

  test('不同阶段各自记录，提示取最近一次失败', () {
    KeepAliveHealth.reportFailure(
      stage: 'enable_foreground_service',
      error: Exception('a'),
    );
    KeepAliveHealth.reportFailure(
      stage: 'enter_background_mode',
      error: Exception('b'),
    );

    expect(logged, hasLength(2));
    final pending = KeepAliveHealth.takePendingNotice();
    expect(pending, isNotNull);
    expect(pending!.stage, 'enter_background_mode');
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
