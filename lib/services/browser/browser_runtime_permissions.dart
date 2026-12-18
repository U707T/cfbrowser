import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

/// 把网页权限请求里的资源类型和系统运行时权限对上。
///
/// 网页层的「允许/拒绝」由页面询问用户；这里只负责在 Android 上补齐系统
/// 运行时授权。其他桌面平台由 WebView / 系统按自身策略处理。
class BrowserRuntimePermissions {
  BrowserRuntimePermissions._();

  static bool wantsCamera(Iterable<PermissionResourceType> resources) {
    return resources.any(
      (resource) => const {
        'CAMERA',
        'CAMERA_AND_MICROPHONE',
      }.contains(resource.toString()),
    );
  }

  static bool wantsMicrophone(Iterable<PermissionResourceType> resources) {
    return resources.any(
      (resource) => const {
        'MICROPHONE',
        'CAMERA_AND_MICROPHONE',
      }.contains(resource.toString()),
    );
  }

  static bool isGeolocation(PermissionResourceType resource) {
    return resource.toString() == 'GEOLOCATION';
  }

  /// 请求 Android 系统权限；非 Android 直接返回 true，交给网页层决定。
  static Future<bool> request({
    bool camera = false,
    bool microphone = false,
    bool location = false,
  }) async {
    if (!Platform.isAndroid) return true;
    final permissions = <ph.Permission>[
      if (camera) ph.Permission.camera,
      if (microphone) ph.Permission.microphone,
      if (location) ph.Permission.locationWhenInUse,
    ];
    if (permissions.isEmpty) return true;
    try {
      final statuses = await permissions.request();
      return statuses.values.every((status) => status.isGranted);
    } catch (_) {
      return false;
    }
  }
}
