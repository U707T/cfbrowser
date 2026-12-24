import 'package:cfbrowser/services/network/doh_proxy/doh_proxy_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 回归点：DoH 网关的后端分流不能按「平台能力」判断。
///
/// [DohProxyFfi.isAvailable] 在 Windows/Linux 恒为 true，原生库缺失时也是 true。
/// 早先 stop()/checkAlive() 只看平台能力：
/// - 桌面回退到 `doh_proxy_bin` 子进程后，stop() 却去停 FFI（子进程没被杀、
///   端口一直被占），随后 _cleanup() 把 _process 句柄丢掉；
/// - checkAlive() 查 FFI 状态拿到 false 后 _cleanup()，同样丢掉仍在运行的
///   子进程句柄；
/// - start() 先白跑一次不存在的 FFI 后端再回退进程模式。
void main() {
  group('停止/健康检查按真实后端状态分流', () {
    test('有子进程时走进程后端（平台支持 FFI 也一样）', () {
      expect(
        resolveDohProxyBackend(hasProcess: true, ffiActive: false),
        DohProxyBackend.process,
      );
      // 进程回退后就算 FFI 标记有残留，也必须先杀子进程
      expect(
        resolveDohProxyBackend(hasProcess: true, ffiActive: true),
        DohProxyBackend.process,
      );
    });

    test('只有 FFI 后端在跑时走 FFI', () {
      expect(
        resolveDohProxyBackend(hasProcess: false, ffiActive: true),
        DohProxyBackend.ffi,
      );
    });

    test('两个后端都没在跑：不动任何后端，也不为停止拉起 isolate', () {
      expect(
        resolveDohProxyBackend(hasProcess: false, ffiActive: false),
        DohProxyBackend.none,
      );
    });
  });

  group('FFI 启动决策按原生库是否真的可用', () {
    test('桌面：原生库缺失时不再尝试 FFI（直接进程模式）', () {
      expect(
        shouldTryFfiBackend(
          platformSupportsFfi: true,
          canFallbackToProcess: true,
          nativeLibraryUsable: false,
        ),
        isFalse,
      );
    });

    test('桌面：原生库可用时才走 FFI', () {
      expect(
        shouldTryFfiBackend(
          platformSupportsFfi: true,
          canFallbackToProcess: true,
          nativeLibraryUsable: true,
        ),
        isTrue,
      );
    });

    test('移动端：没有进程模式可回退，只能按平台能力试 FFI', () {
      expect(
        shouldTryFfiBackend(
          platformSupportsFfi: true,
          canFallbackToProcess: false,
          nativeLibraryUsable: false,
        ),
        isTrue,
      );
    });

    test('平台本身不支持 FFI 时永远不走 FFI', () {
      expect(
        shouldTryFfiBackend(
          platformSupportsFfi: false,
          canFallbackToProcess: false,
          nativeLibraryUsable: true,
        ),
        isFalse,
      );
      expect(
        shouldTryFfiBackend(
          platformSupportsFfi: false,
          canFallbackToProcess: true,
          nativeLibraryUsable: true,
        ),
        isFalse,
      );
    });
  });

  group('没有后端时的停止/健康检查（真实单例，未启动）', () {
    test('stop() 与 checkAlive() 都是无副作用的空操作', () async {
      final service = DohProxyService.instance;
      expect(service.isRunning, isFalse);
      expect(service.isProcessMode, isFalse);
      expect(await service.checkAlive(), isFalse);

      await service.stop();
      expect(service.isRunning, isFalse);
      expect(service.isProcessMode, isFalse);
      expect(service.port, isNull);
    });
  });

  group('令牌/加速更新轮询按真实后端分流（真实单例，未启动）', () {
    // 回归点：这两个方法原先只看 DohProxyFfi.isAvailable（Windows 上恒为 true），
    // 没有后端在跑时也会 _ensureFfiIsolate()，每轮 20s 轮询都白拉一次 isolate，
    // 而进程模式下进程侧的 _processAuthRejected/_processAccelUpdate 永远读不到。
    test('没有后端时不去拉 FFI isolate，直接返回空结果', () async {
      final service = DohProxyService.instance;
      expect(service.isRunning, isFalse);

      expect(await service.takeAuthRejected(), isFalse);
      expect(await service.takeAccelUpdate(), isNull);

      // 轮询不改变运行状态，也不会把代理「拉起」
      expect(service.isRunning, isFalse);
      expect(service.port, isNull);
    });
  });
}
