import 'package:flutter_test/flutter_test.dart';

import 'package:cfbrowser/services/network/doh_proxy/doh_proxy_service.dart';

/// 构造一份默认的启动参数快照；各用例只覆盖自己关心的字段。
DohProxyStartConfig _config({
  int preferredPort = 0,
  String? dohServer = 'https://doh.example/dns-query',
  String? serverIp,
  String? caCertPem,
  String? caKeyPem,
  List<String> extraCoveredHosts = const ['linux.do', 'ldstatic.com'],
  List<String> mitmHosts = const ['linux.do', 'ldstatic.com'],
  List<String> preconnectHosts = const ['linux.do'],
  bool shareMeasurements = false,
  String? webviewUserAgent,
  String? fingerprintCachePath,
  List<String> customNodes = const [],
  bool browserTls = false,
  String selectMode = 'off',
}) {
  return DohProxyStartConfig.of(
    preferredPort: preferredPort,
    enableDoh: true,
    preferIPv6: false,
    gatewayMode: true,
    dohServer: dohServer,
    dohServerEch: null,
    dohBootstrapSignature: 'bootstrap-signature',
    dohAuthSignature: 'auth-signature',
    serverIp: serverIp,
    upstreamSignature: 'upstream-signature',
    caCertPem: caCertPem,
    caKeyPem: caKeyPem,
    mitmConnect: true,
    h2Mitm: false,
    browserTls: browserTls,
    dohRoutesUrl: null,
    selectMode: selectMode,
    customNodes: customNodes,
    shareMeasurements: shareMeasurements,
    extraCoveredHosts: extraCoveredHosts,
    mitmHosts: mitmHosts,
    preconnectHosts: preconnectHosts,
    fingerprintCachePath: fingerprintCachePath,
    webviewUserAgent: webviewUserAgent,
  );
}

void main() {
  group('DohProxyStartConfig 重启判定（R1）', () {
    test('完全相同 → 不需要重启', () {
      expect(_config(), _config());
    });

    test('只有 extraCoveredHosts 变化 → 需要重启', () {
      final base = _config();
      final changed = _config(
        extraCoveredHosts: const ['linux.do', 'ldstatic.com', 'example.com'],
      );
      expect(base == changed, isFalse);
    });

    test('只有 MITM/ECH 范围（mitmHosts）变化 → 需要重启（🔴1）', () {
      final base = _config();
      final changed = _config(
        mitmHosts: const ['linux.do', 'ldstatic.com', 'example.com'],
      );
      expect(base == changed, isFalse);
      // 顺序变化不算变化：范围本身没有语义顺序
      expect(
        _config(mitmHosts: const ['a.com', 'b.com']),
        _config(mitmHosts: const ['b.com', 'a.com']),
      );
    });

    test('extraCoveredHosts 顺序不同不算变化', () {
      final a = _config(extraCoveredHosts: const ['a.com', 'b.com']);
      final b = _config(extraCoveredHosts: const ['b.com', 'a.com']);
      expect(a, b);
    });

    test('preconnectHosts 变化 → 需要重启', () {
      expect(
        _config() == _config(preconnectHosts: const ['linux.do', 'a.com']),
        isFalse,
      );
    });

    test('CA 变化（含私钥）→ 需要重启，且只比较哈希', () {
      final base = _config(caCertPem: 'CERT', caKeyPem: 'KEY-A');
      final same = _config(caCertPem: 'CERT', caKeyPem: 'KEY-A');
      final changed = _config(caCertPem: 'CERT', caKeyPem: 'KEY-B');
      expect(base, same);
      expect(base == changed, isFalse);
      expect(base.caSignature, isNot(contains('KEY-A')));
      expect(base.caSignature, hasLength(64));
    });

    test('分享测量 / UA / 指纹缓存路径变化 → 需要重启', () {
      final base = _config();
      expect(base == _config(shareMeasurements: true), isFalse);
      expect(base == _config(webviewUserAgent: 'UA-2'), isFalse);
      expect(base == _config(fingerprintCachePath: '/tmp/fp.json'), isFalse);
    });

    test('自定义节点与服务器地址变化 → 需要重启', () {
      final base = _config();
      expect(base == _config(customNodes: const ['1.1.1.1']), isFalse);
      expect(base == _config(dohServer: 'https://other.example/q'), isFalse);
      expect(base == _config(serverIp: '172.64.1.1'), isFalse);
    });
  });

  group('进程模式快照（🟡7：不支持的参数不参与重启判定）', () {
    test('范围 / CA / 指纹 / UA / 优选变化不触发进程模式重启', () {
      final base = _config();
      final changed = _config(
        extraCoveredHosts: const ['linux.do', 'ldstatic.com', 'example.com'],
        mitmHosts: const ['example.com'],
        preconnectHosts: const ['example.com'],
        caCertPem: 'CERT',
        caKeyPem: 'KEY',
        browserTls: true,
        shareMeasurements: true,
        customNodes: const ['1.1.1.1'],
        selectMode: 'local_atlas',
        fingerprintCachePath: '/tmp/fp.json',
        webviewUserAgent: 'UA-2',
      );
      expect(changed.forProcessMode(), base.forProcessMode());
    });

    test('命令行真正下发的参数变化仍触发进程模式重启', () {
      final base = _config();
      expect(
        _config(serverIp: '172.64.1.1').forProcessMode() ==
            base.forProcessMode(),
        isFalse,
      );
      expect(
        _config(dohServer: 'https://other.example/q').forProcessMode() ==
            base.forProcessMode(),
        isFalse,
      );
      expect(
        _config(preferredPort: 12345).forProcessMode() ==
            base.forProcessMode(),
        isFalse,
      );
    });
  });
}
