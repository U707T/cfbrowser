import 'package:cfbrowser/services/network/doh/doh_server_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DoH 地址校验', () {
    test('空值、非 HTTPS 与缺少主机名分别给出明确问题', () {
      expect(validateDohServerUrl('  '), DohValidationIssue.required);
      expect(
        validateDohServerUrl('http://dns.example.com/dns-query'),
        DohValidationIssue.urlMustHttps,
      );
      expect(validateDohServerUrl('https://'), DohValidationIssue.urlInvalid);
      expect(
        validateDohServerUrl('https://user:pass@dns.example.com/dns-query'),
        DohValidationIssue.urlInvalid,
      );
      expect(
        validateDohServerUrl('https://dns.example.com/a b'),
        DohValidationIssue.urlInvalid,
      );
      expect(
        validateDohServerUrl('not a url'),
        DohValidationIssue.urlMustHttps,
      );
    });

    test('合法地址允许空白包围、默认端口、路径和查询参数', () {
      expect(
        validateDohServerUrl(' https://dns.example.com/dns-query '),
        isNull,
      );
      expect(
        validateDohServerUrl('https://dns.example.com:443/dns-query?token=abc'),
        isNull,
      );
      expect(
        validateDohServerUrl('https://dns.example.com:8443/dns-query'),
        isNull,
      );
    });

    test('重复地址按协议、主机大小写、默认端口和末尾斜杠归一化', () {
      const existing = ['https://dns.example.com/dns-query'];
      expect(
        validateDohServerUrl(
          'HTTPS://DNS.EXAMPLE.COM:443/dns-query/',
          existingUrls: existing,
        ),
        DohValidationIssue.urlDuplicate,
      );
      expect(
        validateDohServerUrl(
          'https://dns.example.com/dns-query?x=1',
          existingUrls: existing,
        ),
        isNull,
      );
      expect(
        validateDohServerUrl(
          'https://dns.example.com/dns-query',
          existingUrls: existing,
          editingUrl: 'https://dns.example.com/dns-query',
        ),
        isNull,
      );
    });

    test('规范形式去掉默认端口、末尾斜杠和 fragment，但保留非默认端口', () {
      expect(
        canonicalDohServerUrl('HTTPS://DNS.Example.com:443/dns-query/#frag'),
        'https://dns.example.com/dns-query',
      );
      expect(
        canonicalDohServerUrl('https://dns.example.com:8443/dns-query'),
        'https://dns.example.com:8443/dns-query',
      );
    });
  });

  group('IP 与 Bootstrap IP 校验', () {
    test('服务端 IP 接受 IPv4/IPv6，拒绝域名和越界 IPv4', () {
      expect(validateDohIp(''), isNull);
      expect(validateDohIp(' 1.1.1.1 '), isNull);
      expect(validateDohIp('2606:4700:4700::1111'), isNull);
      expect(validateDohIp('dns.example.com'), DohValidationIssue.ipInvalid);
      expect(validateDohIp('999.1.1.1'), DohValidationIssue.ipInvalid);
    });

    test('Bootstrap IP 保留合法项、去重，并逐项列出非法输入', () {
      final parsed = parseDohBootstrapIps(
        '1.1.1.1, 2606:4700:4700::1111\n1.0.0.1 2606:4700:4700::1111 bad 2.2.2.999',
      );
      expect(parsed.ips, ['1.1.1.1', '2606:4700:4700::1111', '1.0.0.1']);
      expect(parsed.invalid, ['bad', '2.2.2.999']);
      expect(parseDohBootstrapIps(' , \n').ips, isEmpty);
      expect(parseDohBootstrapIps(' , \n').invalid, isEmpty);
    });
  });

  group('自定义服务器引用同步', () {
    test('编辑地址时同时跟随 DNS 与 ECH 引用', () {
      final refs = remapDohServerReferences(
        selectedUrl: 'https://old.example/dns-query',
        echServerUrl: 'https://old.example/dns-query',
        oldUrl: 'https://old.example/dns-query',
        newUrl: 'https://new.example/dns-query',
      );
      expect(refs.selectedUrl, 'https://new.example/dns-query');
      expect(refs.echServerUrl, 'https://new.example/dns-query');
    });

    test('编辑未被引用的服务器不影响 DNS 与 ECH 选择', () {
      final refs = remapDohServerReferences(
        selectedUrl: 'https://dns.example/dns-query',
        echServerUrl: 'https://ech.example/dns-query',
        oldUrl: 'https://unused.example/dns-query',
        newUrl: 'https://renamed.example/dns-query',
      );
      expect(refs.selectedUrl, 'https://dns.example/dns-query');
      expect(refs.echServerUrl, 'https://ech.example/dns-query');
    });

    test('删除服务器后 DNS 回落默认项，ECH 回到与 DNS 相同', () {
      final refs = removeDohServerReferences(
        selectedUrl: 'https://old.example/dns-query',
        echServerUrl: 'https://old.example/dns-query',
        removedUrl: 'https://old.example/dns-query',
        fallbackSelectedUrl: 'https://default.example/dns-query',
      );
      expect(refs.selectedUrl, 'https://default.example/dns-query');
      expect(refs.echServerUrl, isNull);
    });

    test('删除其他服务器不改变 DNS 与 ECH 选择', () {
      final refs = removeDohServerReferences(
        selectedUrl: 'https://dns.example/dns-query',
        echServerUrl: 'https://ech.example/dns-query',
        removedUrl: 'https://unused.example/dns-query',
        fallbackSelectedUrl: 'https://default.example/dns-query',
      );
      expect(refs.selectedUrl, 'https://dns.example/dns-query');
      expect(refs.echServerUrl, 'https://ech.example/dns-query');
    });
  });
}
