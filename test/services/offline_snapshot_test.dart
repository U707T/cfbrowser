import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cfbrowser/services/browser/offline_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OfflineSnapshotBuilder', () {
    test('相对图片与 base 被正确改写，静态快照不再执行原网页脚本', () {
      final snapshot = OfflineSnapshotBuilder.build(
        url: 'https://example.com/pages/a',
        html:
            '<html><head><base href="/img/"><script>alert(1)</script></head>'
            '<body onload="alert(2)"><img src="a.png" srcset="b.png 2x">'
            '<a href="../next">下一页</a><iframe src="https://example.com"></iframe></body></html>',
        title: 'test',
        assets: [
          SnapshotAsset(
            url: 'https://example.com/img/a.png',
            path: 'assets/a.png',
            bytes: Uint8List.fromList([1]),
          ),
        ],
        savedAt: DateTime(2026, 12, 7),
      );
      final html = utf8.decode(
        ZipDecoder()
            .decodeBytes(snapshot.bytes)
            .findFile('index.html')!
            .content,
      );
      expect(html, contains('src="assets/a.png"'));
      expect(html, contains('href="https://example.com/next"'));
      expect(html, isNot(contains('<base')));
      expect(html, isNot(contains('<script')));
      expect(html, isNot(contains('onload=')));
      expect(html, isNot(contains('srcset=')));
      expect(html, isNot(contains('<iframe')));
      expect(html, contains('Content-Security-Policy'));
    });
    test('改写图片地址、插入静态快照提示并写入 meta/资源', () {
      final snapshot = OfflineSnapshotBuilder.build(
        url: 'https://example.com/t/1',
        html:
            '<html><head><title>x</title></head><body>'
            '<img src="https://cdn.example.com/a.png?x=1&amp;y=2">'
            '<img src="https://cdn.example.com/missing.png">'
            '</body></html>',
        title: '示例 页面',
        assets: [
          SnapshotAsset(
            url: 'https://cdn.example.com/a.png?x=1&y=2',
            path: 'assets/image_000.png',
            bytes: Uint8List.fromList([1, 2, 3]),
          ),
        ],
        savedAt: DateTime(2026, 12, 6, 10, 30, 5),
        missingAssetCount: 1,
      );

      expect(snapshot.fileName, contains('离线快照_'));
      expect(snapshot.fileName, endsWith('.zip'));
      expect(snapshot.assetCount, 1);

      final archive = ZipDecoder().decodeBytes(snapshot.bytes);
      final index = archive.findFile('index.html');
      expect(index, isNotNull);
      final html = utf8.decode(index!.content);
      expect(html, contains('assets/image_000.png'));
      expect(html, isNot(contains('cdn.example.com/a.png')));
      // 抓取失败的资源保留原地址，并计数提示。
      expect(html, contains('https://cdn.example.com/missing.png'));
      expect(html, contains('静态快照'));
      expect(html, contains('1 个资源未抓到'));

      final metaFile = archive.findFile('meta.json');
      expect(metaFile, isNotNull);
      final meta = jsonDecode(utf8.decode(metaFile!.content)) as Map;
      expect(meta['url'], 'https://example.com/t/1');
      expect(meta['assetCount'], 1);
      expect(meta['missingAssetCount'], 1);

      final asset = archive.findFile('assets/image_000.png');
      expect(asset, isNotNull);
      expect(asset!.content, [1, 2, 3]);
    });

    test('原页面非 UTF-8 编码声明被替换为 utf-8', () {
      final snapshot = OfflineSnapshotBuilder.build(
        url: 'https://example.com/gbk',
        html:
            '<html><head><meta charset="gbk"><title>中文</title></head>'
            '<body><p>正文</p></body></html>',
        title: '中文',
        assets: const [],
        savedAt: DateTime(2026, 12, 9),
      );
      final html = utf8.decode(
        ZipDecoder()
            .decodeBytes(snapshot.bytes)
            .findFile('index.html')!
            .content,
      );

      expect(html, contains('charset="utf-8"'));
      expect(html.toLowerCase(), isNot(contains('charset="gbk"')));
      expect(html, contains('正文'));
    });

    test('文件名非法字符被替换且长度受限', () {
      final name = OfflineSnapshotBuilder.suggestFileName(
        title: 'a/b:c*d?e"f<g>h|i\\j 很长的标题很长的标题很长的标题很长的标题',
        url: 'https://example.com/',
        savedAt: DateTime(2026, 1, 2, 3, 4, 5),
      );

      expect(name, startsWith('离线快照_'));
      expect(name, isNot(contains('/')));
      expect(name, isNot(contains(':')));
      expect(name, contains('20260102_030405'));
      expect(name.length, lessThan(80));
    });
  });

  group('OfflineSnapshotService.save', () {
    test('抓取成功/失败分类落盘，data URL 被跳过', () async {
      final directory = await Directory.systemTemp.createTemp(
        'cfbrowser_snapshot_',
      );
      addTearDown(() => directory.delete(recursive: true));
      final fetched = <String>[];

      final result = await OfflineSnapshotService.save(
        url: 'https://example.com/t/1',
        title: '标题',
        html:
            '<html><body>'
            '<img src="https://img.example.com/a.jpg">'
            '<img src="https://img.example.com/b.jpg">'
            '</body></html>',
        imageUrls: const [
          'https://img.example.com/a.jpg',
          'https://img.example.com/a.jpg',
          'https://img.example.com/b.jpg',
          'data:image/png;base64,AAAA',
        ],
        fetch: (url) async {
          fetched.add(url);
          if (url.endsWith('b.jpg')) return null;
          return Uint8List.fromList([9, 8, 7]);
        },
        directory: directory,
      );

      expect(result, isNotNull);
      expect(fetched, hasLength(2), reason: '重复地址/data URL 不应抓取');
      expect(result!.assetCount, 1);
      expect(result.missingAssetCount, 1);
      expect(File(result.savePath).existsSync(), isTrue);
      final bytes = await File(result.savePath).readAsBytes();
      expect(bytes, isNotEmpty);
      final archive = ZipDecoder().decodeBytes(bytes);
      expect(archive.findFile('index.html'), isNotNull);
    });

    test('HTML 为空时返回 null', () async {
      final result = await OfflineSnapshotService.save(
        url: 'https://example.com',
        title: '',
        html: '   ',
        imageUrls: const [],
        fetch: (_) async => null,
      );
      expect(result, isNull);
    });
  });
}
