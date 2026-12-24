import 'package:cfbrowser/services/network/adapters/platform_adapter.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// 网关模式会把 https 请求改写成明文 HTTP 指向本机网关（127.0.0.1:port）。
///
/// 回归点：改写时 path 里已经带着编码后的查询串，如果不清空
/// `options.queryParameters`，Dio 的 `RequestOptions.uri` 会再拼一次，
/// 论坛搜索/分页在网关下变成 `?q=a&q=a`、分页参数翻倍。
void main() {
  RequestOptions build({
    String path = '/search.json',
    String baseUrl = 'https://linux.do',
    Map<String, dynamic>? queryParameters,
  }) {
    return RequestOptions(
      path: path,
      baseUrl: baseUrl,
      queryParameters: queryParameters ?? <String, dynamic>{},
    );
  }

  group('网关改写：查询串只发送一次', () {
    test('单值参数（搜索 q=a）不会重复', () {
      final options = build(queryParameters: {'q': 'a'});
      final original = options.uri;
      expect(original.toString(), 'https://linux.do/search.json?q=a');

      final restore = applyGatewayRewrite(options, original, 45678);

      final rewritten = options.uri;
      expect(rewritten.scheme, 'http');
      expect(rewritten.host, '127.0.0.1');
      expect(rewritten.port, 45678);
      expect(rewritten.path, '/search.json');
      expect(rewritten.query, 'q=a');
      expect(rewritten.queryParametersAll['q'], ['a']);
      expect(
        rewritten.toString(),
        'http://127.0.0.1:45678/search.json?q=a',
      );

      restore();
      expect(options.uri.toString(), 'https://linux.do/search.json?q=a');
    });

    test('多参数与数组参数（分页/标签）也只出现一次', () {
      final options = build(
        queryParameters: {
          'page': 2,
          'tags': ['flutter', 'dart'],
        },
      );
      final original = options.uri;
      final savedQueryParameters = options.queryParameters;

      final restore = applyGatewayRewrite(options, original, 45678);
      final rewritten = options.uri;

      expect(
        rewritten.toString(),
        'http://127.0.0.1:45678/search.json?page=2&tags=flutter&tags=dart',
      );
      expect(rewritten.queryParametersAll['page'], ['2']);
      expect(rewritten.queryParametersAll['tags'], ['flutter', 'dart']);

      restore();
      // 还原必须把原来的 queryParameters 引用放回去，拦截器响应链照旧可用
      expect(identical(options.queryParameters, savedQueryParameters), isTrue);
      expect(
        options.uri.toString(),
        'https://linux.do/search.json?page=2&tags=flutter&tags=dart',
      );
    });

    test('查询串直接写在 path 上时不会丢', () {
      final options = build(path: '/search.json?q=abc&page=3');
      final original = options.uri;
      expect(original.query, 'q=abc&page=3');

      final restore = applyGatewayRewrite(options, original, 45678);
      expect(options.uri.toString(), 'http://127.0.0.1:45678/search.json?q=abc&page=3');

      restore();
      expect(options.uri.query, 'q=abc&page=3');
    });

    test('Host 头带上非默认端口，还原后清理干净', () {
      final options = build(
        path: '/api/user',
        baseUrl: 'https://forum.example:8443',
      );
      final original = options.uri;
      expect(original.port, 8443);

      final restore = applyGatewayRewrite(options, original, 45678);
      expect(options.headers['Host'], 'forum.example:8443');

      restore();
      expect(options.headers.containsKey('Host'), isFalse);
      expect(options.uri.toString(), 'https://forum.example:8443/api/user');
    });

    test('默认 443 的 Host 头不带端口', () {
      final options = build(path: '/api/user');
      final original = options.uri;

      final restore = applyGatewayRewrite(options, original, 45678);
      expect(options.headers['Host'], 'linux.do');

      restore();
    });

    test('gatewayUrlForRequest 保留原始 path/query，只换 scheme/host/port', () {
      final uri = Uri.parse('https://linux.do/t/abc.json?q=x%20y');
      expect(
        gatewayUrlForRequest(uri, 38080),
        'http://127.0.0.1:38080/t/abc.json?q=x%20y',
      );
    });
  });
}
