import 'dart:io';

import 'package:cfbrowser/services/network/doh/doh_server_rules.dart';
import 'package:cfbrowser/services/network/doh/network_settings_service.dart';
import 'package:cfbrowser/services/network/doh_proxy/doh_proxy_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_app_dirs.dart';

/// 回归点：加速范围页的「固定出口 IP」早先不做校验就提示「已保存」，而
/// `NetworkSettingsService.setServerIp` 对非法 IP 只是静默 return —— 用户看到
/// 保存成功，实际存的是旧值或什么都没存。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory appDirs;

  setUpAll(() {
    appDirs = useTempAppDirs();
  });

  tearDownAll(() async {
    await DohProxyService.instance.stop();
    appDirs.deleteSync(recursive: true);
  });

  group('固定出口 IP 输入校验（纯逻辑）', () {
    test('留空表示自动优选', () {
      expect(validateFixedServerIpInput(''), isNull);
      expect(validateFixedServerIpInput('   '), isNull);
    });

    test('合法 IPv4 / IPv6 通过', () {
      expect(validateFixedServerIpInput('172.64.1.1'), isNull);
      expect(validateFixedServerIpInput(' 104.16.0.1 '), isNull);
      expect(validateFixedServerIpInput('2606:4700::6810:1'), isNull);
      expect(validateFixedServerIpInput('::1'), isNull);
    });

    test('非法格式被拒（提示文案由页面映射）', () {
      expect(
        validateFixedServerIpInput('not-an-ip'),
        FixedServerIpIssue.invalidIp,
      );
      expect(
        validateFixedServerIpInput('172.64.1.256'),
        FixedServerIpIssue.invalidIp,
      );
      expect(
        validateFixedServerIpInput('172.64.1'),
        FixedServerIpIssue.invalidIp,
      );
      expect(
        validateFixedServerIpInput('https://1.1.1.1'),
        FixedServerIpIssue.invalidIp,
      );
      expect(
        validateFixedServerIpInput('172.64.1.1:https'),
        FixedServerIpIssue.invalidIp,
      );
      expect(
        validateFixedServerIpInput('172.64.1.1:'),
        FixedServerIpIssue.invalidIp,
      );
    });

    test('带端口：端口越界与「只填 IP」分开提示', () {
      // 网关 --server-ip 只解析裸 IpAddr，带端口的写法一定不通
      expect(
        validateFixedServerIpInput('172.64.1.1:443'),
        FixedServerIpIssue.portNotAllowed,
      );
      expect(
        validateFixedServerIpInput('172.64.1.1:65535'),
        FixedServerIpIssue.portNotAllowed,
      );
      expect(
        validateFixedServerIpInput('[2606:4700::1]:443'),
        FixedServerIpIssue.portNotAllowed,
      );
      expect(
        validateFixedServerIpInput('172.64.1.1:0'),
        FixedServerIpIssue.portOutOfRange,
      );
      expect(
        validateFixedServerIpInput('172.64.1.1:65536'),
        FixedServerIpIssue.portOutOfRange,
      );
      expect(
        validateFixedServerIpInput('[2606:4700::1]:99999'),
        FixedServerIpIssue.portOutOfRange,
      );
      // 超长数字不能抛异常，按越界处理
      expect(
        validateFixedServerIpInput('172.64.1.1:99999999999999999999'),
        FixedServerIpIssue.portOutOfRange,
      );
    });
  });

  test('setServerIp 拒绝非法 IP 并返回 false，保留原值', () async {
    SharedPreferences.setMockInitialValues({
      'doh_enabled': false,
      'doh_server_ip': '172.64.1.1',
    });
    final prefs = await SharedPreferences.getInstance();
    final service = NetworkSettingsService.instance;
    await service.initialize(prefs);

    expect(service.current.serverIp, '172.64.1.1');

    // 非法值：不能静默成功，内存与落盘都保持原值
    expect(await service.setServerIp('not-an-ip'), isFalse);
    expect(service.current.serverIp, '172.64.1.1');
    expect(prefs.getString('doh_server_ip'), '172.64.1.1');

    expect(await service.setServerIp('104.16.0.1'), isTrue);
    expect(service.current.serverIp, '104.16.0.1');
    expect(prefs.getString('doh_server_ip'), '104.16.0.1');

    // 清空 = 自动优选
    expect(await service.setServerIp(null), isTrue);
    expect(service.current.serverIp, isNull);
    expect(prefs.getString('doh_server_ip'), isNull);
  });
}
