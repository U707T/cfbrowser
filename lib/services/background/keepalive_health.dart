import 'package:flutter/foundation.dart';

import '../log/log_writer.dart';

/// 一次后台保活失败记录（Wave B B5）。
@immutable
class KeepAliveFailure {
  const KeepAliveFailure({
    required this.stage,
    required this.summary,
    required this.occurredAt,
  });

  /// 失败发生的阶段：`enable_foreground_service` / `enter_background_mode`。
  final String stage;

  /// 脱敏后的一行摘要。
  final String summary;

  final DateTime occurredAt;

  String get displayText => '后台保活失败（$stage）：$summary';
}

/// 后台保活健康状态（Wave B B5）。
///
/// 原来 `_enterBackground()` 用一个大 `try/catch` 把「启动前台服务」和
/// 「切换到后台轮询」都兜住：任一失败只 `debugPrint`，用户只觉得「后台
/// 收不到通知」。现在失败写结构化日志（`type=lifecycle`，应用日志页可筛
/// 选查看），并保留一条待提醒记录，回前台时提示一次。
class KeepAliveHealth {
  KeepAliveHealth._();

  /// 最近一次失败（null = 本次运行没有失败记录）。
  static final ValueNotifier<KeepAliveFailure?> lastFailure = ValueNotifier(
    null,
  );

  static bool _pendingNotice = false;

  /// 测试注入：避免在 widget test 里触发真实文件 IO。
  @visibleForTesting
  static void Function(Map<String, dynamic> entry)? logSinkForTesting;

  /// 记录一次保活失败。
  static void reportFailure({
    required String stage,
    required Object error,
    StackTrace? stackTrace,
  }) {
    final failure = KeepAliveFailure(
      stage: stage,
      summary: _summarize(error),
      occurredAt: DateTime.now(),
    );
    lastFailure.value = failure;
    _pendingNotice = true;
    final entry = <String, dynamic>{
      'timestamp': failure.occurredAt.toIso8601String(),
      'level': 'warning',
      'type': 'lifecycle',
      'event': 'background_keepalive_failed',
      'stage': stage,
      'message': failure.displayText,
      'errorType': error.runtimeType.toString(),
    };
    final sink = logSinkForTesting;
    if (sink != null) {
      sink(entry);
    } else {
      LogWriter.instance.write(entry);
    }
    debugPrint('[KeepAliveHealth] ${failure.displayText}');
  }

  /// 回前台时取走「需要提示一次」的标记；没有失败返回 null。
  static KeepAliveFailure? takePendingNotice() {
    if (!_pendingNotice) return null;
    _pendingNotice = false;
    return lastFailure.value;
  }

  @visibleForTesting
  static void resetForTesting() {
    lastFailure.value = null;
    _pendingNotice = false;
    logSinkForTesting = null;
  }

  static String _summarize(Object error) {
    final text = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return error.runtimeType.toString();
    return text.length <= 80 ? text : '${text.substring(0, 80)}…';
  }
}
