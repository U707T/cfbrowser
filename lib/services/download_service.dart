import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'download/download_sweep_notice.dart';
import 'download/segmented_download.dart';
import 'network/discourse_dio.dart';
import '../utils/app_data_dir.dart';

/// 文件下载服务（单例）
///
/// 使用 DiscourseDio.create() 创建 Dio 实例，
/// 自动继承代理/DOH/rhttp/Cookie 等所有网络设置。
///
/// 下载优先走 Range 分段 + 自适应并发（见 [SegmentedDownloader]）；
/// 服务端不支持 Range、文件太小或分段失败时回退到原来的 Dio 单连接下载。
class DownloadService {
  DownloadService._();
  static final DownloadService instance = DownloadService._();
  factory DownloadService() => instance;

  static final RegExp _invalidFileNameCharacters = RegExp(r'[<>:"/\\|?*]');
  static final RegExp _windowsReservedFileName = RegExp(
    r'^(?:con|prn|aux|nul|com[1-9]|lpt[1-9]|conin\$|conout\$)(?:\..*)?$',
    caseSensitive: false,
  );

  late final Dio _dio;
  bool _initialized = false;

  /// 启动期清扫结果的一次性提示（Wave B B4）。
  final DownloadSweepNotice sweepNotice = DownloadSweepNotice();

  Future<int>? _sweepFuture;

  /// 启动期清扫完成（供下载页等待后再取 [sweepNotice]）；未开始为 null。
  Future<int>? get sweepCompleted => _sweepFuture;

  /// 分段下载连续失败后短暂退回单连接，避免同一个坏服务器/坏代理把每次
  /// 下载都拖进「分段卡住 → 闪退」的循环。
  static DateTime? _segmentedCooldownUntil;
  static const Duration _segmentedCooldown = Duration(minutes: 10);
  static const String _cooldownUntilKey = 'download_segmented_cooldown_until';
  static const String _inflightKey = 'download_segmented_inflight';
  static SharedPreferences? _prefs;
  static Future<void>? _cooldownInit;

  bool get _segmentedAllowed {
    final until = _segmentedCooldownUntil;
    return until == null || !until.isAfter(DateTime.now());
  }

  void _disableSegmented(String reason) {
    _segmentedCooldownUntil = DateTime.now().add(_segmentedCooldown);
    final prefs = _prefs;
    if (prefs != null) {
      unawaited(
        prefs.setInt(
          _cooldownUntilKey,
          _segmentedCooldownUntil!.millisecondsSinceEpoch,
        ),
      );
    }
    debugPrint('[DownloadService] 分段下载冷却 10 分钟: $reason');
  }

  /// 初始化下载专用 Dio 实例
  void initialize() {
    if (_initialized) return;
    _dio = DiscourseDio.create(
      // 下载不受并发限制、不过盾
      kind: DiscourseDioKind.download,
      receiveTimeout: const Duration(minutes: 30),
    );
    _initialized = true;
    _cooldownInit = _initSegmentedCooldown();
    debugPrint('[DownloadService] 初始化完成');
  }

  Future<void> _initSegmentedCooldown() async {
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final untilMs = prefs.getInt(_cooldownUntilKey);
      if (untilMs != null) {
        final until = DateTime.fromMillisecondsSinceEpoch(untilMs);
        if (until.isAfter(DateTime.now())) _segmentedCooldownUntil = until;
      }
      if (prefs.getBool(_inflightKey) == true) {
        // 上次进程在分段下载中途退出（很可能是原生崩溃/被系统杀死）。
        // 本次启动先冷却，别让用户再撞一次同样的文件。
        _segmentedCooldownUntil = DateTime.now().add(_segmentedCooldown);
        await prefs.setInt(
          _cooldownUntilKey,
          _segmentedCooldownUntil!.millisecondsSinceEpoch,
        );
        await prefs.remove(_inflightKey);
        debugPrint('[DownloadService] 检测到上次分段下载未正常结束，冷却 10 分钟');
      }
    } catch (e) {
      debugPrint('[DownloadService] 读取分段下载冷却状态失败: $e');
    }
  }

  Future<void> _setInflight(bool value) async {
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      if (value) {
        await prefs.setBool(_inflightKey, true);
      } else {
        await prefs.remove(_inflightKey);
      }
    } catch (e) {
      debugPrint('[DownloadService] 写入分段下载状态失败: $e');
    }
  }

  static const String _reservationMarkerPrefix = 'fluxdo-reservation-';
  static final Set<String> _activePaths = <String>{};

  /// 启动期对账：清理上次进程被杀/崩溃留下的下载临时文件与占位文件。
  ///
  /// 只删除本 App 命名的 `.fluxdo-download-*.part`，以及**内容**以
  /// `fluxdo-reservation-` 开头的占位文件（按内容判断，不按扩展名/文件名，
  /// 避免误删用户文件）。返回删除数量（审计 02-1）。
  Future<int> sweepStaleDownloadFiles() {
    return _sweepFuture ??= _doSweepStaleDownloadFiles();
  }

  Future<int> _doSweepStaleDownloadFiles() async {
    try {
      // 暂停中的下载占着临时文件等续传：启动清扫必须放过它们，否则
      // 「暂停 → 杀进程 → 再打开」就再也接不上了。
      await _protectPausedDownloads();
      final directory = await resolveDownloadDirectory();
      final removed = await sweepStaleDownloadFilesIn(directory);
      // 下载页首次打开时取走，给一条可关闭的「已清理 N 个残留」提示（B4）。
      sweepNotice.record(removed);
      return removed;
    } catch (e) {
      debugPrint('[DownloadService] 清扫下载残留失败: $e');
      return 0;
    }
  }

  /// 把暂停下载的临时文件登记为活动路径，避免被启动清扫删掉。
  Future<void> _protectPausedDownloads() async {
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final raw = prefs.getString('download_items');
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final item in decoded) {
        if (item is! Map) continue;
        if (item['status'] != 'paused') continue;
        final temporaryPath = item['temporaryPath'];
        if (temporaryPath is String && temporaryPath.isNotEmpty) {
          _activePaths.add(p.normalize(temporaryPath));
        }
        // 占位文件（最终文件名）也要保留：续传成功后直接 rename 覆盖它。
        final savePath = item['savePath'];
        if (savePath is String && savePath.isNotEmpty) {
          _activePaths.add(p.normalize(savePath));
        }
      }
    } catch (e) {
      debugPrint('[DownloadService] 读取暂停下载失败: $e');
    }
  }

  @visibleForTesting
  static Future<int> sweepStaleDownloadFilesIn(Directory directory) async {
    if (!await directory.exists()) return 0;
    var removed = 0;
    try {
      final canonical = Directory(await directory.resolveSymbolicLinks());
      await for (final entity in canonical.list(followLinks: false)) {
        if (entity is! File) continue;
        if (_activePaths.contains(p.normalize(entity.path))) continue;
        final name = p.basename(entity.path);
        final isTemporary = RegExp(r'^\.fluxdo-download-[a-f0-9]{32}\.part$')
            .hasMatch(name);
        if (!isTemporary && !await _hasReservationMarker(entity)) continue;
        try {
          await entity.delete();
          removed++;
        } catch (e) {
          debugPrint('[DownloadService] 删除下载残留失败 $name: $e');
        }
      }
    } catch (e) {
      debugPrint('[DownloadService] 遍历下载目录失败: $e');
    }
    return removed;
  }

  static Future<bool> _hasReservationMarker(File file) async {
    try {
      final raf = await file.open();
      try {
        final expectedLength = _reservationMarkerPrefix.length + 32;
        if (await raf.length() != expectedLength) return false;
        final bytes = await raf.read(expectedLength);
        return RegExp(r'^fluxdo-reservation-[a-f0-9]{32}$')
            .hasMatch(utf8.decode(bytes, allowMalformed: true));
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  /// 下载到同目录的随机临时文件，成功后再原子替换已预留的目标文件。
  ///
  /// 最终路径由 [reserveAvailableDownload] 以 exclusive 方式预留，避免并发
  /// 下载选中同一个名称。网络数据不会直接按远端可影响的最终路径打开，避免
  /// 预留后目标被替换为符号链接时跟随链接写入目录外。
  ///
  /// [expectedSize] 是调用方（WebView 下载回调）已知的 Content-Length；
  /// 小于分段阈值时直接走单连接，省掉一次 Range 探测。
  ///
  /// [resumeFrom] > 0 时表示「继续上次暂停的下载」：只发 Range 请求、追加写入
  /// 同一临时文件，不再走分段。服务端不支持 Range 时自动从头重下。
  ///
  /// [shouldKeepTemporary] 在取消时求值：返回 true 表示这次取消是「暂停」，
  /// 保留占位文件与临时文件等待续传，而不是按失败清理。
  Future<void> download({
    required String url,
    required DownloadReservation reservation,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
    int? expectedSize,
    int resumeFrom = 0,
    bool Function()? shouldKeepTemporary,
  }) async {
    try {
      if (!_initialized) initialize();
      if (resumeFrom > 0) {
        await _downloadResumable(
          url: url,
          temporaryPath: reservation.temporaryPath,
          resumeFrom: resumeFrom,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
      } else {
        await _downloadWithFallback(
          url: url,
          reservation: reservation,
          onProgress: onProgress,
          cancelToken: cancelToken,
          expectedSize: expectedSize,
        );
      }
      // 下载尾段与「取消」按钮可能同时到达；以取消为准，不要留下已完成文件。
      if (cancelToken?.isCancelled == true) {
        throw DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.cancel,
          error: 'caller_cancelled',
        );
      }
      await reservation.commit();
    } catch (error, stackTrace) {
      final paused =
          error is DioException &&
          error.type == DioExceptionType.cancel &&
          (shouldKeepTemporary?.call() ?? false);
      if (!paused) {
        try {
          await reservation.release();
        } catch (cleanupError) {
          debugPrint('[DownloadService] 清理失败: $cleanupError');
        }
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  /// 断点续传的单连接实现：Range 请求 + 追加写入临时文件。
  ///
  /// 续传起点在发请求之前就定好：本地临时文件长度与记录不一致（被清理、写盘
  /// 失败）时直接不带 `Range` 重新下载，避免「206 响应从 N 开始、却写到 0」
  /// 这种拼坏文件的情况。
  ///
  /// 响应本身也要核对：只有 206 且 `Content-Range` 起点等于请求起点，响应体
  /// 才是「从 N 开始的剩余部分」，才能追加写入。服务端（或中间层）丢弃
  /// `Range` 回 200 时响应体是整份内容 —— 旧实现仍按本地 offset 追加，且总长度
  /// 按 `start + Content-Length` 记账，于是 `offset + written == total` 恒成立，
  /// 最终产出「前 N 字节 + 完整文件」的错位文件还被当成下载成功。现在拿不到
  /// 可用的区间响应就截断临时文件、不带 Range 重下一次。
  Future<void> _downloadResumable({
    required String url,
    required String temporaryPath,
    required int resumeFrom,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    final file = File(temporaryPath);
    final exists = await file.exists();
    if (!exists) {
      await file.create(recursive: true);
    }
    final localLength = exists ? await file.length() : null;
    final start = resumeStartFor(
      receivedBytes: resumeFrom,
      localLength: localLength,
    );

    final wrote = await _writeRangeResponse(
      url: url,
      file: file,
      requestedStart: start,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    if (wrote) return;

    // 上一次响应体用不上（206 的区间起点与请求不符），丢掉进度后整份重下。
    // 只重试一次：第二次仍拿不到可用响应体就按错误上报，不用循环掩盖服务端行为。
    onProgress(0, 0);
    await _writeRangeResponse(
      url: url,
      file: file,
      requestedStart: null,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// 发一次（可带 `Range` 的）请求并把响应体写进 [file]。
  ///
  /// 返回 false 表示响应体不是「从 [requestedStart] 开始的剩余内容」，已丢弃且
  /// 未写入任何字节，调用方应不带 Range 重下；返回 true 表示已完整写入。
  Future<bool> _writeRangeResponse({
    required String url,
    required File file,
    required int? requestedStart,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    final response = await _dio.get<ResponseBody>(
      url,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        headers: {
          if (requestedStart != null) 'Range': 'bytes=$requestedStart-',
          'Accept-Encoding': 'identity',
        },
        extra: const {'skipCsrf': true, 'skipAuthCheck': true},
        validateStatus: (code) => code != null && code >= 200 && code < 400,
        receiveTimeout: const Duration(minutes: 3),
      ),
    );
    final body = response.data;
    if (body == null) {
      throw StateError('续传响应为空');
    }

    // 只有 206 且 Content-Range 起点与请求一致时响应体才能追加；200（服务端
    // 忽略 Range）拿到的是整份内容，必须截断后从 0 写入。
    final rangeStart = _contentRangeStart(response);
    final resumed =
        requestedStart != null &&
        response.statusCode == 206 &&
        (rangeStart == null || rangeStart == requestedStart);
    if (requestedStart != null && !resumed && response.statusCode == 206) {
      // 起点不符的 206 拼不进已有文件，丢弃这段响应体后从头重下。
      await body.stream.listen(null).cancel();
      return false;
    }
    if (requestedStart == null) {
      // 不带 Range 的请求应当拿到整份内容：200，或至少是从 0 开始的分段。
      // 其它情况（3xx / 204 / 206 但起点不是 0）说明这不是完整文件，按
      // Content-Length 记账会把半截内容当成下载成功，直接判失败。
      final isFullResponse =
          response.statusCode == 200 ||
          (response.statusCode == 206 && rangeStart == 0);
      if (!isFullResponse) {
        await body.stream.listen(null).cancel();
        throw StateError('重下响应不是完整内容（HTTP ${response.statusCode}）');
      }
    }

    final offset = resumed ? requestedStart! : 0;
    final total = _resumeTotalBytes(
      response,
      offset: offset,
      // 206 的总数取 Content-Range，区间体可能只是其中一段，不能按它记账。
      fromRange: response.statusCode == 206,
    );
    // resumed 为 false 时用 write 模式打开，写入前就把旧内容截断。
    final raf = await file.open(
      mode: resumed ? FileMode.append : FileMode.write,
    );
    var written = 0;
    try {
      onProgress(offset, total);
      await for (final chunk in body.stream) {
        if (chunk.isEmpty) continue;
        await raf.writeFrom(chunk);
        written += chunk.length;
        onProgress(offset + written, total);
      }
      await raf.flush();
    } finally {
      await raf.close();
    }
    if (total > 0 && offset + written != total) {
      throw StateError('续传字节数与 Content-Length 不一致');
    }
    return true;
  }

  /// 续传起点：只有「记录里有已下载字节」且「本地临时文件长度正好等于它」
  /// 才带 Range；否则返回 null，表示从头下载。
  @visibleForTesting
  static int? resumeStartFor({
    required int receivedBytes,
    required int? localLength,
  }) {
    if (receivedBytes <= 0) return null;
    if (localLength == null || localLength != receivedBytes) return null;
    return receivedBytes;
  }

  /// 响应声明的完整文件长度：206 用 `Content-Range` 的总数（区间体可能只是其中
  /// 一段，必须用总数核对）；其余情况用「写入起点 + Content-Length」。
  ///
  /// 服务端忽略 Range 回 200 时写入起点是 0，总长度就是 `Content-Length`，
  /// 不能再加上续传起点，否则结尾校验会与实际写入量对不上。
  static int _resumeTotalBytes(
    Response<ResponseBody> response, {
    required int offset,
    required bool fromRange,
  }) {
    if (fromRange) {
      final contentRange = response.headers.value('content-range');
      if (contentRange != null) {
        final match = RegExp(r'/\s*(\d+)\s*$').firstMatch(contentRange);
        final total = match == null ? null : int.tryParse(match.group(1)!);
        if (total != null && total > 0) return total;
      }
    }
    final length = response.headers.value('content-length');
    final parsed = length == null ? null : int.tryParse(length);
    if (parsed != null && parsed > 0) return offset + parsed;
    return 0;
  }

  /// 解析 `Content-Range: bytes 100-199/200` 的区间起点；缺头或格式不符返回 null。
  static int? _contentRangeStart(Response<ResponseBody> response) {
    final contentRange = response.headers.value('content-range');
    if (contentRange == null) return null;
    final match = RegExp(r'bytes\s+(\d+)-').firstMatch(contentRange);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  Future<void> _downloadWithFallback({
    required String url,
    required DownloadReservation reservation,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
    int? expectedSize,
  }) async {
    final cooldownInit = _cooldownInit;
    if (cooldownInit != null) await cooldownInit;
    // WebView 已经知道 Content-Length 且文件很小时，连 1 字节探测都省掉。
    if (expectedSize != null &&
        expectedSize > 0 &&
        expectedSize < SegmentedDownloadPlan.minTotalBytes) {
      await _downloadSingle(
        url: url,
        temporaryPath: reservation.temporaryPath,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
      return;
    }
    if (!_segmentedAllowed) {
      debugPrint('[DownloadService] 分段下载冷却中，使用单连接');
      await _downloadSingle(
        url: url,
        temporaryPath: reservation.temporaryPath,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
      return;
    }
    final segmented = SegmentedDownloader(
      dio: _dio,
      url: url,
      temporaryPath: reservation.temporaryPath,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    await _setInflight(true);
    try {
      await segmented.download();
      _segmentedCooldownUntil = null;
      return;
    } on SegmentedDownloadUnsupported catch (error) {
      // 小文件 / 服务端不支持 Range / 缺少验证器：静默回退，属于预期路径。
      // 预期路径不进入全局冷却，否则一次小文件下载会让之后 10 分钟的大文件
      // 都退回单连接（与「连续失败才冷却」的原意不符）。
      debugPrint('[DownloadService] 回退单连接: ${error.reason}');
      if (!error.expected) _disableSegmented(error.reason);
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel) rethrow;
      debugPrint('[DownloadService] 分段下载失败，回退单连接: $error');
      _disableSegmented('dio: ${error.type.name}');
    } on FileSystemException {
      // 磁盘错误回退单连接没有意义，交给外层清理并上报。
      rethrow;
    } catch (error) {
      debugPrint('[DownloadService] 分段下载异常，回退单连接: $error');
      _disableSegmented('error: $error');
    } finally {
      await _setInflight(false);
    }

    // 分段可能已经写了半截，单连接下载前先截断临时文件，并把进度归零，
    // 避免 UI 从分段进度直接跳回 0 时看起来像回退。
    onProgress(0, 0);
    await _resetTemporaryFile(reservation.temporaryPath);
    await _downloadSingle(
      url: url,
      temporaryPath: reservation.temporaryPath,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  Future<void> _downloadSingle({
    required String url,
    required String temporaryPath,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) {
    return _dio.download(
      url,
      temporaryPath,
      onReceiveProgress: onProgress,
      cancelToken: cancelToken,
      options: Options(
        extra: {'skipCsrf': true, 'skipAuthCheck': true},
        // 单连接也不要在 30 分钟的全局 receiveTimeout 上无声卡住。
        receiveTimeout: const Duration(minutes: 3),
      ),
    );
  }

  static Future<void> _resetTemporaryFile(String path) async {
    final file = File(path);
    if (await file.exists()) {
      await file.writeAsBytes(const <int>[], flush: true);
    }
  }

  /// 抓取一个小型资源到内存（离线快照 A3 收集页面图片用）。
  ///
  /// 与下载共用同一个 Dio（继承代理/DoH/Cookie 等网络设置），但走流式读取并
  /// 在超过 [maxBytes] 时立刻取消，避免把超大图片整个读进内存。任何失败都
  /// 返回 null——快照允许缺图，由调用方把原始地址保留在 HTML 里。
  Future<Uint8List?> fetchBytesForSnapshot(
    String url, {
    int maxBytes = 6 * 1024 * 1024,
  }) async {
    if (!_initialized) initialize();
    StreamSubscription<Uint8List>? subscription;
    final builder = BytesBuilder(copy: false);
    final completer = Completer<Uint8List?>();
    try {
      final response = await _dio.get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          headers: const {'Accept-Encoding': 'identity'},
          extra: const {'skipCsrf': true, 'skipAuthCheck': true},
          receiveTimeout: const Duration(seconds: 30),
        ),
      );
      final body = response.data;
      if (body == null) return null;
      subscription = body.stream.listen(
        (chunk) {
          if (chunk.isEmpty) return;
          if (builder.length + chunk.length > maxBytes) {
            unawaited(subscription?.cancel());
            if (!completer.isCompleted) completer.complete(null);
            return;
          }
          builder.add(chunk);
        },
        onError: (Object error) {
          if (!completer.isCompleted) completer.complete(null);
        },
        onDone: () {
          if (!completer.isCompleted) completer.complete(builder.takeBytes());
        },
        cancelOnError: true,
      );
      return await completer.future.timeout(
        const Duration(seconds: 45),
        onTimeout: () {
          unawaited(subscription?.cancel());
          return null;
        },
      );
    } catch (e) {
      debugPrint('[DownloadService] 抓取快照资源失败: $e');
      return null;
    } finally {
      await subscription?.cancel();
    }
  }

  /// 通过 HEAD 请求从 Content-Disposition 获取原始文件名
  Future<String?> fetchFileNameFromHeader(String url) async {
    try {
      final response = await _dio.head<void>(
        url,
        options: Options(
          extra: {'skipCsrf': true, 'skipAuthCheck': true},
          followRedirects: true,
        ),
      );
      final disposition = response.headers.value('content-disposition');
      if (disposition != null) {
        return parseContentDisposition(disposition);
      }
    } catch (e) {
      debugPrint('[DownloadService] HEAD 请求获取文件名失败: $e');
    }
    return null;
  }

  /// 解析 Content-Disposition header 中的文件名
  ///
  /// 优先使用 filename*=UTF-8''xxx（支持非 ASCII），
  /// 回退到 filename="xxx"
  static String? parseContentDisposition(String header) {
    // 优先匹配 filename*=UTF-8''encoded_name
    final starMatch = RegExp(
      r"""filename\*\s*=\s*UTF-8''(.+?)(?:;|$)""",
      caseSensitive: false,
    ).firstMatch(header);
    if (starMatch != null) {
      final encoded = starMatch.group(1)!.trim();
      try {
        return Uri.decodeComponent(encoded);
      } catch (_) {}
    }
    // 回退：filename="name" 或 filename=name
    final match = RegExp(
      r'filename\s*=\s*"?([^";]+)"?',
      caseSensitive: false,
    ).firstMatch(header);
    if (match != null) {
      return match.group(1)!.trim();
    }
    return null;
  }

  /// 将远端提供的文件名收敛为单个安全的路径组件。
  ///
  /// 下载名可能来自页面文本、WebView、URL 或响应头，因此同时按 POSIX 和
  /// Windows 规则检查，避免跨平台分隔符、绝对路径、盘符和设备名绕过。
  static String? sanitizeFileName(String? rawFileName) {
    if (rawFileName == null) return null;

    final fileName = rawFileName.trim();
    if (fileName.isEmpty || fileName == '.' || fileName == '..') return null;
    if (fileName.endsWith('.') || fileName.endsWith(' ')) return null;
    if (_invalidFileNameCharacters.hasMatch(fileName)) return null;
    if (fileName.runes.any((rune) => rune <= 0x1f || rune == 0x7f)) {
      return null;
    }
    if (p.posix.isAbsolute(fileName) || p.windows.isAbsolute(fileName)) {
      return null;
    }
    if (p.posix.basename(fileName) != fileName ||
        p.windows.basename(fileName) != fileName) {
      return null;
    }
    if (_windowsReservedFileName.hasMatch(fileName)) return null;

    return fileName;
  }

  /// 从 URL / suggestedFilename 解析文件名
  static String resolveFileName(String url, {String? suggestedFilename}) {
    // 优先使用建议文件名
    final safeSuggestedName = sanitizeFileName(suggestedFilename);
    if (safeSuggestedName != null) return safeSuggestedName;

    // 从 URL 路径解析
    try {
      final uri = Uri.parse(url);
      final segments = uri.pathSegments;
      if (segments.isNotEmpty) {
        final last = segments.last;
        if (last.isNotEmpty && last.contains('.')) {
          final safeUrlName = sanitizeFileName(Uri.decodeComponent(last));
          if (safeUrlName != null) return safeUrlName;
        }
      }
    } catch (_) {}
    // 兜底：用时间戳
    return 'download_${DateTime.now().millisecondsSinceEpoch}';
  }

  /// 解析本机的「下载目录」，目录不存在时创建。
  ///
  /// 各平台落点差异很大，注意这里**不保证对用户可见**：
  /// - 桌面 → `~/Downloads`（可见）；
  /// - Android → 应用外部下载目录 `Android/data/<pkg>/files/Download`
  ///   （11+ 的系统文件管理器不允许浏览，只能在应用内取用）；
  /// - iOS → 沙盒 `Library/Downloads`（对外完全不可见）。
  ///
  /// 要落到用户能找到的位置，走 `ShareUtils.saveFile` / `saveFileAs`。
  /// path_provider 在部分平台会对下载目录抛 [UnsupportedError]，统一回退到
  /// 应用文档目录，避免调用方各自兜底。
  static Future<Directory> resolveDownloadDirectory() async {
    Directory? downloadsDir;
    try {
      downloadsDir = await getDownloadsDirectory();
    } catch (e) {
      debugPrint('[DownloadService] 系统下载目录不可用: $e');
    }
    if (downloadsDir != null) {
      if (!await downloadsDir.exists()) {
        await downloadsDir.create(recursive: true);
      }
      return downloadsDir;
    }
    final appDir = await getAppDataDirectory();
    final fallbackDir = Directory(p.join(appDir.path, 'Downloads'));
    if (!await fallbackDir.exists()) {
      await fallbackDir.create(recursive: true);
    }
    return fallbackDir;
  }

  /// 原子预留一个不重名的最终路径，并在同目录创建不可预测的临时文件。
  ///
  /// [directory] 必须已经存在。目标名和临时名都用 exclusive 创建，既不会
  /// 覆盖文件、目录或符号链接，也不会让两个并发下载取得同一路径。
  static DownloadReservation reserveAvailableDownload({
    required Directory directory,
    required String fileName,
  }) {
    final safeFileName = sanitizeFileName(fileName);
    if (safeFileName == null) {
      throw ArgumentError.value(fileName, 'fileName', '不是安全的下载文件名');
    }

    final canonicalDirectory = p.normalize(
      directory.resolveSymbolicLinksSync(),
    );

    String directChildPath(String name) {
      final candidate = p.normalize(p.join(canonicalDirectory, name));
      if (!p.isWithin(canonicalDirectory, candidate) ||
          !p.equals(p.dirname(candidate), canonicalDirectory)) {
        throw StateError('下载路径必须是下载目录的直接子项');
      }
      return candidate;
    }

    final dot = safeFileName.lastIndexOf('.');
    final name = dot > 0 ? safeFileName.substring(0, dot) : safeFileName;
    final extension = dot > 0 ? safeFileName.substring(dot) : '';

    File? reservedFile;
    String? reservationMarker;
    for (var index = 0; reservedFile == null; index++) {
      final candidateName = index == 0
          ? safeFileName
          : '$name ($index)$extension';
      final candidate = File(directChildPath(candidateName));
      try {
        candidate.createSync(exclusive: true);
      } on FileSystemException {
        if (FileSystemEntity.typeSync(candidate.path, followLinks: false) ==
            FileSystemEntityType.notFound) {
          rethrow;
        }
        continue;
      }
      // 创建成功后的写盘失败是存储错误，不能当成重名继续无限建空文件。
      try {
        reservationMarker = 'fluxdo-reservation-${_randomToken()}';
        candidate.writeAsStringSync(reservationMarker, flush: true);
        reservedFile = candidate;
      } catch (_) {
        try {
          candidate.deleteSync();
        } catch (_) {}
        rethrow;
      }
    }

    File? temporaryFile;
    try {
      for (var attempt = 0; temporaryFile == null; attempt++) {
        if (attempt >= 100) {
          throw FileSystemException('无法创建下载临时文件', canonicalDirectory);
        }
        final token = _randomToken();
        final candidate = File(directChildPath('.fluxdo-download-$token.part'));
        try {
          candidate.createSync(exclusive: true);
          temporaryFile = candidate;
        } on FileSystemException {
          if (FileSystemEntity.typeSync(candidate.path, followLinks: false) ==
              FileSystemEntityType.notFound) {
            rethrow;
          }
        }
      }
    } catch (_) {
      reservedFile.deleteSync();
      rethrow;
    }

    _activePaths.addAll([
      p.normalize(reservedFile.path),
      p.normalize(temporaryFile.path),
    ]);
    return DownloadReservation._(
      requestedFileName: safeFileName,
      reservationMarker: reservationMarker!,
      reservedFile: reservedFile,
      temporaryFile: temporaryFile,
    );
  }

  static String _randomToken() {
    final random = Random.secure();
    return List.generate(
      4,
      (_) => random.nextInt(0x100000000).toRadixString(16).padLeft(8, '0'),
    ).join();
  }

  /// 接管一份已存在的占位与临时文件（暂停后续传用）。
  ///
  /// 会重写占位标记，保证 [DownloadReservation.release] 仍能识别并删除
  /// 自己的文件；文件缺失时抛异常，由调用方退回普通重新下载。
  static DownloadReservation adoptReservation({
    required String savePath,
    required String temporaryPath,
  }) {
    final reservedFile = File(savePath);
    final temporaryFile = File(temporaryPath);
    if (!reservedFile.existsSync() || !temporaryFile.existsSync()) {
      throw StateError('续传文件已不存在');
    }
    final marker = 'fluxdo-reservation-${_randomToken()}';
    reservedFile.writeAsStringSync(marker, flush: true);
    _activePaths.addAll([
      p.normalize(reservedFile.path),
      p.normalize(temporaryFile.path),
    ]);
    return DownloadReservation._(
      requestedFileName: savedName(savePath),
      reservationMarker: marker,
      reservedFile: reservedFile,
      temporaryFile: temporaryFile,
    );
  }

  /// 去掉自动追加的 `(1)` 序号，还原用户看到的文件名。
  static String savedName(String path) {
    final name = p.basename(path);
    final match = RegExp(r'^(.*) \(\d+\)(\.[^.]*)?$').firstMatch(name);
    if (match == null) return name;
    return '${match.group(1)}${match.group(2) ?? ''}';
  }
}

/// 一次下载独占的最终路径和临时路径。
class DownloadReservation {
  DownloadReservation._({
    required this.requestedFileName,
    required String reservationMarker,
    required File reservedFile,
    required File temporaryFile,
  }) : _reservationMarker = reservationMarker,
       _reservedFile = reservedFile,
       _temporaryFile = temporaryFile;

  /// 预留时传入的安全文件名，不包含自动追加的重名序号。
  final String requestedFileName;
  final String _reservationMarker;
  final File _reservedFile;
  final File _temporaryFile;
  bool _finished = false;

  String get savePath => _reservedFile.path;
  String get temporaryPath => _temporaryFile.path;

  /// 通过同文件系统 rename 直接替换占位项，不暴露目标路径为空的窗口。
  Future<void> commit() async {
    if (_finished) return;
    await _temporaryFile.rename(_reservedFile.path);
    _finished = true;
    _forgetActive();
  }

  /// 下载失败或放弃名称时，尽力清理临时文件和仍属于本次预留的占位文件。
  Future<void> release() async {
    if (_finished) return;
    Object? firstError;
    StackTrace? firstStackTrace;

    try {
      await _deleteIfPresent(_temporaryFile);
    } catch (error, stackTrace) {
      firstError = error;
      firstStackTrace = stackTrace;
    }
    try {
      await _deleteOwnedPlaceholder();
    } catch (error, stackTrace) {
      firstError ??= error;
      firstStackTrace ??= stackTrace;
    }

    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
    _finished = true;
    _forgetActive();
  }

  void _forgetActive() {
    DownloadService._activePaths.remove(p.normalize(_reservedFile.path));
    DownloadService._activePaths.remove(p.normalize(_temporaryFile.path));
  }

  Future<void> _deleteOwnedPlaceholder() async {
    if (FileSystemEntity.typeSync(_reservedFile.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return;
    }
    if (await _reservedFile.readAsString() == _reservationMarker) {
      await _reservedFile.delete();
    }
  }

  static Future<void> _deleteIfPresent(File file) async {
    if (FileSystemEntity.typeSync(file.path, followLinks: false) ==
        FileSystemEntityType.file) {
      await file.delete();
    }
  }
}
