import 'browser_scope_service.dart';

/// A1「为当前站点一键启用/停用加速」的纯决策结果。
///
/// 只做「当前 host 在不在范围里、切完之后范围是什么」的判定，不碰存储、
/// 不重启网关，方便单测；页面拿到结果后再调
/// [BrowserScopeService.setMitmHosts] 与
/// [NetworkSettingsService.restartProxy]。
class SiteAccelerationPlan {
  const SiteAccelerationPlan({
    required this.host,
    required this.enabledAfter,
    required this.nextHosts,
    required this.requiresConfirm,
    required this.confirmReason,
    this.removedScope,
    this.error,
  });

  /// 归一化后的当前站点域名；解析失败时为空串。
  final String host;

  /// 切换后当前站点是否会被加速。
  final bool enabledAfter;

  /// 切换后应交给 `setMitmHosts` 的完整范围（保序）。
  final List<String> nextHosts;

  /// 是否需要在执行前二次确认。
  final bool requiresConfirm;

  /// 二次确认的原因（解除时移除更大范围 / 新增时扩大解密面）。
  final String? confirmReason;

  /// 被移除的范围条目（仅停用时有值）。
  final String? removedScope;

  /// 输入无法解析时的原因。
  final String? error;

  bool get isValid => error == null;

  factory SiteAccelerationPlan.invalid(String reason) => SiteAccelerationPlan(
    host: '',
    enabledAfter: false,
    nextHosts: const <String>[],
    requiresConfirm: false,
    confirmReason: null,
    error: reason,
  );
}

/// A1 一键开关的决策逻辑。
class SiteAccelerationToggle {
  const SiteAccelerationToggle._();

  /// 根据当前范围与站点 URL/host 计算切换动作。
  ///
  /// 语义与 [BrowserScopeService.covers] 保持一致：范围条目按子域后缀匹配。
  /// - 当前站点已被某条目覆盖 → 移除该条目（停用）；
  ///   若站点只是条目的子域（如 `cdn.example.com` 命中 `example.com`），
  ///   移除会连带影响整个父域，需要二次确认。
  /// - 当前站点未被覆盖 → 追加 host（启用）。新增任意域名都会扩大设备 CA
  ///   的解密面，因此一律要求二次确认。
  static SiteAccelerationPlan plan({
    required List<String> currentHosts,
    required String urlOrHost,
  }) {
    final host = BrowserScopeService.normalizeHost(urlOrHost);
    if (host == null || host.isEmpty) {
      return SiteAccelerationPlan.invalid('无法识别站点域名');
    }

    final coveredEntries = <String>[];
    for (final scope in currentHosts) {
      final normalizedScope = scope.trim().toLowerCase();
      if (normalizedScope.isEmpty) continue;
      if (host == normalizedScope || host.endsWith('.$normalizedScope')) {
        coveredEntries.add(scope);
      }
    }

    if (coveredEntries.isNotEmpty) {
      final coveredEntry = coveredEntries.join('、');
      final nextHosts = <String>[
        for (final scope in currentHosts)
          if (!coveredEntries.contains(scope)) scope,
      ];
      // 清空范围会被服务回落成默认值（空范围 = 全部 MITM，更激进）。
      // 若默认范围仍覆盖当前站点，这次「停止加速」会名不副实，直接拒绝并
      // 指向加速范围页，避免界面说已关闭、实际还在解密。
      if (nextHosts.isEmpty) {
        final coveredByDefault = BrowserScopeService.defaultHosts.any(
          (scope) =>
              host == scope.trim().toLowerCase() ||
              host.endsWith('.${scope.trim().toLowerCase()}'),
        );
        if (coveredByDefault) {
          return SiteAccelerationPlan.invalid('默认加速范围不能在这里清空，请到「加速范围」页面调整');
        }
      }
      // 移除父域条目会同时停用其它子域：必须说清楚。
      final broader = coveredEntries.any(
        (scope) => scope.trim().toLowerCase() != host,
      );
      return SiteAccelerationPlan(
        host: host,
        enabledAfter: false,
        nextHosts: nextHosts,
        removedScope: coveredEntry,
        requiresConfirm: broader,
        confirmReason: broader
            ? '当前站点由范围条目「$coveredEntry」覆盖，移除后该域及其所有子域都不再加速。'
            : null,
      );
    }

    return SiteAccelerationPlan(
      host: host,
      enabledAfter: true,
      nextHosts: <String>[...currentHosts, host],
      removedScope: null,
      requiresConfirm: true,
      confirmReason:
          '加入范围后，$host 及其子域的流量会经本地网关并使用设备 CA 解密，'
          '以换取 ECH 与边缘直连。范围越大，被解密的站点越多。',
    );
  }
}
