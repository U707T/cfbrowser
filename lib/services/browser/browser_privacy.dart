import 'package:flutter/foundation.dart';

/// Android 插件的 incognito 会清空全局 Cookie，不能用它隔离标签。
/// Linux 同样没有隔离实现；这两个平台只承诺不保存浏览历史。
class BrowserPrivacy {
  static bool get isolatesSession =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS;

  static String get tabLabel => isolatesSession ? '无痕标签页' : '不记历史标签页';
  static String get shortLabel => isolatesSession ? '无痕' : '不记历史';
  static String get description => isolatesSession
      ? '不保存浏览历史和标签；网站会话与普通标签隔离。'
      : '不保存浏览历史和标签，但仍与普通标签共享 Cookie、登录状态和网站存储。这不是隔离的无痕模式。';
}
