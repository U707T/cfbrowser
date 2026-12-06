import 'package:cfbrowser/services/browser/scroll_restore_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ScrollRestoreGate（🟡2：补滚不被自己的滚动上报挡掉）', () {
    test('恢复期间页面标记为程序化滚动：不算用户滚动', () {
      final gate = ScrollRestoreGate()..begin(1200);
      expect(
        gate.isProgrammaticReport(1200, pageMarkedProgrammatic: true),
        isTrue,
      );
      // 文档还没被撑高、只滚到 300 时同样要认，否则补滚不会执行
      expect(
        gate.isProgrammaticReport(300, pageMarkedProgrammatic: true),
        isTrue,
      );
    });

    test('恢复期间上报位置接近目标：按容差认作程序化滚动', () {
      final gate = ScrollRestoreGate()..begin(1200);
      expect(
        gate.isProgrammaticReport(
          1205,
          pageMarkedProgrammatic: false,
        ),
        isTrue,
      );
      expect(
        gate.isProgrammaticReport(
          1210,
          pageMarkedProgrammatic: false,
        ),
        isFalse,
      );
    });

    test('恢复结束后（或从未恢复）的滚动按用户行为计', () {
      final gate = ScrollRestoreGate();
      expect(
        gate.isProgrammaticReport(1200, pageMarkedProgrammatic: false),
        isFalse,
      );

      gate.begin(1200);
      gate.end();
      expect(gate.isRestoring, isFalse);
      expect(
        gate.isProgrammaticReport(1200, pageMarkedProgrammatic: false),
        isFalse,
      );
    });

    test('用户自己滚动到别处仍被识别为用户滚动', () {
      final gate = ScrollRestoreGate()..begin(1200);
      expect(
        gate.isProgrammaticReport(2600, pageMarkedProgrammatic: false),
        isFalse,
      );
    });
  });
}
