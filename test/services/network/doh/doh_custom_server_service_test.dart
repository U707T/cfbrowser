import 'dart:convert';
import 'dart:io';

import 'package:cfbrowser/services/network/doh/network_settings_service.dart';
import 'package:cfbrowser/services/network/doh_proxy/doh_proxy_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_app_dirs.dart';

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

  test('自定义服务器：拒绝重复/非法项，编辑与删除同步 DNS、ECH 和持久化', () async {
    const oldUrl = 'https://old.example/dns-query';
    SharedPreferences.setMockInitialValues({
      'doh_enabled': false,
      'doh_selected': oldUrl,
      'doh_ech_server': oldUrl,
      'doh_server_ip': 'not-an-ip',
      'doh_custom': jsonEncode([
        {
          'name': 'Old DNS',
          'url': oldUrl,
          'bootstrapIps': ['1.1.1.1'],
        },
      ]),
    });
    final prefs = await SharedPreferences.getInstance();
    final service = NetworkSettingsService.instance;
    await service.initialize(prefs);

    expect(service.current.selectedServerUrl, oldUrl);
    expect(service.current.echServerUrl, oldUrl);
    // 历史版本没有校验服务端 IP，启动时移除坏值而不是继续下发给网关。
    expect(service.current.serverIp, isNull);
    expect(prefs.getString('doh_server_ip'), isNull);
    final old = service.current.customServers.single;

    // 归一化后相同地址、非法 Bootstrap IP 都不能进入列表。
    expect(
      await service.addCustomServer(
        const DohServer(
          name: 'Duplicate',
          url: 'HTTPS://OLD.EXAMPLE:443/dns-query/',
          isCustom: true,
        ),
      ),
      isFalse,
    );
    expect(
      await service.addCustomServer(
        const DohServer(
          name: 'Bad bootstrap',
          url: 'https://bad.example/dns-query',
          bootstrapIps: ['not-an-ip'],
          isCustom: true,
        ),
      ),
      isFalse,
    );
    expect(
      await service.addCustomServer(
        const DohServer(
          name: 'Other DNS',
          url: 'https://other.example/dns-query',
          isCustom: true,
        ),
      ),
      isTrue,
    );

    const newUrl = 'https://new.example/dns-query';
    final updated = DohServer(
      name: 'New DNS',
      url: newUrl,
      bootstrapIps: const ['1.1.1.1', '1.0.0.1'],
      isCustom: true,
    );
    expect(await service.updateCustomServer(old, updated), isTrue);

    // 选中的 DNS 与 ECH 都指向旧地址时，编辑后应一起跟随，并落盘。
    expect(service.current.selectedServerUrl, newUrl);
    expect(service.current.echServerUrl, newUrl);
    expect(prefs.getString('doh_selected'), newUrl);
    expect(prefs.getString('doh_ech_server'), newUrl);
    expect(
      service.current.customServers.any(
        (server) =>
            server.url == newUrl &&
            server.bootstrapIps.join(',') == '1.1.1.1,1.0.0.1',
      ),
      isTrue,
    );

    // 地址不变、只改 Bootstrap IP 也要更新当前使用的配置。
    final updatedAgain = DohServer(
      name: 'New DNS',
      url: newUrl,
      bootstrapIps: const ['9.9.9.9'],
      isCustom: true,
    );
    expect(await service.updateCustomServer(updated, updatedAgain), isTrue);
    expect(
      service.current.customServers
          .firstWhere((server) => server.url == newUrl)
          .bootstrapIps,
      ['9.9.9.9'],
    );

    // 删除用作 ECH 的服务器：ECH 回到「与 DNS 相同」，DNS 不受影响。
    const otherUrl = 'https://other.example/dns-query';
    final other = service.current.customServers.firstWhere(
      (server) => server.url == otherUrl,
    );
    await service.setEchServer(otherUrl);
    expect(service.current.echServerUrl, otherUrl);
    expect(await service.removeCustomServer(other), isTrue);
    expect(service.current.echServerUrl, isNull);
    expect(service.current.selectedServerUrl, newUrl);
    expect(prefs.getString('doh_ech_server'), isNull);

    // 删除当前 DNS：回落到仍在列表里的内置默认项并落盘。
    expect(await service.removeCustomServer(updatedAgain), isTrue);
    final current = service.current;
    expect(current.customServers, isEmpty);
    expect(current.selectedServerUrl, isNot(newUrl));
    expect(
      service.servers.any((server) => server.url == current.selectedServerUrl),
      isTrue,
    );
    expect(prefs.getString('doh_selected'), current.selectedServerUrl);
  });
}
