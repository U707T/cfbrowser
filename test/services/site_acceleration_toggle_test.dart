import 'package:cfbrowser/services/browser/site_acceleration_toggle.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SiteAccelerationToggle', () {
    test('停用时移除所有覆盖当前站点的重叠规则', () {
      final plan = SiteAccelerationToggle.plan(
        currentHosts: ['example.com', 'cdn.example.com', 'linux.do'],
        urlOrHost: 'https://cdn.example.com/a',
      );
      expect(plan.isValid, isTrue);
      expect(plan.nextHosts, ['linux.do']);
      expect(plan.requiresConfirm, isTrue);
      expect(plan.confirmReason, contains('cdn.example.com'));
    });
    test('未覆盖的站点 → 启用并追加到范围末尾', () {
      final plan = SiteAccelerationToggle.plan(
        currentHosts: const ['linux.do', 'ldstatic.com'],
        urlOrHost: 'https://example.com/t/1?page=2',
      );

      expect(plan.isValid, isTrue);
      expect(plan.host, 'example.com');
      expect(plan.enabledAfter, isTrue);
      expect(plan.nextHosts, ['linux.do', 'ldstatic.com', 'example.com']);
      expect(plan.removedScope, isNull);
      // 新增域名会扩大设备 CA 解密面：必须二次确认。
      expect(plan.requiresConfirm, isTrue);
      expect(plan.confirmReason, contains('解密'));
    });

    test('精确命中的范围条目 → 移除该条目（不再需要额外确认）', () {
      final plan = SiteAccelerationToggle.plan(
        currentHosts: const ['linux.do', 'example.com'],
        urlOrHost: 'example.com',
      );

      expect(plan.enabledAfter, isFalse);
      expect(plan.removedScope, 'example.com');
      expect(plan.nextHosts, ['linux.do']);
      expect(plan.requiresConfirm, isFalse);
    });

    test('站点只是某条目的子域 → 移除父域条目并二次确认', () {
      final plan = SiteAccelerationToggle.plan(
        currentHosts: const ['example.com', 'linux.do'],
        urlOrHost: 'https://cdn.example.com/assets/x.js',
      );

      expect(plan.host, 'cdn.example.com');
      expect(plan.enabledAfter, isFalse);
      expect(plan.removedScope, 'example.com');
      expect(plan.nextHosts, ['linux.do']);
      expect(plan.requiresConfirm, isTrue);
      expect(plan.confirmReason, contains('所有子域'));
    });

    test('清空范围会回落默认值且默认仍覆盖时拒绝停用', () {
      final plan = SiteAccelerationToggle.plan(
        currentHosts: const ['linux.do'],
        urlOrHost: 'linux.do',
      );

      expect(plan.isValid, isFalse);
      expect(plan.error, contains('加速范围'));
    });

    test('非法输入返回错误且不改动范围', () {
      final plan = SiteAccelerationToggle.plan(
        currentHosts: const ['linux.do'],
        urlOrHost: 'localhost',
      );

      expect(plan.isValid, isFalse);
      expect(plan.error, isNotNull);
      expect(plan.nextHosts, isEmpty);
    });

    test('相似域名不算覆盖（notlinux.do 不会命中 linux.do）', () {
      final plan = SiteAccelerationToggle.plan(
        currentHosts: const ['linux.do'],
        urlOrHost: 'notlinux.do',
      );

      expect(plan.enabledAfter, isTrue);
      expect(plan.nextHosts, ['linux.do', 'notlinux.do']);
    });
  });
}
