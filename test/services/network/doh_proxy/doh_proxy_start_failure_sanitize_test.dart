import 'dart:io';

import 'package:cfbrowser/services/network/doh_proxy/doh_proxy_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DohProxyService.sanitizeStartFailure', () {
    test('进程启动失败不暴露命令行与上游凭据', () {
      final error = ProcessException(
        'doh_proxy_bin',
        <String>[
          '0',
          '--gateway',
          '--upstream-host',
          'proxy.example',
          '--upstream-user',
          'alice',
          '--upstream-pass',
          'super-secret',
        ],
        'Failed to start',
        1,
      );

      final text = DohProxyService.sanitizeStartFailure(error);

      expect(text, contains('Failed to start'));
      expect(text, contains('Command: ***'));
      expect(text, isNot(contains('super-secret')));
      expect(text, isNot(contains('--upstream-pass super-secret')));
      expect(text, isNot(contains('doh_proxy_bin')));
    });

    test('参数单独出现在错误文本时也只保留键名', () {
      final text = DohProxyService.sanitizeStartFailure(
        StateError('bad args --upstream-pass hunter2 --upstream-user bob'),
      );

      expect(text, contains('--upstream-pass ***'));
      expect(text, contains('--upstream-user ***'));
      expect(text, isNot(contains('hunter2')));
      expect(text, isNot(contains('bob')));
    });

    test('URL 中的 userinfo 被脱敏', () {
      final text = DohProxyService.sanitizeStartFailure(
        Exception('connect http://user:pass@proxy.example:8080 failed'),
      );

      expect(text, contains('http://***@proxy.example:8080'));
      expect(text, isNot(contains('user:pass')));
    });

    test('异常文本压缩为单行并限制长度', () {
      final text = DohProxyService.sanitizeStartFailure(
        Exception('line1\nline2 ${'x' * 400}'),
      );

      expect(text, isNot(contains('\n')));
      expect(text.length, lessThanOrEqualTo(201));
      expect(text, endsWith('…'));
    });
  });
}
