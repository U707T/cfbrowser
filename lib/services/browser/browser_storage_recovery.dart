import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../toast_service.dart';

/// 旧备份可能把 JSON 表写成其他 prefs 类型，读取时也要进入恢复路径。
String? readBrowserStorage(SharedPreferences prefs, String key) {
  final raw = prefs.get(key);
  if (raw == null || raw is String) return raw as String?;
  preserveBrowserStorage(prefs, key, jsonEncode(raw));
  return null;
}

/// 每个数据表只保留一份最近的损坏原文，避免反复启动无限增加备份键。
void preserveBrowserStorage(SharedPreferences prefs, String key, String raw) {
  unawaited(
    prefs
        .setString('${key}_corrupt_backup', raw)
        .then(
          (saved) {
            if (!saved) debugPrint('[BrowserStorage] 未能备份 $key');
          },
          onError: (Object _) {
            debugPrint('[BrowserStorage] 未能备份 $key');
          },
        ),
  );
}

/// 小型状态表按调用顺序写入，失败不会成为未处理异常或显示成已保存。
class BrowserStorageWriter {
  Future<void> _pending = Future.value();
  bool _reportedFailure = false;

  void enqueue(Future<bool> Function() write) {
    _pending = _pending.then((_) async {
      try {
        if (!await write()) throw StateError('保存失败');
        _reportedFailure = false;
      } catch (_) {
        debugPrint('[BrowserStorage] 保存失败');
        if (!_reportedFailure) {
          _reportedFailure = true;
          ToastService.showError('本地数据未能保存，请检查存储空间；关闭应用可能丢失本次更改');
        }
      }
    });
  }
}
