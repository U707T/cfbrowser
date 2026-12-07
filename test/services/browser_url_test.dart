import 'package:cfbrowser/services/browser/browser_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('省略协议时保留查询、锚点和 IPv6 地址', () {
    expect(
      BrowserUrl.normalize('example.com?q=a#part'),
      'https://example.com?q=a#part',
    );
    expect(BrowserUrl.normalize('//example.com/a'), 'https://example.com/a');
    expect(
      BrowserUrl.normalize('[2001:db8::1]:8080/a'),
      'https://[2001:db8::1]:8080/a',
    );
  });
  test('本机和私网默认 HTTP，明确的协议仍由用户决定', () {
    expect(BrowserUrl.normalize('localhost:3000/a'), 'http://localhost:3000/a');
    expect(BrowserUrl.normalize('192.168.1.1'), 'http://192.168.1.1');
    expect(BrowserUrl.normalize('[::1]:8080'), 'http://[::1]:8080');
    expect(BrowserUrl.normalize('https://192.168.1.1'), 'https://192.168.1.1');
  });
  test('空输入与搜索词', () {
    expect(BrowserUrl.normalize('  '), isEmpty);
    expect(BrowserUrl.normalize('hello world'), contains('q=hello+world'));
    expect(BrowserUrl.normalize('a@b.com'), contains('q='));
  });
  test('公网域名不能因数字前缀被误认为私网地址', () {
    for (final host in [
      '10.example.com',
      '127.example.com',
      '192.168.example.com',
      '172.16.example.com',
    ]) {
      expect(BrowserUrl.normalize(host), 'https://$host');
    }
    expect(BrowserUrl.normalize('172.31.255.254'), 'http://172.31.255.254');
    expect(BrowserUrl.normalize('172.32.0.1'), 'https://172.32.0.1');
  });
}
