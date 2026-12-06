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

Future<DownloadNotifier> _notifierWith(
  List<Map<String, dynamic>> items,
) async {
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
    });

    test('单条坏记录只跳过自己，不清空整表（🔵4）', () async {
      final notifier = await _notifierWith([
        _itemJson(id: 'good', savePath: 'good.pdf'),
        {'id': 'broken'}, // 缺字段的坏记录
      ]);

      expect(notifier.state.single.id, 'good');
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

    test('命中 id 时只删自己的记录与文件', () async {
      final fileA = File(p.join(dir.path, 'a.pdf'))..writeAsStringSync('a');
      final fileB = File(p.join(dir.path, 'b.pdf'))..writeAsStringSync('b');
      final notifier = await _notifierWith([
        _itemJson(id: 'a', savePath: fileA.path),
        _itemJson(id: 'b', savePath: fileB.path),
      ]);

      notifier.removeById('a');

      expect(notifier.state.single.id, 'b');
      expect(fileA.existsSync(), isFalse);
      expect(fileB.existsSync(), isTrue);
    });
  });
}
