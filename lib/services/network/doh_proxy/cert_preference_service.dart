import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// 证书偏好服务
///
/// 管理是否使用 per-device CA 证书的偏好设置。
/// iOS 强制使用 per-device CA（Network.framework 限制），
/// 其他平台可选启用。
class CertPreferenceService {
  CertPreferenceService._();

  static const _usePerDeviceKey = 'cert_use_per_device';

  /// iOS/macOS/Windows/Linux 必须使用 per-device CA
  /// macOS: WKWebView CONNECT 代理需要系统钥匙串信任，per-device CA 避免每次更新都要重新信任
  /// Windows: WebView2 用 `--ignore-certificate-errors-spki-list` 只信任这把 CA 的公钥
  /// （不进系统根信任库）；Linux: WPE 逐主机放行它签发的叶子。
  /// 内置 CA 私钥嵌在随包分发的 doh_proxy 二进制里可被提取,同构建用户共享
  /// 同一把——不能当作信任依据;强制本机现生成、私钥不出本机的设备证书。
  static bool get isPerDeviceRequired =>
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isWindows ||
      Platform.isLinux;

  /// 其余平台 per-device 为可选项
  static bool get isPerDeviceOptional => !isPerDeviceRequired;

  /// Android 暂不支持设备独有证书（审计 Y1）。
  ///
  /// Android 的 WebView 信任锚只有 system / user / 随包 CA，没有把设备 CA
  /// 装进系统信任库的通道；开启后范围内 HTTPS 会全部报证书错误，而开关文案
  /// 还写着「更安全」。先隐藏并禁用该偏好，等做出安装/校验流程后再开放。
  static bool get isPerDeviceDisabled => Platform.isAndroid;

  /// 是否使用 per-device CA
  ///
  /// iOS/macOS/Windows 强制返回 true（平台要求），其他平台读取用户偏好；
  /// Android 无条件返回 false，避免旧偏好残留导致冷启动后证书错误。
  static Future<bool> usePerDevice() async {
    if (isPerDeviceRequired) return true;
    if (isPerDeviceDisabled) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_usePerDeviceKey) ?? false;
  }

  /// 设置是否使用 per-device CA（仅对非 iOS/macOS 平台生效）
  static Future<void> setUsePerDevice(bool value) async {
    if (isPerDeviceRequired || isPerDeviceDisabled) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_usePerDeviceKey, value);
  }
}
