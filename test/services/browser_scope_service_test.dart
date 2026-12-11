import 'package:cfbrowser/services/browser/browser_scope_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('BrowserScopeService.normalizeHost', () {
    test('粘贴完整 URL 时只保留主机名', () {
      expect(
        BrowserScopeService.normalizeHost('https://Linux.DO/t/1062697'),
        'linux.do',
      );
    });

    test('去掉通配前缀与端口', () {
      expect(BrowserScopeService.normalizeHost('*.linux.do:443'), 'linux.do');
    });

    test('非法输入返回 null', () {
      expect(BrowserScopeService.normalizeHost(''), isNull);
      expect(BrowserScopeService.normalizeHost('   '), isNull);
      expect(BrowserScopeService.normalizeHost('localhost'), isNull);
    });

    test('批量归一化会去重并保序', () {
      expect(
        BrowserScopeService.normalizeAll([
          'linux.do',
          'https://linux.do/',
          'example.com',
        ]),
        ['linux.do', 'example.com'],
      );
    });
  });

  group('BrowserScopeService 默认范围', () {
    test('默认是 linux.do 主站 + 静态资源域 ldstatic.com', () {
      expect(BrowserScopeService.defaultHosts, contains('linux.do'));
      expect(
        BrowserScopeService.defaultHosts,
        contains('ldstatic.com'),
        reason: '站内图片/表情/通知/直传都在 ldstatic.com 下（上游 23e0c32b）',
      );
      expect(
        BrowserScopeService.instance.mitmHosts,
        containsAll(BrowserScopeService.defaultHosts),
      );
    });

    test('子域视为覆盖，相似域名不算', () {
      final service = BrowserScopeService.instance;
      expect(service.covers('cdn.linux.do'), isTrue);
      expect(service.covers('LINUX.DO'), isTrue);
      expect(service.covers('notlinux.do'), isFalse);
      expect(service.covers('linux.do.evil.test'), isFalse);
    });
  });

  group('覆盖域名（钉住出口）', () {
    test('默认范围全部下发：linux.do / ldstatic.com 的子域由核心按后缀覆盖', () {
      final covered = BrowserScopeService.instance.coveredHosts;
      expect(covered, containsAll(['linux.do', 'ldstatic.com']));
      // 不再手工枚举子域：核心 f584d0e 起 extra_covered_hosts 按子域后缀匹配
      expect(covered, isNot(contains('cdn.ldstatic.com')));
    });

    test('用户新增的非 CF 域名只做 MITM，不下发成覆盖域名', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final service = BrowserScopeService.instance;
      try {
        await service.setMitmHosts([
          ...BrowserScopeService.defaultHosts,
          'example.com',
        ], prefs: prefs);

        expect(service.mitmHosts, contains('example.com'));
        expect(
          service.coveredHosts,
          isNot(contains('example.com')),
          reason:
              '覆盖域名在 Rust 侧只保留 CF 网段答案并优先连赢家 IP；'
              '非 CF 站点被当成 DNS 投毒，加进范围后整个域名打不开',
        );
        // 默认的 CF 域名不受影响
        expect(service.coveredHosts, contains('linux.do'));
      } finally {
        await service.setMitmHosts(
          BrowserScopeService.defaultHosts,
          prefs: prefs,
        );
      }
    });

    test('覆盖域名始终是加速范围的子集', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final service = BrowserScopeService.instance;
      try {
        await service.setMitmHosts(['linux.do', 'example.com'], prefs: prefs);
        for (final host in service.coveredHosts) {
          expect(service.mitmHosts, contains(host));
        }
      } finally {
        await service.setMitmHosts(
          BrowserScopeService.defaultHosts,
          prefs: prefs,
        );
      }
    });

    test('去掉 ldstatic.com 后不再下发它的子域主机', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final service = BrowserScopeService.instance;
      try {
        await service.setMitmHosts(['linux.do'], prefs: prefs);
        expect(service.coveredHosts, isNot(contains('cdn.ldstatic.com')));
      } finally {
        await service.setMitmHosts(
          BrowserScopeService.defaultHosts,
          prefs: prefs,
        );
      }
    });
  });

  group('保存结果列出被忽略输入（B3）', () {
    test('归一化成功项进 accepted，非法项进 rejected', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final service = BrowserScopeService.instance;
      try {
        final update = await service.setMitmHosts([
          'https://Example.com/path',
          'example.com',
          '*.bad',
          'localhost',
          '',
          'not a host!',
        ], prefs: prefs);

        expect(update.accepted, ['example.com'], reason: 'URL 归一化为域名并按首次出现去重');
        expect(
          update.rejected,
          containsAll(['*.bad', 'localhost', 'not a host!']),
        );
        expect(update.hasRejected, isTrue);
        expect(update.restoredDefaults, isFalse);
        expect(service.mitmHosts, update.accepted);
      } finally {
        await service.setMitmHosts(
          BrowserScopeService.defaultHosts,
          prefs: prefs,
        );
      }
    });

    test('全部非法时回落默认范围，不会把范围清空', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final service = BrowserScopeService.instance;
      try {
        final update = await service.setMitmHosts([
          'bad',
          'localhost',
        ], prefs: prefs);
        expect(update.accepted, containsAll(BrowserScopeService.defaultHosts));
        expect(update.restoredDefaults, isTrue);
        expect(update.rejected, hasLength(2));
      } finally {
        await service.setMitmHosts(
          BrowserScopeService.defaultHosts,
          prefs: prefs,
        );
      }
    });
  });
}
