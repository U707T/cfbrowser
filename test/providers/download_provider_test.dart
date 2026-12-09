import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cfbrowser/models/download_item.dart';
import 'package:cfbrowser/providers/download_provider.dart';

Map<String, dynamic> _itemJson({
  required String id,
  required String savePath,
  String status = 'completed',
  double progress = 1,
}) {
  return {
    'id': id,
    'url': 'https://example.com/$id',
    'fileName': p.basename(savePath),
    'savePath': savePath,
    'fileSize': 1,
    'createdAt': DateTime(2026, 1, 1).toIso8601String(),
    'status': status,
    'progress': progress,
    'mimeType': null,
  };
}

Future<DownloadNotifier> _notifierWith(List<Map<String, dynamic>> items) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('download_items', jsonEncode(items));
  return DownloadNotifier(prefs);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('下载记录启动期对账（02-1）', () {
    test('「下载中」记录改成失败并清零进度', () async {
      final notifier = await _notifierWith([
        _itemJson(
          id: 'interrupted',
          savePath: 'interrupted.pdf',
          status: 'downloading',
          progress: 0.4,
        ),
      ]);

      expect(notifier.state.single.status, DownloadItemStatus.failed);
      expect(notifier.state.single.progress, 0);
      // B2：中断原因也要落库，列表能告诉用户为什么失败。
      expect(notifier.state.single.error, isNotNull);
    });

    test('单条坏记录只跳过自己，不清空整表（🔵4）', () async {
      final notifier = await _notifierWith([
        _itemJson(id: 'good', savePath: 'good.pdf'),
        {'id': 'broken'}, // 缺字段的坏记录
      ]);

      expect(notifier.state.single.id, 'good');
      await Future<void>.delayed(Duration.zero);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('download_items_corrupt_backup'),
        prefs.getString('download_items'),
      );
    });

    test('整表 JSON 损坏：先备份原始串再当空表，避免被空表覆盖（🔵2）', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const corrupt = '[{"id": "x" 坏掉的 json';
      await prefs.setString('download_items', corrupt);

      final notifier = DownloadNotifier(prefs);
      await Future<void>.delayed(Duration.zero);

      expect(notifier.state, isEmpty);
      final backupKey = prefs
          .getKeys()
          .where((key) => key.startsWith('download_items_corrupt_'))
          .single;
      expect(prefs.getString(backupKey), corrupt);
      // 原始键位仍是坏数据，但备份已经保住了现场
      expect(prefs.getString('download_items'), corrupt);
    });
  });

  group('下载失败原因（B2）', () {
    test('error 字段随记录持久化并可再读出', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'download_items',
        jsonEncode([
          {
            ..._itemJson(
              id: 'failed',
              savePath: 'failed.pdf',
              status: 'failed',
            ),
            'error': '网络连接失败',
          },
        ]),
      );
      final notifier = DownloadNotifier(prefs);

      expect(notifier.state.single.error, '网络连接失败');
      final raw = prefs.getString('download_items');
      expect(raw, isNotNull);
      expect(raw, contains('网络连接失败'));
    });

    test('新增外部完成文件（离线快照）进入已完成列表', () async {
      final notifier = await _notifierWith([]);
      notifier.addCompletedFile(
        url: 'https://example.com/t/1',
        fileName: '快照.zip',
        savePath: '/tmp/快照.zip',
        fileSize: 1234,
        mimeType: 'application/zip',
      );

      expect(notifier.state.single.status, DownloadItemStatus.completed);
      expect(notifier.state.single.progress, 1);
      expect(notifier.state.single.fileName, '快照.zip');
      expect(notifier.state.single.error, isNull);
    });
  });

  group('removeById（02-4）', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('cfbrowser-download-test-');
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('找不到 id 时记录与文件都不变', () async {
      final fileA = File(p.join(dir.path, 'a.pdf'))..writeAsStringSync('a');
      final fileB = File(p.join(dir.path, 'b.pdf'))..writeAsStringSync('b');
      final notifier = await _notifierWith([
        _itemJson(id: 'a', savePath: fileA.path),
        _itemJson(id: 'b', savePath: fileB.path),
      ]);

      notifier.removeById('missing-id');

      expect(notifier.state.map((e) => e.id), ['a', 'b']);
      expect(fileA.existsSync(), isTrue);
      expect(fileB.existsSync(), isTrue);
    });

    test('移除记录保留本地文件', () async {
      final fileA = File(p.join(dir.path, 'a.pdf'))..writeAsStringSync('a');
      final fileB = File(p.join(dir.path, 'b.pdf'))..writeAsStringSync('b');
      final notifier = await _notifierWith([
        _itemJson(id: 'a', savePath: fileA.path),
        _itemJson(id: 'b', savePath: fileB.path),
      ]);

      notifier.removeById('a');

      expect(notifier.state.single.id, 'b');
      expect(fileA.existsSync(), isTrue);
      expect(fileB.existsSync(), isTrue);
    });
    test('取消不会把已完成记录改成失败', () async {
      final notifier = await _notifierWith([
        _itemJson(id: 'done', savePath: 'done.pdf'),
      ]);

      notifier.cancel('done');

      expect(notifier.state.single.status, DownloadItemStatus.completed);
      expect(notifier.state.single.error, isNull);
    });

    test('路径被新下载复用时只移除旧记录，不删新文件', () async {
      final file = File(p.join(dir.path, 'same.pdf'))
        ..writeAsStringSync('new content');
      // 旧记录完成于很久以前，文件修改时间已明显晚于它。
      final notifier = await _notifierWith([
        {
          ..._itemJson(id: 'old', savePath: file.path),
          'fileModifiedAt': DateTime(2020, 1, 1).toIso8601String(),
        },
      ]);

      await notifier.deleteFileAndRecord('old');

      expect(file.existsSync(), isTrue);
      expect(notifier.state, isEmpty);
    });

    test('取消暂停中的下载会清掉临时文件与记录', () async {
      final temp = File(p.join(dir.path, '.fluxdo-download-abc.part'))
        ..writeAsStringSync('partial');
      final placeholder = File(p.join(dir.path, 'paused.pdf'))
        ..writeAsStringSync(
          'fluxdo-reservation-0123456789abcdef0123456789abcdef',
        );
      final notifier = await _notifierWith([
        {
          ..._itemJson(id: 'paused', savePath: placeholder.path),
          'status': 'paused',
          'progress': 0.4,
          'temporaryPath': temp.path,
          'receivedBytes': 4,
        },
      ]);

      notifier.cancel('paused');
      // 清理是异步的，给它一个事件循环。
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(notifier.state, isEmpty);
      expect(temp.existsSync(), isFalse);
      expect(placeholder.existsSync(), isFalse);
    });

    test('清记录保留文件，显式删除只影响指定文件', () async {
      final a = File(p.join(dir.path, 'a.pdf'))..writeAsStringSync('a');
      final b = File(p.join(dir.path, 'b.pdf'))..writeAsStringSync('b');
      final notifier = await _notifierWith([
        _itemJson(id: 'a', savePath: a.path),
        _itemJson(id: 'b', savePath: b.path),
      ]);
      await notifier.deleteFileAndRecord('a');
      expect(a.existsSync(), isFalse);
      expect(b.existsSync(), isTrue);
      notifier.clearCompleted();
      expect(notifier.state, isEmpty);
      expect(b.existsSync(), isTrue);
    });
  });
}
