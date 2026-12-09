import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../download_service.dart';

/// 页面里收集离线快照素材的注入脚本（A3）。
///
/// 只读取当前文档与 `<img>` 地址，不点击、不滚动、不发请求；动态内容
/// （无限滚动、展开后的懒加载）不会被继续拉取，因此保存的是「静态快照」。
const String offlineSnapshotCollectScript = r'''
(function () {
  try {
    var images = [];
    var clone = document.documentElement.cloneNode(true);
    var copiedImages = clone.querySelectorAll('img');
    var seen = {};
    var list = document.images || [];
    for (var i = 0; i < list.length; i++) {
      var src = list[i].currentSrc || list[i].src || '';
      if (copiedImages[i]) {
        copiedImages[i].setAttribute('src', src);
        copiedImages[i].removeAttribute('srcset');
        copiedImages[i].removeAttribute('loading');
      }
      if (!src) continue;
      if (src.indexOf('http:') !== 0 && src.indexOf('https:') !== 0) continue;
      if (seen[src]) continue;
      seen[src] = 1;
      images.push(src);
    }
    return {
      html: clone.outerHTML,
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
    final prepared = prepare(
      url: url,
      html: html,
      title: title,
      assets: assets,
      savedAt: savedAt,
      missingAssetCount: missingAssetCount,
    );
    final archive = Archive();
    archive.addFile(
      ArchiveFile.bytes('index.html', utf8.encode(prepared.html)),
    );
    archive.addFile(
      ArchiveFile.bytes('meta.json', utf8.encode(prepared.metaJson)),
    );
    for (final asset in assets) {
      archive.addFile(ArchiveFile.bytes(asset.path, asset.bytes));
    }

    final encoded = ZipEncoder().encode(archive);
    return OfflineSnapshot(
      fileName: prepared.fileName,
      bytes: Uint8List.fromList(encoded),
      assetCount: assets.length,
      missingAssetCount: missingAssetCount,
      savedAt: savedAt,
    );
  }

  /// 生成快照文件名、改写后的 HTML 与 meta.json，不做 zip 编码。
  ///
  /// 保存到磁盘时直接用 [ZipFileEncoder] 写临时文件，省掉「内存里再编码
  /// 一份完整 zip」的峰值内存（QA-6）；单测仍可用 [build] 拿到内存字节。
  static ({String fileName, String html, String metaJson}) prepare({
    required String url,
    required String html,
    required String title,
    required List<SnapshotAsset> assets,
    required DateTime savedAt,
    int missingAssetCount = 0,
  }) {
    final document = html_parser.parse(html);
    final source = Uri.parse(url);
    final originalBase = document
        .querySelector('base[href]')
        ?.attributes['href'];
    final base = originalBase == null ? source : source.resolve(originalBase);
    final byUrl = {for (final asset in assets) asset.url: asset.path};
    for (final node in document.querySelectorAll(
      'script,iframe,object,embed,base,link,meta[http-equiv],meta[charset]',
    )) {
      node.remove();
    }
    for (final node in document.querySelectorAll('*')) {
      node.attributes.removeWhere(
        (key, _) => key.toString().toLowerCase().startsWith('on'),
      );
      node.attributes.remove('srcset');
      if (node.localName == 'img') {
        final src = node.attributes['src'];
        if (src != null) {
          final resolved = base.resolve(src).toString();
          node.attributes['src'] = byUrl[resolved] ?? resolved;
        }
        node.attributes.remove('loading');
      }
      if (node.localName == 'a') {
        final href = node.attributes['href'];
        if (href != null && !href.startsWith('#')) {
          final resolved = base.resolve(href);
          if (resolved.scheme == 'http' || resolved.scheme == 'https') {
            node.attributes['href'] = resolved.toString();
          } else {
            node.attributes.remove('href');
          }
        }
      }
    }
    // 快照打开后不执行脚本、不提交表单、不自动向原站请求，缺图保留地址但禁载。
    // 文件统一按 UTF-8 写入，原页面的 gbk/gb2312 声明必须替换掉，否则中文乱码。
    final charset = dom.Element.tag('meta')..attributes['charset'] = 'utf-8';
    final csp = dom.Element.tag('meta')
      ..attributes['http-equiv'] = 'Content-Security-Policy'
      ..attributes['content'] =
          "default-src 'none'; img-src 'self' data:; "
          "style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'";
    final head = document.head;
    if (head != null) {
      head.nodes.insert(0, csp);
      head.nodes.insert(0, charset);
    } else {
      // 没有 head 的碎片页：显式建一个，否则 CSP/编码声明都会丢。
      final created = dom.Element.tag('head')
        ..nodes.add(charset)
        ..nodes.add(csp);
      document.nodes.insert(0, created);
    }
    var rewritten = document.outerHtml;

    rewritten = _insertBanner(
      rewritten,
      _bannerHtml(savedAt: savedAt, missingAssetCount: missingAssetCount),
    );

    return (
      fileName: suggestFileName(title: title, url: url, savedAt: savedAt),
      html: rewritten,
      metaJson: jsonEncode(<String, Object?>{
        'format': 'cfbrowser-offline-snapshot',
        'url': url,
        'title': title,
        'savedAt': savedAt.toIso8601String(),
        'assetCount': assets.length,
        'missingAssetCount': missingAssetCount,
      }),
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
        ? '；$missingAssetCount 个资源未抓到，离线时不显示'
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
    var missing = 0;
    for (final raw in imageUrls) {
      final candidate = raw.trim();
      if (candidate.isEmpty || !seen.add(candidate)) continue;
      final scheme = Uri.tryParse(candidate)?.scheme.toLowerCase();
      if (scheme != 'http' && scheme != 'https') continue;
      if (unique.length >= maxImages) {
        missing++;
      } else {
        unique.add(candidate);
      }
    }

    final fetcher = fetch ?? DownloadService.instance.fetchBytesForSnapshot;
    final assets = <SnapshotAsset>[];
    var totalBytes = 0;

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

    final prepared = OfflineSnapshotBuilder.prepare(
      url: url,
      html: html,
      title: title,
      assets: assets,
      savedAt: DateTime.now(),
      missingAssetCount: missing,
    );

    final targetDirectory =
        directory ?? await DownloadService.resolveDownloadDirectory();
    if (directory == null)
      await DownloadService.instance.sweepStaleDownloadFiles();
    final reservation = DownloadService.reserveAvailableDownload(
      directory: targetDirectory,
      fileName: prepared.fileName,
    );
    try {
      // 直接编码进预留的临时文件：assets 已经在内存里，这里不再额外生成
      // 一份同体积的 zip 字节（QA-6 的峰值内存主要来自这一步）。
      final encoder = ZipFileEncoder();
      encoder.create(reservation.temporaryPath);
      try {
        encoder.addArchiveFile(
          ArchiveFile.bytes('index.html', utf8.encode(prepared.html)),
        );
        encoder.addArchiveFile(
          ArchiveFile.bytes('meta.json', utf8.encode(prepared.metaJson)),
        );
        for (final asset in assets) {
          encoder.addArchiveFile(ArchiveFile.bytes(asset.path, asset.bytes));
        }
      } catch (_) {
        // 已经写了一半的 zip 没有保留价值，关闭流后再交给 release 清理。
        try {
          await encoder.close();
        } catch (_) {}
        rethrow;
      }
      await encoder.close();
      final size = await File(reservation.temporaryPath).length();
      await reservation.commit();

      return OfflineSnapshotSaveResult(
        savePath: reservation.savePath,
        fileName: p.basename(reservation.savePath),
        bytes: size,
        assetCount: assets.length,
        missingAssetCount: missing,
      );
    } catch (_) {
      await reservation.release();
      rethrow;
    }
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
