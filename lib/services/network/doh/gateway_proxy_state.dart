/// 本地加速网关对用户可见的状态（Wave B B1）。
///
/// 以前 UI 只能看到「运行中 / 未启动 + 失败」，「按需待命」「用户主动关闭」
/// 「正在启动」长得几乎一样。这里把状态收成一个枚举，首页、网络设置卡与
/// 网页加载提示都按同一套语义映射，避免各自猜。
enum GatewayProxyState {
  /// 用户关掉了加速/DoH（或 VPN 让路），本进程不需要本地网关。
  off,

  /// 浏览器优先：还没有访问加速范围内的站点，网关按需启动。
  standby,

  /// 正在启动/重启（[GatewayProxyState] 不区分停止中/启动中，
  /// 重启阶段由 `GatewayRestartPhase` 提供）。
  starting,

  /// 网关正在运行。
  running,

  /// 启动失败或超时，详情见 `lastStartFailed` / `proxyService.lastError`。
  failed,
}

/// [GatewayProxyState.starting] 的细分阶段，用于「停止中/启动中」文案。
enum GatewayRestartPhase { idle, stopping, starting }

/// 状态判定（纯函数，便于单测）。
class GatewayProxyStateResolver {
  const GatewayProxyStateResolver._();

  /// 状态优先级：正在应用 > 已运行 > 失败 > 待命 > 关闭。
  ///
  /// 「正在应用」优先：重启时要先 `stop()` 再 `start()`，若先看 running 会
  /// 在整个重启窗口里显示「运行中」，用户以为按钮没反应。
  static GatewayProxyState resolve({
    required bool applying,
    required bool running,
    required bool startFailed,
    required bool standby,
  }) {
    if (applying) return GatewayProxyState.starting;
    if (running) return GatewayProxyState.running;
    if (startFailed) return GatewayProxyState.failed;
    if (standby) return GatewayProxyState.standby;
    return GatewayProxyState.off;
  }
}
