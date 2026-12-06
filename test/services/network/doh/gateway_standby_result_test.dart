import 'package:cfbrowser/services/network/doh/network_settings_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('leaveStandby 三态判定（🟡4）', () {
    test('网关在跑 → running', () {
      expect(
        NetworkSettingsService.resolveStandbyResult(
          running: true,
          startFailed: false,
        ),
        GatewayStandbyResult.running,
      );
    });

    test('没在跑且上次启动失败 → failed（首页/论坛入口才提示）', () {
      expect(
        NetworkSettingsService.resolveStandbyResult(
          running: false,
          startFailed: true,
        ),
        GatewayStandbyResult.failed,
      );
    });

    test('没在跑但不是失败 → notRequired（DoH 关闭 / VPN 让路不误报）', () {
      expect(
        NetworkSettingsService.resolveStandbyResult(
          running: false,
          startFailed: false,
        ),
        GatewayStandbyResult.notRequired,
      );
    });

    test('跑起来了就不再报失败（失败标记陈旧时以运行态为准）', () {
      expect(
        NetworkSettingsService.resolveStandbyResult(
          running: true,
          startFailed: true,
        ),
        GatewayStandbyResult.running,
      );
    });
  });
}
