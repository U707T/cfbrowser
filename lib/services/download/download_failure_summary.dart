import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

/// 把下载异常收敛成一条可落库、可显示的短文案（Wave B B2）。
///
/// 只输出用户能理解的归类 + HTTP 状态码，**不拼接 URL、请求头或异常原文**：
/// 下载页是长驻列表，不能把完整地址/查询串带进去（报告 B2 的注意项）。
class DownloadFailureSummary {
  const DownloadFailureSummary._();

  static const int _maxLength = 40;

  /// [error] 为 [DioException] / [SocketException] / [FileSystemException] 时
  /// 返回具体归类；其余异常只给「下载异常」，避免把带 URL 的 `toString()`
  /// 落进持久化记录。
  static String describe(Object error) {
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
          return '连接超时';
        case DioExceptionType.sendTimeout:
          return '发送超时';
        case DioExceptionType.receiveTimeout:
          return '接收超时';
        case DioExceptionType.badCertificate:
          return '证书校验失败';
        case DioExceptionType.transformTimeout:
          return '下载校验超时';
        case DioExceptionType.badResponse:
          final code = error.response?.statusCode;
          if (code == null) return '服务器返回异常';
          if (code == 404) return '文件不存在（HTTP 404）';
          if (code == 403) return '访问被拒绝（HTTP 403）';
          if (code == 416) return '服务器拒绝了续传范围（HTTP 416）';
          if (code >= 500) return '服务器错误（HTTP $code）';
          return 'HTTP $code';
        case DioExceptionType.cancel:
          return '已取消';
        case DioExceptionType.connectionError:
          return '网络连接失败';
        case DioExceptionType.unknown:
          return _unknown(error.error);
      }
    }
    if (error is SocketException) return '网络已断开';
    if (error is FileSystemException) return '写入文件失败（磁盘空间或权限不足）';
    if (error is TimeoutException) return '下载超时';
    if (error is StateError) return '下载校验失败，请重试';
    return '下载异常';
  }

  static String _unknown(Object? cause) {
    if (cause is SocketException) return '网络已断开';
    if (cause is FileSystemException) return '写入文件失败（磁盘空间或权限不足）';
    final text = cause?.toString() ?? '';
    if (text.contains('timed out') || text.contains('Timeout')) {
      return '网络超时';
    }
    return '网络异常';
  }

  /// 兜底截断，保证落库文案不会撑爆列表行。
  static String clamp(String text) =>
      text.length <= _maxLength ? text : '${text.substring(0, _maxLength)}…';
}
