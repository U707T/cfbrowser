import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cfbrowser/services/download_service.dart';
import 'package:path/path.dart' as p;

void main() {
  group('DownloadService.resolveFileName', () {
    test('保留安全的建议文件名', () {
      expect(
        DownloadService.resolveFileName(
          'https://example.com/files/fallback.pdf',
          suggestedFilename: '报告 2026.pdf',
        ),
        '报告 2026.pdf',
      );
    });

    test('拒绝跨平台路径和保留设备名并回退到安全 URL 文件名', () {
      const unsafeNames = <String>[
        '../escape.txt',
        r'..\escape.txt',
        '/tmp/escape.txt',
        r'C:\temp\escape.txt',
        r'\\server\share\escape.txt',
        '.',
        '..',
        'NUL.txt',
        'bad:name.txt',
        'trailing.',
        'control\u0000.txt',
      ];

      for (final unsafeName in unsafeNames) {
        expect(
          DownloadService.resolveFileName(
            'https://example.com/files/safe.pdf',
            suggestedFilename: unsafeName,
          ),
          'safe.pdf',
          reason: unsafeName,
        );
      }
    });

    test('拒绝 URL 中解码后出现的跨平台路径分隔符', () {
      const unsafeUrls = <String>[
        'https://example.com/files/%2E%2E%2Fescape.txt',
        'https://example.com/files/%2E%2E%5Cescape.txt',
      ];

      for (final url in unsafeUrls) {
        expect(
          DownloadService.resolveFileName(url),
          matches(RegExp(r'^download_\d+$')),
          reason: url,
        );
      }
    });

    test('Content-Disposition 文件名仍在写入前经过安全检查', () {
      const header = "attachment; filename*=UTF-8''..%2Fescape.txt";
      final parsed = DownloadService.parseContentDisposition(header);

      expect(parsed, '../escape.txt');
      expect(
        DownloadService.resolveFileName(
          'https://example.com/files/safe.pdf',
          suggestedFilename: parsed,
        ),
        'safe.pdf',
      );
    });
  });

  group('DownloadService.resolveAvailableSavePath', () {
    late Directory downloadDirectory;

    setUp(() {
      downloadDirectory = Directory.systemTemp.createTempSync(
        'fluxdo-download-test-',
      );
    });

    tearDown(() {
      downloadDirectory.deleteSync(recursive: true);
    });

    test('目标始终是规范化下载目录的直接子项', () {
      final reservation = DownloadService.reserveAvailableDownload(
        directory: downloadDirectory,
        fileName: 'report.pdf',
      );
      addTearDown(reservation.release);
      final canonicalDirectory = downloadDirectory.resolveSymbolicLinksSync();

      expect(reservation.requestedFileName, 'report.pdf');
      expect(p.dirname(reservation.savePath), canonicalDirectory);
      expect(p.basename(reservation.savePath), 'report.pdf');
      expect(p.dirname(reservation.temporaryPath), canonicalDirectory);
    });

    test('拒绝未经解析器处理的危险文件名', () {
      expect(
        () => DownloadService.reserveAvailableDownload(
          directory: downloadDirectory,
          fileName: '../escape.txt',
        ),
        throwsArgumentError,
      );
    });

    test('已有路径不会被覆盖', () {
      final occupiedPath = p.join(downloadDirectory.path, 'report.pdf');
      File(occupiedPath).writeAsStringSync('existing');

      final reservation = DownloadService.reserveAvailableDownload(
        directory: downloadDirectory,
        fileName: 'report.pdf',
      );
      addTearDown(reservation.release);

      expect(p.basename(reservation.savePath), 'report (1).pdf');
      expect(
        p.dirname(reservation.savePath),
        downloadDirectory.resolveSymbolicLinksSync(),
      );
    });

    test('并发预留同名文件时获得不同路径', () async {
      final reservations = await Future.wait([
        Future(
          () => DownloadService.reserveAvailableDownload(
            directory: downloadDirectory,
            fileName: 'report.pdf',
          ),
        ),
        Future(
          () => DownloadService.reserveAvailableDownload(
            directory: downloadDirectory,
            fileName: 'report.pdf',
          ),
        ),
      ]);
      addTearDown(() async {
        for (final reservation in reservations) {
          await reservation.release();
        }
      });

      expect(
        reservations.map((reservation) => p.basename(reservation.savePath)),
        unorderedEquals(['report.pdf', 'report (1).pdf']),
      );
    });

    test('提交时不会跟随被替换的目标符号链接', () async {
      final outsideFile = File(
        p.join(downloadDirectory.parent.path, 'fluxdo-outside-target.txt'),
      )..writeAsStringSync('outside');
      addTearDown(() {
        if (outsideFile.existsSync()) outsideFile.deleteSync();
      });
      final reservation = DownloadService.reserveAvailableDownload(
        directory: downloadDirectory,
        fileName: 'report.pdf',
      );
      addTearDown(reservation.release);
      File(reservation.temporaryPath).writeAsStringSync('downloaded');

      File(reservation.savePath).deleteSync();
      Link(reservation.savePath).createSync(outsideFile.path);

      await reservation.commit();

      expect(outsideFile.readAsStringSync(), 'outside');
      expect(File(reservation.savePath).readAsStringSync(), 'downloaded');
      expect(
        FileSystemEntity.typeSync(reservation.savePath, followLinks: false),
        FileSystemEntityType.file,
      );
    }, skip: Platform.isWindows ? 'Windows 创建符号链接通常需要额外权限' : false);

    test('释放预留会清理占位文件和临时文件', () async {
      final reservation = DownloadService.reserveAvailableDownload(
        directory: downloadDirectory,
        fileName: 'report.pdf',
      );
      final savePath = reservation.savePath;
      final temporaryPath = reservation.temporaryPath;

      await reservation.release();

      expect(
        FileSystemEntity.typeSync(savePath),
        FileSystemEntityType.notFound,
      );
      expect(
        FileSystemEntity.typeSync(temporaryPath),
        FileSystemEntityType.notFound,
      );
    });

    test('释放预留不会删除后来写入目标路径的文件', () async {
      final reservation = DownloadService.reserveAvailableDownload(
        directory: downloadDirectory,
        fileName: 'report.pdf',
      );
      File(reservation.savePath).writeAsStringSync('other owner');

      await reservation.release();

      expect(File(reservation.savePath).readAsStringSync(), 'other owner');
      expect(
        FileSystemEntity.typeSync(reservation.temporaryPath),
        FileSystemEntityType.notFound,
      );
    });
  });

  group('DownloadService.sweepStaleDownloadFilesIn', () {
    late Directory downloadDirectory;

    setUp(() {
      downloadDirectory = Directory.systemTemp.createTempSync(
        'fluxdo-download-sweep-test-',
      );
    });

    tearDown(() {
      downloadDirectory.deleteSync(recursive: true);
    });

    test('只删本 App 的 .part 与内容为占位 marker 的文件，保留用户文件', () async {
      final temporary = File(
        p.join(
          downloadDirectory.path,
          '.fluxdo-download-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.part',
        ),
      )..writeAsStringSync('partial bytes');
      final placeholder = File(p.join(downloadDirectory.path, 'report.pdf'))
        ..writeAsStringSync(
          'fluxdo-reservation-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        );
      final userFile = File(p.join(downloadDirectory.path, 'keep.pdf'))
        ..writeAsStringSync('real content');
      final foreignPart = File(
        p.join(downloadDirectory.path, 'other-program.part'),
      )..writeAsStringSync('x');

      final removed = await DownloadService.sweepStaleDownloadFilesIn(
        downloadDirectory,
      );

      expect(removed, 2);
      expect(temporary.existsSync(), isFalse);
      expect(placeholder.existsSync(), isFalse);
      // 内容不像占位文件的同名普通文件、以及别的程序的 .part 都不能删。
      expect(userFile.existsSync(), isTrue);
      expect(foreignPart.existsSync(), isTrue);
    });

    test('启动清理跳过当前进程正在下载的预留文件', () async {
      final active = DownloadService.reserveAvailableDownload(
        directory: downloadDirectory,
        fileName: 'active.pdf',
      );
      addTearDown(active.release);
      expect(
        await DownloadService.sweepStaleDownloadFilesIn(downloadDirectory),
        0,
      );
      expect(File(active.savePath).existsSync(), isTrue);
      expect(File(active.temporaryPath).existsSync(), isTrue);
    });

    test('仅有相同前缀的用户文件不会被当成占位文件删除', () async {
      final user = File(p.join(downloadDirectory.path, 'note.txt'))
        ..writeAsStringSync('fluxdo-reservation-this is a note');
      expect(
        await DownloadService.sweepStaleDownloadFilesIn(downloadDirectory),
        0,
      );
      expect(user.existsSync(), isTrue);
    });

    test('占位文件只按内容判断，不按文件名删除', () async {
      final sameNameButReal = File(
        p.join(downloadDirectory.path, 'fluxdo-reservation-real.pdf'),
      )..writeAsStringSync('actual downloaded content');

      final removed = await DownloadService.sweepStaleDownloadFilesIn(
        downloadDirectory,
      );

      expect(removed, 0);
      expect(sameNameButReal.existsSync(), isTrue);
    });
  });

  group('DownloadService.resumeStartFor', () {
    test('本地临时文件长度与记录一致时从该位置续传', () {
      expect(
        DownloadService.resumeStartFor(receivedBytes: 1024, localLength: 1024),
        1024,
      );
    });

    test('长度不一致时放弃续传，改为从头下载', () {
      expect(
        DownloadService.resumeStartFor(receivedBytes: 1024, localLength: 512),
        isNull,
      );
      expect(
        DownloadService.resumeStartFor(receivedBytes: 1024, localLength: 2048),
        isNull,
      );
    });

    test('没有临时文件或没有已下载字节时都不带 Range', () {
      expect(
        DownloadService.resumeStartFor(receivedBytes: 1024, localLength: null),
        isNull,
      );
      expect(
        DownloadService.resumeStartFor(receivedBytes: 0, localLength: 0),
        isNull,
      );
      expect(
        DownloadService.resumeStartFor(receivedBytes: -1, localLength: -1),
        isNull,
      );
    });
  });
}
