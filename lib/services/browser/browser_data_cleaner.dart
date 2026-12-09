import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 单类浏览数据的清理结果。
enum BrowserDataClearResult {
  /// 已清理。
  cleared,

  /// 当前平台没有对应能力（例如桌面 WebView 没有站点存储接口）。
  unsupported,
}

/// 清理网页浏览数据（缓存 / Cookie / 站点存储）。
///
/// 包一层是为了让页面可注入假实现做单测；生产环境使用 [platform]。
class BrowserDataCleaner {
  BrowserDataCleaner({
    Future<void> Function()? clearCache,
    Future<void> Function()? clearCookies,
    Future<void> Function()? clearSiteStorage,
  }) : _clearCache = clearCache ?? _platformClearCache,
       _clearCookies = clearCookies ?? _platformClearCookies,
       _clearSiteStorage = clearSiteStorage ?? _platformClearSiteStorage;

  factory BrowserDataCleaner.platform() => BrowserDataCleaner();

  final Future<void> Function() _clearCache;
  final Future<void> Function() _clearCookies;
  final Future<void> Function() _clearSiteStorage;

  /// HTTP 缓存与磁盘缓存；保留 Cookie 与站点存储。
  Future<BrowserDataClearResult> clearCache() => _run(_clearCache, '缓存');

  /// 所有 WebView Cookie。会同时清掉 linux.do 登录态。
  Future<BrowserDataClearResult> clearCookies() =>
      _run(_clearCookies, 'Cookie');

  /// localStorage / IndexedDB 等站点存储。
  Future<BrowserDataClearResult> clearSiteStorage() =>
      _run(_clearSiteStorage, '站点存储');

  /// 平台未实现时降级为「不支持」，其它异常继续上抛给调用方提示。
  static Future<BrowserDataClearResult> _run(
    Future<void> Function() action,
    String label,
  ) async {
    try {
      await action();
      return BrowserDataClearResult.cleared;
    } on UnimplementedError catch (e) {
      debugPrint('[BrowserDataCleaner] $label 当前平台不支持: $e');
      return BrowserDataClearResult.unsupported;
    } on MissingPluginException catch (e) {
      debugPrint('[BrowserDataCleaner] $label 插件未实现: $e');
      return BrowserDataClearResult.unsupported;
    }
  }

  static Future<void> _platformClearCache() =>
      InAppWebViewController.clearAllCache();

  static Future<void> _platformClearCookies() =>
      CookieManager.instance().deleteAllCookies();

  static Future<void> _platformClearSiteStorage() =>
      WebStorageManager.instance().deleteAllData();
}
