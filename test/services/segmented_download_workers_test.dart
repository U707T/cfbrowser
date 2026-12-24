import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cfbrowser/services/download/segmented_download.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// 回归测试：分段全部派发完、仍有 worker 在下载时，自适应循环补员
/// （_ensureWorkers）不能在主 isolate 里同步空转，下载必须能正常收尾。
///
/// 修复前的触发条件：全部 12 段已派发，快分段都写完后只剩最后一段在慢速
/// 下载，此时 _activeWorkers(1) < _targetWorkers(2)；自适应循环每 2 秒调用
/// _ensureWorkers，新起的 worker 在第一个 await 之前就走到 break/finally 把
/// _activeWorkers 减回去，while 条件恒成立形成同步死循环。这个测试在修复前
/// 会一直卡住（不是普通断言失败）。
void main() {
  test('所有分段派发完仍有 worker 在跑时，补员不会卡死且下载正常收尾', () async {
    const total = 8 * 1024 * 1024;
    final content = Uint8List.fromList(
      List<int>.generate(total, (index) => index % 251),
    );
    final plan = SegmentedDownloadPlan.forTotal(total);
    // 8 MB 文件：12 个约 683 KB 的分段，初始 2 路、上限 3 路；最后一段故意
    // 慢速发送，让它在自适应循环的第一次采样（2 秒）之后才结束。
    final slowSegmentStart = plan.segments.last.start;
    final slowSegmentSeen = Completer<void>();

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.headers.set(HttpHeaders.etagHeader, '"v1"');
      final range = request.headers.value(HttpHeaders.rangeHeader);
      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range ?? '');
      if (match == null) {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentLength = content.length;
        request.response.add(content);
        await request.response.close();
        return;
      }
      final start = int.parse(match.group(1)!);
      final end = int.parse(match.group(2)!);
      final slice = content.sublist(start, end + 1);
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${content.length}',
      );
      request.response.headers.contentLength = slice.length;
      if (start == slowSegmentStart) {
        if (!slowSegmentSeen.isCompleted) slowSegmentSeen.complete();
        // 分块慢发：总耗时约 4 秒，跨过 2 秒采样点，同时每 400 ms 有写入，
        // 不会触发 45 秒停滞看门狗。
        const chunkSize = 64 * 1024;
        for (var offset = 0; offset < slice.length; offset += chunkSize) {
          final stop = offset + chunkSize < slice.length
              ? offset + chunkSize
              : slice.length;
          request.response.add(slice.sublist(offset, stop));
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 400));
        }
      } else {
        // 其余分段快速返回，保证 2 秒采样前所有分段都已派发。
        await Future<void>.delayed(const Duration(milliseconds: 20));
        request.response.add(slice);
      }
      await request.response.close();
    });

    final directory = await Directory.systemTemp.createTemp(
      'segmented_workers_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final target = File('${directory.path}/download.part');

    final downloader = SegmentedDownloader(
      dio: Dio(),
      url: 'http://${server.address.address}:${server.port}/file',
      temporaryPath: target.path,
      onProgress: (_, _) {},
    );

    await downloader.download();

    expect(slowSegmentSeen.isCompleted, isTrue);
    expect(await target.readAsBytes(), content);
  });
}
