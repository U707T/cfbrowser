import 'dart:isolate';

import 'package:cfbrowser/services/browser/browser_scope_service.dart';
import 'package:cfbrowser/services/network/doh_proxy/doh_proxy_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 构造一条发往 FFI isolate 的 start 消息；只覆盖本组用例关心的字段。
Map<String, Object?> _message({
  List<String> mitmHosts = const ['linux.do', 'example.com'],
  List<String> extraCoveredHosts = const ['linux.do', 'example.com'],
  required SendPort replyTo,
}) {
  return buildFfiStartMessage(
    port: 0,
    enableDoh: true,
    gatewayMode: true,
    preferIpv6: false,
    dohServer: 'https://doh.example/dns-query',
    dohServerEch: null,
    serverIp: null,
    upstreamProtocol: null,
    upstreamHost: null,
    upstreamPort: null,
    upstreamUsername: null,
    upstreamPassword: null,
    upstreamCipher: null,
    mitmHosts: mitmHosts,
    extraCoveredHosts: extraCoveredHosts,
    replyTo: replyTo,
  );
}

void main() {
  group('FFI start 消息（🔴1：加速范围显式下发）', () {
    test('用户配置的 MITM/ECH 范围进入 start 消息', () {
      final replyTo = ReceivePort();
      addTearDown(replyTo.close);
      final message = _message(replyTo: replyTo.sendPort);

      expect(message['cmd'], 'start');
      expect(message['mitmHosts'], ['linux.do', 'example.com']);
      expect(message['extraCoveredHosts'], ['linux.do', 'example.com']);
      expect(message['replyTo'], same(replyTo.sendPort));
    });

    test('调用方没传范围时在主 isolate 兜底为当前配置，而不是空列表', () {
      final replyTo = ReceivePort();
      addTearDown(replyTo.close);
      final message = _message(mitmHosts: const [], replyTo: replyTo.sendPort);

      // 空列表交给 Rust 会变成「除 CF 验证域名外全部 MITM」；这里必须回落成
      // 当前浏览器范围（默认 linux.do/ldstatic.com），与 ProxyLeafTrust 一致。
      expect(message['mitmHosts'], isNotEmpty);
      expect(
        message['mitmHosts'],
        containsAll(BrowserScopeService.defaultHosts),
      );
    });

    test('移除默认域名的配置会原样下发（范围外不再被 MITM）', () {
      final replyTo = ReceivePort();
      addTearDown(replyTo.close);
      final message = _message(
        mitmHosts: const ['example.com'],
        extraCoveredHosts: const ['example.com'],
        replyTo: replyTo.sendPort,
      );

      expect(message['mitmHosts'], ['example.com']);
      expect(message['mitmHosts'], isNot(contains('linux.do')));
    });
  });
}
