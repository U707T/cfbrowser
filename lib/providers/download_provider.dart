import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_riverpod/legacy.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../services/browser/browser_storage_recovery.dart';
import '../models/download_item.dart';
import '../pages/download_list_page.dart';
import '../services/download/download_failure_summary.dart';
import '../services/download_service.dart';
import '../services/local_notification_service.dart';
import '../services/toast_service.dart';
import '../l10n/s.dart';
import 'theme_provider.dart'; // sharedPreferencesProvider

/// 下载记录状态管理
class DownloadNotifier extends StateNotifier<List<DownloadItem>> {
  static const String _storageKey = 'download_items';

  final SharedPreferences _prefs;
  final _writer = BrowserStorageWriter();

  /// 正在进行中的下载 CancelToken，key = item.id
  final Map<String, CancelToken> _cancelTokens = {};

  /// 正在被「暂停」的下载：取消到达时据此保留临时文件而不是按失败清理。
  final Set<String> _pausing = <String>{};

  /// 每个下载已写入的字节数，暂停时写成记录的续传起点。
  final Map<String, int> _receivedBytes = {};

  /// 同一微秒内连续发起两条下载时的自增序号，保证 id 不撞。
  int _idSeq = 0;

  /// Dio 的下载进度回调可能按网络分片高频触发。若每次都发布 Riverpod 状态，
  /// 下载页会反复重建整份列表，进度 Toast 也会在同一帧收到多次通知。
  final Map<String, int> _lastProgressPublishMicros = {};
  static const int _progressPublishIntervalMicros = 100000;

  /// 系统通知进度的节流时间戳（key = item.id），比 UI 更稀疏。
  final Map<String, int> _lastNoticePublishMicros = {};
  static const int _noticePublishIntervalMicros = 1000000;

  DownloadNotifier(this._prefs) : super(_load(_prefs)) {
    _reconcileInterruptedDownloads();
  }

  /// 从 SharedPreferences 加载列表。
  ///
  /// 逐条容错：一条坏记录（旧版本字段变化/手改过的 prefs）只跳过它自己，
  /// 不能让整份下载历史变空（审计 🔵4）。
  static List<DownloadItem> _load(SharedPreferences prefs) {
    final jsonStr = readBrowserStorage(prefs, _storageKey);
    if (jsonStr == null) return [];
    try {
      final list = jsonDecode(jsonStr) as List;
      final items = <DownloadItem>[];
      var damaged = false;
      for (final raw in list) {
        final item = raw is Map<String, dynamic> ? _itemFromJson(raw) : null;
        if (item != null) {
          items.add(item);
        } else {
          damaged = true;
        }
      }
      if (damaged) _preserveCorruptJson(prefs, jsonStr);
      return items;
    } catch (_) {
      // 整表 JSON 坏掉：先把原串另存一份再当空表，否则下一次 _save() 会用
      // 空表覆盖原始数据，用户历史/书签就永久丢了（🔵2）。
      _preserveCorruptJson(prefs, jsonStr);
      return [];
    }
  }

  /// 每张表保留一份损坏原文，避免无限增加备份。
  static void _preserveCorruptJson(SharedPreferences prefs, String raw) {
    preserveBrowserStorage(prefs, _storageKey, raw);
  }

  static DownloadItem? _itemFromJson(Map<String, dynamic> json) {
    try {
      return DownloadItem.fromJson(json);
    } catch (e) {
      debugPrint('[DownloadProvider] 跳过损坏的下载记录: $e');
      return null;
    }
  }

  /// 启动期对账：上次进程被杀/崩溃时留下的「下载中」记录不会有人再来改，
  /// 统一改成失败（进度归零），让用户能重试（审计 02-1）。
  void _reconcileInterruptedDownloads() {
    if (!state.any((e) => e.status == DownloadItemStatus.downloading)) return;
    state = [
      for (final item in state)
        item.status == DownloadItemStatus.downloading
            ? item.copyWith(
                status: DownloadItemStatus.failed,
                progress: 0,
                error: '上次下载被中断',
              )
            : item,
    ];
    _save();
    debugPrint('[DownloadProvider] 已将上次中断的下载记录标记为失败');
  }

  /// 记录一条已完成的本地文件（离线快照等外部生成的文件，Wave B A3）。
  ///
  /// 复用下载列表：条目直接是 completed，不参与取消/重试。
  void addCompletedFile({
    required String url,
    required String fileName,
    required String savePath,
    required int fileSize,
    String? mimeType,
  }) {
    final id = '${DateTime.now().microsecondsSinceEpoch}-${_idSeq++}';
    final item = DownloadItem(
      id: id,
      url: url,
      fileName: fileName,
      savePath: savePath,
      fileSize: fileSize,
      createdAt: DateTime.now(),
      status: DownloadItemStatus.completed,
      progress: 1,
      mimeType: mimeType,
      fileModifiedAt: _fileModifiedOrNull(savePath),
    );
    state = [item, ...state];
    _save();
  }

  /// 发起下载
  Future<void> startDownload({
    required String url,
    String? suggestedFilename,
    String? mimeType,
    int? contentLength,
  }) async {
    try {
      await _startDownload(
        url: url,
        suggestedFilename: suggestedFilename,
        mimeType: mimeType,
        contentLength: contentLength,
      );
    } catch (_) {
      ToastService.showError('无法创建下载，请检查存储空间与权限');
    }
  }

  Future<void> _startDownload({
    required String url,
    String? suggestedFilename,
    String? mimeType,
    int? contentLength,
  }) async {
    // 启动清扫必须先结束，避免把刚创建的下载当作上次中断的残留。
    await DownloadService.instance.sweepStaleDownloadFiles();
    // 快速解析初始文件名（不等待网络），立即反馈用户
    final initialFileName = DownloadService.resolveFileName(
      url,
      suggestedFilename: suggestedFilename,
    );

    // 获取下载目录，处理重名
    final dir = await _getDownloadDir();
    var reservation = DownloadService.reserveAvailableDownload(
      directory: dir,
      fileName: initialFileName,
    );
    var savePath = reservation.savePath;
    // 实际文件名可能带编号（如 "file (1).pdf"）
    var actualFileName = p.basename(savePath);

    // id 用「微秒 + 自增序号」：同一毫秒连下两条也不会撞，避免删记录/重试
    // 时把另一条当成自己（审计 02-4）。
    final id = '${DateTime.now().microsecondsSinceEpoch}-${_idSeq++}';
    final item = DownloadItem(
      id: id,
      url: url,
      fileName: actualFileName,
      savePath: savePath,
      fileSize: contentLength ?? 0,
      createdAt: DateTime.now(),
      mimeType: mimeType,
    );

    // 插入列表头部
    state = [item, ...state];
    _save();

    // 立即显示下载进度 Toast（不等待 HEAD 请求）
    final toastHandle = ToastService.showDownload(actualFileName);

    // 从文件名改进到实际下载均由同一个异常处理覆盖，避免中途失败遗留预留文件。
    final cancelToken = CancelToken();
    _cancelTokens[id] = cancelToken;

    try {
      // 没有建议文件名时，通过 HEAD 请求获取更准确的文件名（作为下载 loading 的一部分）
      if (suggestedFilename == null || suggestedFilename.isEmpty) {
        final headerName = await DownloadService.instance
            .fetchFileNameFromHeader(url);
        if (headerName != null && headerName.isNotEmpty) {
          final safeHeaderName = DownloadService.sanitizeFileName(headerName);
          if (safeHeaderName != null &&
              safeHeaderName != reservation.requestedFileName) {
            final betterReservation = DownloadService.reserveAvailableDownload(
              directory: dir,
              fileName: safeHeaderName,
            );
            try {
              await reservation.release();
            } catch (_) {
              await betterReservation.release();
              rethrow;
            }
            reservation = betterReservation;
            savePath = betterReservation.savePath;
            actualFileName = p.basename(savePath);
            _updateItem(id, fileName: actualFileName, savePath: savePath);
            toastHandle.updateFileName(actualFileName);
          }
        }
      }

      await DownloadService.instance.download(
        url: url,
        reservation: reservation,
        cancelToken: cancelToken,
        expectedSize: contentLength,
        shouldKeepTemporary: () => _pausing.contains(id),
        onProgress: (received, total) {
          _receivedBytes[id] = received;
          final progress = total > 0 ? received / total : -1.0;
          final now = DateTime.now().microsecondsSinceEpoch;
          final last = _lastProgressPublishMicros[id];
          if (last != null &&
              now - last < _progressPublishIntervalMicros &&
              progress < 1.0) {
            return;
          }
          _lastProgressPublishMicros[id] = now;
          toastHandle.updateProgress(progress);
          _publishDownloadNotice(
            id: id,
            fileName: actualFileName,
            progress: progress,
          );
          _updateItem(
            id,
            progress: total > 0 ? received / total : 0.0,
            fileSize: total > 0 ? total : null,
          );
        },
      );
      _updateItem(
        id,
        status: DownloadItemStatus.completed,
        progress: 1.0,
        fileModifiedAt: _fileModifiedOrNull(savePath),
      );
      unawaited(
        LocalNotificationService().showBrowserDownloadComplete(
          notificationId:
              LocalNotificationService.browserDownloadNotificationId(id),
          fileName: actualFileName,
        ),
      );
      // 进度 Toast 原位变成完成提示，带"查看"按钮跳转下载列表
      toastHandle.complete(
        S.current.myBrowser_downloadComplete,
        duration: const Duration(seconds: 5),
        actionLabel: S.current.myBrowser_viewDownload,
        onAction: () => DownloadListPage.navigateTo(highlightItemId: id),
      );
    } on DioException catch (e) {
      await _onTransferError(
        id: id,
        fileName: actualFileName,
        error: e,
        reservation: reservation,
        toastHandle: toastHandle,
        expectedSize: contentLength,
      );
    } catch (e) {
      await _onTransferError(
        id: id,
        fileName: actualFileName,
        error: e,
        reservation: reservation,
        toastHandle: toastHandle,
        expectedSize: contentLength,
      );
    } finally {
      _cancelTokens.remove(id);
      _lastProgressPublishMicros.remove(id);
      _receivedBytes.remove(id);
      _pausing.remove(id);
    }
  }

  /// 统一的下载异常处理：暂停 / 取消 / 失败三条分支。
  Future<void> _onTransferError({
    required String id,
    required String fileName,
    required Object error,
    required DownloadReservation reservation,
    required DownloadToastHandle toastHandle,
    int? expectedSize,
  }) async {
    final cancelled =
        error is DioException && error.type == DioExceptionType.cancel;
    if (cancelled && _pausing.remove(id)) {
      // 暂停：保留占位与临时文件，记录已写入字节数供续传。
      toastHandle.dismiss();
      final received = _receivedBytes[id] ?? 0;
      _updateItem(
        id,
        status: DownloadItemStatus.paused,
        progress: expectedSize != null && expectedSize > 0
            ? received / expectedSize
            : 0,
        receivedBytes: received,
        temporaryPath: reservation.temporaryPath,
      );
      unawaited(
        LocalNotificationService().cancelBrowserDownloadNotice(
          LocalNotificationService.browserDownloadNotificationId(id),
        ),
      );
      debugPrint('[DownloadProvider] 下载已暂停: $fileName');
      return;
    }
    await _releaseQuietly(reservation);
    if (cancelled) {
      toastHandle.dismiss();
      unawaited(
        LocalNotificationService().cancelBrowserDownloadNotice(
          LocalNotificationService.browserDownloadNotificationId(id),
        ),
      );
      debugPrint('[DownloadProvider] 下载已取消: $fileName');
      return;
    }
    debugPrint('[DownloadProvider] 下载失败: $error');
    _updateItem(
      id,
      status: DownloadItemStatus.failed,
      error: DownloadFailureSummary.describe(error),
      updateError: true,
    );
    toastHandle.complete(
      S.current.myBrowser_downloadFailed,
      type: ToastType.error,
    );
  }

  /// 刷新系统通知里的下载进度（约 1 秒一次，避免频繁跨平台调用）。
  void _publishDownloadNotice({
    required String id,
    required String fileName,
    required double progress,
  }) {
    final now = DateTime.now().microsecondsSinceEpoch;
    final last = _lastNoticePublishMicros[id];
    if (last != null && now - last < _noticePublishIntervalMicros) return;
    _lastNoticePublishMicros[id] = now;
    unawaited(
      LocalNotificationService().showBrowserDownloadProgress(
        notificationId: LocalNotificationService.browserDownloadNotificationId(
          id,
        ),
        fileName: fileName,
        progress: progress < 0 ? 0 : (progress * 100).round(),
        indeterminate: progress < 0,
      ),
    );
  }

  Future<void> _releaseQuietly(DownloadReservation reservation) async {
    try {
      await reservation.release();
    } catch (e) {
      debugPrint('[DownloadProvider] 清理下载临时文件失败: $e');
    }
  }

  /// 重试下载
  Future<void> retry(DownloadItem item) async {
    if (!state.any(
      (entry) =>
          entry.id == item.id && entry.status == DownloadItemStatus.failed,
    ))
      return;
    // 删除旧记录
    removeById(item.id);
    // 重新下载
    await startDownload(
      url: item.url,
      suggestedFilename: item.fileName,
      mimeType: item.mimeType,
    );
  }

  /// 取消下载
  void cancel(String id) {
    // 已暂停的记录没有在途请求，直接丢弃临时文件并移除记录。
    final paused = state
        .where(
          (item) => item.id == id && item.status == DownloadItemStatus.paused,
        )
        .toList();
    if (paused.isNotEmpty) {
      removeById(id);
      return;
    }
    // 只对仍在下载、且确实持有取消令牌的记录生效。下载刚完成时列表可能
    // 还显示上一帧的「下载中」，此时点取消不能把已完成记录改成失败。
    if (!_cancelTokens.containsKey(id)) return;
    if (!state.any(
      (item) => item.id == id && item.status == DownloadItemStatus.downloading,
    )) {
      _cancelTokens.remove(id);
      return;
    }
    _cancelTokens[id]?.cancel();
    _cancelTokens.remove(id);
    _updateItem(
      id,
      status: DownloadItemStatus.failed,
      error: '已取消',
      updateError: true,
    );
  }

  /// 暂停进行中的下载，保留已下载的部分供续传。
  void pause(String id) {
    if (!_cancelTokens.containsKey(id)) return;
    if (!state.any(
      (item) => item.id == id && item.status == DownloadItemStatus.downloading,
    )) {
      return;
    }
    _pausing.add(id);
    _cancelTokens[id]?.cancel();
  }

  /// 继续一个已暂停的下载。
  ///
  /// 用 Range 从已写入的字节数续传；临时文件被系统清理时退回重新下载，
  /// 不会把不完整的数据冒充成完成文件。暂停得太早（一个字节都没写）时
  /// 没有可续传的位置，同样直接重新下载，避免点了没反应。
  Future<void> resume(DownloadItem item) async {
    if (item.status != DownloadItemStatus.paused) return;
    final id = item.id;
    if (!state.any(
      (entry) => entry.id == id && entry.status == DownloadItemStatus.paused,
    )) {
      return;
    }

    if (!item.canResume) {
      removeById(id);
      await startDownload(
        url: item.url,
        suggestedFilename: item.fileName,
        mimeType: item.mimeType,
      );
      return;
    }

    DownloadReservation reservation;
    try {
      reservation = DownloadService.adoptReservation(
        savePath: item.savePath,
        temporaryPath: item.temporaryPath!,
      );
    } catch (e) {
      debugPrint('[DownloadProvider] 续传文件不可用，重新下载: $e');
      removeById(id);
      await startDownload(
        url: item.url,
        suggestedFilename: item.fileName,
        mimeType: item.mimeType,
      );
      return;
    }

    final cancelToken = CancelToken();
    _cancelTokens[id] = cancelToken;
    _receivedBytes[id] = item.receivedBytes;
    _updateItem(id, status: DownloadItemStatus.downloading);
    final toastHandle = ToastService.showDownload(item.fileName);
    try {
      await DownloadService.instance.download(
        url: item.url,
        reservation: reservation,
        cancelToken: cancelToken,
        resumeFrom: item.receivedBytes,
        expectedSize: item.fileSize > 0 ? item.fileSize : null,
        shouldKeepTemporary: () => _pausing.contains(id),
        onProgress: (received, total) {
          _receivedBytes[id] = received;
          final progress = total > 0 ? received / total : -1.0;
          final now = DateTime.now().microsecondsSinceEpoch;
          final last = _lastProgressPublishMicros[id];
          if (last != null &&
              now - last < _progressPublishIntervalMicros &&
              progress < 1.0) {
            return;
          }
          _lastProgressPublishMicros[id] = now;
          toastHandle.updateProgress(progress);
          _publishDownloadNotice(
            id: id,
            fileName: item.fileName,
            progress: progress,
          );
          _updateItem(
            id,
            progress: total > 0 ? received / total : 0.0,
            fileSize: total > 0 ? total : null,
          );
        },
      );
      _updateItem(
        id,
        status: DownloadItemStatus.completed,
        progress: 1.0,
        fileModifiedAt: _fileModifiedOrNull(item.savePath),
      );
      unawaited(
        LocalNotificationService().showBrowserDownloadComplete(
          notificationId:
              LocalNotificationService.browserDownloadNotificationId(id),
          fileName: item.fileName,
        ),
      );
      toastHandle.complete(
        S.current.myBrowser_downloadComplete,
        duration: const Duration(seconds: 5),
        actionLabel: S.current.myBrowser_viewDownload,
        onAction: () => DownloadListPage.navigateTo(highlightItemId: id),
      );
    } catch (error) {
      await _onTransferError(
        id: id,
        fileName: item.fileName,
        error: error,
        reservation: reservation,
        toastHandle: toastHandle,
        expectedSize: item.fileSize > 0 ? item.fileSize : null,
      );
    } finally {
      _cancelTokens.remove(id);
      _lastProgressPublishMicros.remove(id);
      _receivedBytes.remove(id);
      _pausing.remove(id);
    }
  }

  /// 丢弃暂停下载残留的临时文件与占位文件。
  Future<void> _discardPaused(DownloadItem item) async {
    final temporaryPath = item.temporaryPath;
    if (temporaryPath == null) return;
    try {
      final reservation = DownloadService.adoptReservation(
        savePath: item.savePath,
        temporaryPath: temporaryPath,
      );
      await reservation.release();
    } catch (e) {
      debugPrint('[DownloadProvider] 清理暂停下载失败: $e');
      try {
        final temporary = File(temporaryPath);
        if (await temporary.exists()) await temporary.delete();
      } catch (_) {}
    }
  }

  /// 移除记录；已完成文件保留，正在下载的临时文件由取消流程清理。
  ///
  /// 找不到这条记录就直接返回：不能拿 `state.first` 顶替，否则连点重试时
  /// 会删掉另一条已完成下载的文件（审计 02-4）。
  void removeById(String id) {
    _cancelTokens[id]?.cancel();
    _cancelTokens.remove(id);
    final index = state.indexWhere((e) => e.id == id);
    if (index < 0) return;
    final removed = state[index];
    if (removed.status == DownloadItemStatus.paused) {
      unawaited(_discardPaused(removed));
    }
    state = state.where((e) => e.id != id).toList();
    _save();
  }

  /// 用户明确选择删除文件后才调用；失败时保留记录供重试。
  Future<void> deleteFileAndRecord(String id) async {
    final matches = state.where((item) => item.id == id);
    if (matches.isEmpty) return;
    final item = matches.first;
    if (item.status != DownloadItemStatus.completed) return;
    final file = File(item.savePath);
    if (await file.exists()) {
      // 路径可能已被「用户在 App 外删除旧文件 + 又下载了同名文件」复用。
      // 只有修改时间与完成时记录的一致才认为是同一份文件，避免误删。
      final expected = item.fileModifiedAt;
      if (expected != null) {
        final actual = (await file.stat()).modified;
        if (actual.difference(expected).abs() > const Duration(seconds: 2)) {
          removeById(id);
          ToastService.showInfo('文件已被新的下载替换，已只移除这条记录');
          return;
        }
      }
      await file.delete();
    }
    removeById(id);
  }

  /// 读取文件修改时间；文件不存在或读取失败时返回 null（旧行为）。
  static DateTime? _fileModifiedOrNull(String path) {
    try {
      final file = File(path);
      return file.existsSync() ? file.statSync().modified : null;
    } catch (_) {
      return null;
    }
  }

  /// 清除已完成的记录，不删除本地文件。
  void clearCompleted() {
    state = state
        .where((e) => e.status != DownloadItemStatus.completed)
        .toList();
    _save();
  }

  void _updateItem(
    String id, {
    String? fileName,
    String? savePath,
    DownloadItemStatus? status,
    double? progress,
    int? fileSize,
    String? error,
    DateTime? fileModifiedAt,
    String? temporaryPath,
    int? receivedBytes,
    bool updateError = false,
  }) {
    state = [
      for (final item in state)
        if (item.id == id)
          _withOptionalError(
            item.copyWith(
              fileName: fileName,
              savePath: savePath,
              status: status,
              progress: progress,
              fileSize: fileSize,
              fileModifiedAt: fileModifiedAt,
              temporaryPath: temporaryPath,
              receivedBytes: receivedBytes,
            ),
            error,
            updateError,
          )
        else
          item,
    ];
    // 只在状态变更、文件名更新或失败原因更新时持久化，避免进度更新频繁写入
    if (status != null ||
        fileName != null ||
        updateError ||
        temporaryPath != null) {
      _save();
    }
  }

  static DownloadItem _withOptionalError(
    DownloadItem item,
    String? error,
    bool updateError,
  ) {
    if (!updateError) return item;
    return item.copyWith(error: error);
  }

  /// 持久化到 SharedPreferences
  void _save() {
    final jsonStr = jsonEncode(state.map((e) => e.toJson()).toList());
    _writer.enqueue(() => _prefs.setString(_storageKey, jsonStr));
  }

  /// 获取下载目录（与其它保存入口共用同一套解析/回退逻辑）
  Future<Directory> _getDownloadDir() =>
      DownloadService.resolveDownloadDirectory();
}

final downloadProvider =
    StateNotifierProvider<DownloadNotifier, List<DownloadItem>>((ref) {
      final prefs = ref.watch(sharedPreferencesProvider);
      return DownloadNotifier(prefs);
    });
