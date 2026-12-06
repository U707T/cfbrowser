import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../download_service.dart';

/// 页面里收集离线快照素材的注入脚本（A3）。
///
/// 只读取当前文档与 `<img>` 地址，不点击、不滚动、不发请求；动态内容
/// （无限滚动、展开后的懒加载）不会被继续拉取，因此保存的是「静态快照」。
const String offlineSnapshotCollectScript = r'''
(function () {
  try {
    var images = [];
    var seen = {};
    var list = document.images || [];
    for (var i = 0; i < list.length; i++) {
      var src = list[i].currentSrc || list[i].src || '';
      if (!src) continue;
      if (src.indexOf('http:') !== 0 && src.indexOf('https:') !== 0) continue;
      if (seen[src]) continue;
      seen[src] = 1;
      images.push(src);
    }
    return {
      html: document.documentElement ? document.documentElement.outerHTML : '',
      title: document.title || '',
      url: location.href,
      images: images
    };
  } catch (e) {
    return {error: String(e), html: '', title: '', url: location.href, images: []};
  }
})();
''';

/// 已成功抓取的一张图片或样式资源。
@immutable
class SnapshotAsset {
  const SnapshotAsset({
    required this.url,
    required this.path,
    required this.bytes,
  });

  /// 原始远端地址（用于在 HTML 中替换）。
  final String url;

  /// zip 内的相对路径，如 `assets/image_000.png`。
  final String path;

  final Uint8List bytes;
}

/// 打包完成的离线快照。
@immutable
class OfflineSnapshot {
  const OfflineSnapshot({
    required this.fileName,
    required this.bytes,
    required this.assetCount,
    required this.missingAssetCount,
    required this.savedAt,
  });

  final String fileName;
  final Uint8List bytes;
  final int assetCount;

  /// 抓取失败/超限被跳过的资源数（快照里保留原始远端地址）。
  final int missingAssetCount;
  final DateTime savedAt;

  int get totalBytes => bytes.length;
}

/// 离线快照打包器（A3，纯函数，便于单测）。
///
/// zip 结构：
/// - `index.html`：改写 `<img src>` 为 `assets/...` 并插入「静态快照」提示条；
/// - `meta.json`：来源地址、标题、保存时间、资源数量；
/// - `assets/*`：已抓取的图片字节。
class OfflineSnapshotBuilder {
  const OfflineSnapshotBuilder._();

  static const int maxAssetBytes = 6 * 1024 * 1024;
  static const int maxTotalAssetBytes = 60 * 1024 * 1024;

  static OfflineSnapshot build({
    required String url,
    required String html,
    required String title,
    required List<SnapshotAsset> assets,
    required DateTime savedAt,
    int missingAssetCount = 0,
  }) {
    var rewritten = html;
    for (final asset in assets) {
      final relative = asset.path;
      // outerHTML 里属性值会把 & 转义成 &amp;，两种形式都要替换。
      final escaped = asset.url.replaceAll('&', '&amp;');
      if (escaped != asset.url) {
        rewritten = rewritten.replaceAll(escaped, relative);
      }
      rewritten = rewritten.replaceAll(asset.url, relative);
    }

    rewritten = _insertBanner(
      rewritten,
      _bannerHtml(savedAt: savedAt, missingAssetCount: missingAssetCount),
    );

    final archive = Archive();
    archive.addFile(ArchiveFile.bytes('index.html', utf8.encode(rewritten)));
    archive.addFile(
      ArchiveFile.bytes(
        'meta.json',
        utf8.encode(
          jsonEncode(<String, Object?>{
            'format': 'cfbrowser-offline-snapshot',
            'url': url,
            'title': title,
            'savedAt': savedAt.toIso8601String(),
            'assetCount': assets.length,
            'missingAssetCount': missingAssetCount,
          }),
        ),
      ),
    );
    for (final asset in assets) {
      archive.addFile(ArchiveFile.bytes(asset.path, asset.bytes));
    }

    final encoded = ZipEncoder().encode(archive);
    return OfflineSnapshot(
      fileName: suggestFileName(title: title, url: url, savedAt: savedAt),
      bytes: Uint8List.fromList(encoded),
      assetCount: assets.length,
      missingAssetCount: missingAssetCount,
      savedAt: savedAt,
    );
  }

  /// 生成文件名：`离线快照_<标题>_<yyyyMMdd_HHmmss>.zip`。
  static String suggestFileName({
    required String title,
    required String url,
    required DateTime savedAt,
  }) {
    var base = title.trim();
    if (base.isEmpty) {
      base = Uri.tryParse(url)?.host ?? 'page';
    }
    base = base
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (base.length > 40) base = base.substring(0, 40).trim();
    if (base.isEmpty) base = 'page';
    String two(int value) => value.toString().padLeft(2, '0');
    final stamp =
        '${savedAt.year}${two(savedAt.month)}${two(savedAt.day)}_'
        '${two(savedAt.hour)}${two(savedAt.minute)}${two(savedAt.second)}';
    return '离线快照_${base}_$stamp.zip';
  }

  static String _bannerHtml({
    required DateTime savedAt,
    required int missingAssetCount,
  }) {
    String two(int value) => value.toString().padLeft(2, '0');
    final time =
        '${savedAt.year}-${two(savedAt.month)}-${two(savedAt.day)} '
        '${two(savedAt.hour)}:${two(savedAt.minute)}';
    final missing = missingAssetCount > 0
        ? '；$missingAssetCount 个资源未抓到，仍指向原地址'
        : '';
    return '\n<div id="cfbrowser-offline-snapshot-banner" style="position:fixed;'
        'left:0;right:0;top:0;z-index:2147483647;padding:6px 10px;'
        'font:12px/1.5 sans-serif;background:rgba(0,0,0,0.78);color:#fff;'
        'text-align:center;">cfbrowser 静态快照 · $time · '
        '动态内容与交互不可用$missing</div>\n';
  }

  /// 插到 `<body>` 之后；没有 body 就放到文档最前面，保证提示可见。
  static String _insertBanner(String html, String banner) {
    final body = RegExp(r'<body[^>]*>', caseSensitive: false).firstMatch(html);
    if (body != null) {
      return html.substring(0, body.end) + banner + html.substring(body.end);
    }
    return banner + html;
  }
}

/// 保存结果。
@immutable
class OfflineSnapshotSaveResult {
  const OfflineSnapshotSaveResult({
    required this.savePath,
    required this.fileName,
    required this.bytes,
    required this.assetCount,
    required this.missingAssetCount,
  });

  final String savePath;
  final String fileName;
  final int bytes;
  final int assetCount;
  final int missingAssetCount;
}

/// 抓取页面素材并落盘为 zip 快照（A3）。
class OfflineSnapshotService {
  const OfflineSnapshotService._();

  /// 单页最多抓取的图片数：避免长帖一次发几十 MB 请求。
  static const int maxImages = 60;

  /// 并发抓取数：与分段下载的并发取向一致，别把本地网关压满。
  static const int _fetchConcurrency = 3;

  /// 抓取图片并写入下载目录。
  ///
  /// [fetch] 默认走 [DownloadService.fetchBytesForSnapshot]（继承代理/Cookie/
  /// 网络设置）；测试可注入假抓取。返回 null 表示没有可保存的 HTML。
  static Future<OfflineSnapshotSaveResult?> save({
    required String url,
    required String title,
    required String html,
    required Iterable<String> imageUrls,
    Future<Uint8List?> Function(String imageUrl)? fetch,
    Directory? directory,
  }) async {
    if (html.trim().isEmpty) return null;

    final unique = <String>[];
    final seen = <String>{};
    for (final raw in imageUrls) {
      final candidate = raw.trim();
      if (candidate.isEmpty || !seen.add(candidate)) continue;
      final scheme = Uri.tryParse(candidate)?.scheme.toLowerCase();
      if (scheme != 'http' && scheme != 'https') continue;
      unique.add(candidate);
      if (unique.length >= maxImages) break;
    }

    final fetcher = fetch ?? DownloadService.instance.fetchBytesForSnapshot;
    final assets = <SnapshotAsset>[];
    var totalBytes = 0;
    var missing = 0;

    for (var start = 0; start < unique.length; start += _fetchConcurrency) {
      final end = min(start + _fetchConcurrency, unique.length);
      final chunk = unique.sublist(start, end);
      final fetched = await Future.wait<Uint8List?>(
        chunk.map((imageUrl) => _fetchQuietly(fetcher, imageUrl)),
      );
      for (var i = 0; i < chunk.length; i++) {
        final bytes = fetched[i];
        if (bytes == null || bytes.isEmpty) {
          missing++;
          continue;
        }
        if (bytes.length > OfflineSnapshotBuilder.maxAssetBytes ||
            totalBytes + bytes.length >
                OfflineSnapshotBuilder.maxTotalAssetBytes) {
          missing++;
          continue;
        }
        totalBytes += bytes.length;
        final path =
            'assets/image_${assets.length.toString().padLeft(3, '0')}'
            '${_extensionFor(chunk[i])}';
        assets.add(SnapshotAsset(url: chunk[i], path: path, bytes: bytes));
      }
    }

    final snapshot = OfflineSnapshotBuilder.build(
      url: url,
      html: html,
      title: title,
      assets: assets,
      savedAt: DateTime.now(),
      missingAssetCount: missing,
    );

    final targetDirectory =
        directory ?? await DownloadService.resolveDownloadDirectory();
    final reservation = DownloadService.reserveAvailableDownload(
      directory: targetDirectory,
      fileName: snapshot.fileName,
    );
    try {
      await File(reservation.temporaryPath)
          .writeAsBytes(snapshot.bytes, flush: true);
      await reservation.commit();
    } catch (_) {
      await reservation.release();
      rethrow;
    }

    return OfflineSnapshotSaveResult(
      savePath: reservation.savePath,
      fileName: p.basename(reservation.savePath),
      bytes: snapshot.totalBytes,
      assetCount: snapshot.assetCount,
      missingAssetCount: snapshot.missingAssetCount,
    );
  }

  static Future<Uint8List?> _fetchQuietly(
    Future<Uint8List?> Function(String) fetch,
    String url,
  ) async {
    try {
      return await fetch(url);
    } catch (error) {
      debugPrint('[OfflineSnapshot] 抓取资源失败: $error');
      return null;
    }
  }

  static String _extensionFor(String url) {
    const allowed = <String>{
      'png',
      'jpg',
      'jpeg',
      'gif',
      'webp',
      'svg',
      'ico',
      'bmp',
      'avif',
    };
    final segments = Uri.tryParse(url)?.pathSegments ?? const <String>[];
    if (segments.isEmpty) return '.img';
    final last = segments.last;
    final dot = last.lastIndexOf('.');
    if (dot < 0 || dot == last.length - 1) return '.img';
    final extension = last.substring(dot + 1).toLowerCase();
    return allowed.contains(extension) ? '.$extension' : '.img';
  }
}
