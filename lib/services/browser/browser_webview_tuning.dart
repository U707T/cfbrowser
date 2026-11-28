import 'dart:io';

import 'package:flutter/services.dart';

import '../log/log_writer.dart';

/// 浏览器 WebView 的原生能力开关。
///
/// 目前只有 Android 的 BFCache（后退/前进缓存）：`InAppWebViewSettings`
/// 没有对应字段，只能在原生侧遍历视图树，对已经创建出来的 WebView 调
/// `WebSettingsCompat.setBackForwardCacheEnabled`（见 MainActivity）。
///
/// BFCache 未启用 / WebView 版本不支持时，所有调用都是安全空操作，
/// 页面行为与以前一致。
class BrowserWebViewTuning {
  BrowserWebViewTuning._();

  static const MethodChannel _channel = MethodChannel(
    'com.fluxdo/webview_tuning',
  );

  /// 当前 WebView 提供方不支持 BFCache（原生返回 -1）。
  /// 不支持是进程级结论，记下来避免每次打开页面都问一遍。
  static bool _unsupported = false;

  /// 是否已经成功应用过；日志只写一条，避免每次开标签页都刷屏。
  static bool _loggedApplied = false;

  /// 请求原生为当前视图树里所有 WebView 打开 BFCache。
  ///
  /// 返回本次实际更新的 WebView 数量：
  /// - `> 0`：已应用（新开的标签页会再调一次，给新实例补上）；
  /// - `0`：暂时没有可用的 WebView（平台视图还没挂上），可以稍后重试；
  /// - `-1`：非 Android，或当前 WebView 不支持 / 通道不可用。
  static Future<int> enableBackForwardCache() async {
    if (!Platform.isAndroid || _unsupported) return -1;
    try {
      final applied =
          await _channel.invokeMethod<int>('enableBackForwardCache') ?? 0;
      if (applied < 0) {
        _unsupported = true;
        _writeLog('bfcache_unsupported', '当前 WebView 不支持 BFCache');
        return -1;
      }
      if (applied > 0 && !_loggedApplied) {
        _loggedApplied = true;
        _writeLog('bfcache_enabled', '已为 $applied 个 WebView 打开 BFCache', {
          'webviews': applied,
        });
      }
      return applied;
    } on MissingPluginException {
      // 老版本原生库没有这个通道（例如回滚安装包）：静默停用。
      _unsupported = true;
      return -1;
    } catch (e) {
      _unsupported = true;
      _writeLog('bfcache_channel_failed', 'BFCache 开关调用失败：$e');
      return -1;
    }
  }

  static void _writeLog(
    String event,
    String message, [
    Map<String, dynamic>? extra,
  ]) {
    try {
      LogWriter.instance.write(<String, dynamic>{
        'timestamp': DateTime.now().toIso8601String(),
        'level': 'debug',
        'type': 'webview_tuning',
        'event': event,
        'message': message,
        ...?extra,
        'platform': Platform.operatingSystem,
      });
    } catch (_) {
      // 日志失败不影响浏览器加载。
    }
  }
}
