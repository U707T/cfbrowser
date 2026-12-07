import 'package:cfbrowser/services/webview_settings.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('证书错误仅允许桌面正在运行的代理精确叶子，Android 始终拒绝', () {
    for (final desktop in [false, true]) {
      for (final gateway in [false, true]) {
        for (final leaf in [false, true]) {
          expect(
            WebViewSettings.serverTrustAction(
              desktop: desktop,
              gatewayRunning: gateway,
              matchesProxyLeaf: leaf,
            ),
            desktop && gateway && leaf
                ? ServerTrustAuthResponseAction.PROCEED
                : ServerTrustAuthResponseAction.CANCEL,
          );
        }
      }
    }
  });
}
