import 'package:cfbrowser/models/download_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DownloadItem sample({
    DownloadItemStatus status = DownloadItemStatus.paused,
    String? temporaryPath = '/tmp/.fluxdo-download-abc.part',
    int receivedBytes = 1024,
  }) {
    return DownloadItem(
      id: 'id-1',
      url: 'https://example.com/a.zip',
      fileName: 'a.zip',
      savePath: '/tmp/a.zip',
      fileSize: 8192,
      createdAt: DateTime(2026, 12, 9),
      status: status,
      progress: 0.125,
      temporaryPath: temporaryPath,
      receivedBytes: receivedBytes,
    );
  }

  test('暂停信息随记录持久化并可读回', () {
    final restored = DownloadItem.fromJson(sample().toJson());

    expect(restored.status, DownloadItemStatus.paused);
    expect(restored.temporaryPath, '/tmp/.fluxdo-download-abc.part');
    expect(restored.receivedBytes, 1024);
    expect(restored.canResume, isTrue);
  });

  test('缺少临时文件的暂停记录不能续传', () {
    final restored = DownloadItem.fromJson(
      sample(temporaryPath: null, receivedBytes: 0).toJson(),
    );

    expect(restored.canResume, isFalse);
  });

  test('完成记录即使有字节数也不算可续传', () {
    final restored = DownloadItem.fromJson(
      sample(status: DownloadItemStatus.completed).toJson(),
    );

    expect(restored.canResume, isFalse);
  });

  test('copyWith 保留续传字段，未指定时不丢', () {
    final updated = sample().copyWith(progress: 0.5);

    expect(updated.temporaryPath, '/tmp/.fluxdo-download-abc.part');
    expect(updated.receivedBytes, 1024);
  });

  test('暂停得太早（0 字节）时不能续传，调用方应改为重新下载', () {
    final restored = DownloadItem.fromJson(
      sample(receivedBytes: 0).toJson(),
    );

    expect(restored.status, DownloadItemStatus.paused);
    expect(restored.canResume, isFalse);
  });
}
