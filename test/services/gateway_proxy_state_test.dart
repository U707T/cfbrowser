import 'package:cfbrowser/services/network/doh/gateway_proxy_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('GatewayProxyStateResolver', () {
    test('正在应用优先于运行中（重启期间不能显示「运行中」）', () {
      expect(
        GatewayProxyStateResolver.resolve(
          applying: true,
          running: true,
          startFailed: false,
          standby: false,
        ),
        GatewayProxyState.starting,
      );
    });

    test('运行中优先于失败标记', () {
      expect(
        GatewayProxyStateResolver.resolve(
          applying: false,
          running: true,
          startFailed: true,
          standby: true,
        ),
        GatewayProxyState.running,
      );
    });

    test('失败优先于待命', () {
      expect(
        GatewayProxyStateResolver.resolve(
          applying: false,
          running: false,
          startFailed: true,
          standby: true,
        ),
        GatewayProxyState.failed,
      );
    });

    test('待命与关闭可区分', () {
      expect(
        GatewayProxyStateResolver.resolve(
          applying: false,
          running: false,
          startFailed: false,
          standby: true,
        ),
        GatewayProxyState.standby,
      );
      expect(
        GatewayProxyStateResolver.resolve(
          applying: false,
          running: false,
          startFailed: false,
          standby: false,
        ),
        GatewayProxyState.off,
      );
    });
  });
}
