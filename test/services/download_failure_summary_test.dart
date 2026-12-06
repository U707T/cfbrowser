import 'dart:async';
import 'dart:io';

import 'package:cfbrowser/services/download/download_failure_summary.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DownloadFailureSummary', () {
    test('超时/连接/证书按类型归类', () {
      DioException error(DioExceptionType type) => DioException(
        requestOptions: RequestOptions(path: 'https://example.com/a.zip'),
        type: type,
      );

      expect(
        DownloadFailureSummary.describe(
          error(DioExceptionType.connectionTimeout),
        ),
        '连接超时',
      );
      expect(
        DownloadFailureSummary.describe(error(DioExceptionType.receiveTimeout)),
        '接收超时',
      );
      expect(
        DownloadFailureSummary.describe(
          error(DioExceptionType.connectionError),
        ),
        '网络连接失败',
      );
      expect(
        DownloadFailureSummary.describe(error(DioExceptionType.badCertificate)),
        '证书校验失败',
      );
    });

    test('HTTP 状态码给出可读原因', () {
      DioException httpError(int code) => DioException(
        requestOptions: RequestOptions(path: 'https://example.com/a.zip'),
        type: DioExceptionType.badResponse,
        response: Response<void>(
          requestOptions: RequestOptions(path: 'https://example.com/a.zip'),
          statusCode: code,
        ),
      );

      expect(DownloadFailureSummary.describe(httpError(404)), contains('404'));
      expect(DownloadFailureSummary.describe(httpError(503)), contains('503'));
    });

    test('文案不包含 URL 与请求头（脱敏）', () {
      final error = DioException(
        requestOptions: RequestOptions(
          path: 'https://secret.example.com/private/a.zip?token=abc',
          headers: const {'Authorization': 'Bearer secret'},
        ),
        type: DioExceptionType.unknown,
        error: 'unexpected uri=https://secret.example.com/private',
      );

      final summary = DownloadFailureSummary.describe(error);
      expect(summary, isNot(contains('secret')));
      expect(summary, isNot(contains('http')));
      expect(summary, isNot(contains('token')));
    });

    test('文件系统与取消场景', () {
      expect(
        DownloadFailureSummary.describe(
          const FileSystemException('磁盘满了', '/tmp/a'),
        ),
        contains('磁盘'),
      );
      expect(
        DownloadFailureSummary.describe(
          DioException(
            requestOptions: RequestOptions(path: 'https://example.com/a'),
            type: DioExceptionType.cancel,
          ),
        ),
        '已取消',
      );
      expect(DownloadFailureSummary.describe(TimeoutException('慢了')), '下载超时');
    });
  });
}
