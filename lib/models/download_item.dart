/// 下载状态
enum DownloadItemStatus { downloading, paused, completed, failed }

/// 下载记录数据模型
class DownloadItem {
  /// copyWith 的「未传」哨兵：允许把 [error] 显式清成 null。
  static const Object _unset = Object();

  final String id;
  final String url;
  final String fileName;
  final String savePath;
  final int fileSize; // 字节，0 表示未知
  final DateTime createdAt; // 本地生成，不走 TimeUtils
  final DownloadItemStatus status;
  final double progress; // 0.0 ~ 1.0
  final String? mimeType;

  /// 失败原因短文案（超时/HTTP 码/磁盘不足等，已脱敏，不含 URL）。
  /// 重试时新建记录自然清空，成功后也置空（Wave B B2）。
  final String? error;

  /// 完成时本地文件的修改时间，用于删除前确认路径仍指向本文档。
  ///
  /// 文件被用户在 App 外删除后，同名的新下载可能复用同一个路径；没有这份
  /// 身份信息就可能在删旧记录时误删新文件（QA-3 类问题）。
  final DateTime? fileModifiedAt;

  /// 暂停时保留下来的临时文件路径；没有暂停过为 null。
  ///
  /// 续传要接着这个文件追加，不能重新预留（否则旧数据会丢）。
  final String? temporaryPath;

  /// 已经写入的字节数。暂停时用它作为续传起点。
  final int receivedBytes;

  const DownloadItem({
    required this.id,
    required this.url,
    required this.fileName,
    required this.savePath,
    this.fileSize = 0,
    required this.createdAt,
    this.status = DownloadItemStatus.downloading,
    this.progress = 0,
    this.mimeType,
    this.error,
    this.fileModifiedAt,
    this.temporaryPath,
    this.receivedBytes = 0,
  });

  /// 是否可以通过 Range 从 [receivedBytes] 继续。
  bool get canResume =>
      status == DownloadItemStatus.paused &&
      temporaryPath != null &&
      receivedBytes > 0;

  DownloadItem copyWith({
    String? fileName,
    String? savePath,
    DownloadItemStatus? status,
    double? progress,
    int? fileSize,
    Object? error = _unset,
    DateTime? fileModifiedAt,
    String? temporaryPath,
    int? receivedBytes,
  }) => DownloadItem(
    id: id,
    url: url,
    fileName: fileName ?? this.fileName,
    savePath: savePath ?? this.savePath,
    fileSize: fileSize ?? this.fileSize,
    createdAt: createdAt,
    status: status ?? this.status,
    progress: progress ?? this.progress,
    mimeType: mimeType,
    error: identical(error, _unset) ? this.error : error as String?,
    fileModifiedAt: fileModifiedAt ?? this.fileModifiedAt,
    temporaryPath: temporaryPath ?? this.temporaryPath,
    receivedBytes: receivedBytes ?? this.receivedBytes,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'fileName': fileName,
    'savePath': savePath,
    'fileSize': fileSize,
    'createdAt': createdAt.toIso8601String(),
    'status': status.name,
    'progress': progress,
    'mimeType': mimeType,
    'error': error,
    'fileModifiedAt': fileModifiedAt?.toIso8601String(),
    'temporaryPath': temporaryPath,
    'receivedBytes': receivedBytes,
  };

  factory DownloadItem.fromJson(Map<String, dynamic> json) => DownloadItem(
    id: json['id'] as String,
    url: json['url'] as String,
    fileName: json['fileName'] as String,
    savePath: json['savePath'] as String,
    fileSize: json['fileSize'] as int? ?? 0,
    createdAt: DateTime.parse(json['createdAt'] as String),
    status: DownloadItemStatus.values.firstWhere(
      (e) => e.name == json['status'],
      orElse: () => DownloadItemStatus.failed,
    ),
    progress: (json['progress'] as num?)?.toDouble() ?? 0,
    mimeType: json['mimeType'] as String?,
    error: json['error'] as String?,
    fileModifiedAt: DateTime.tryParse(json['fileModifiedAt'] as String? ?? ''),
    temporaryPath: json['temporaryPath'] as String?,
    receivedBytes: json['receivedBytes'] as int? ?? 0,
  );
}
