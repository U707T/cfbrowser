import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 网页 `<input type="file">` 的系统文件选择器桥接。
///
/// Android / Linux 的 WebView 插件自带 `onShowFileChooser` 回调，由 Dart
/// 选文件后把路径交还给页面；Windows 端插件没有该回调时保持引擎默认行为。
class BrowserFileChooser {
  BrowserFileChooser._();

  static ShowFileChooserResponse cancelled() {
    return ShowFileChooserResponse(filePaths: null, handledByClient: true);
  }

  /// 处理网页发起的文件选择请求；用户取消时明确通知页面取消。
  static Future<ShowFileChooserResponse> pick(
    ShowFileChooserRequest request,
  ) async {
    final allowMultiple =
        request.mode == ShowFileChooserRequestMode.OPEN_MULTIPLE;
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: allowMultiple,
      type: pickerTypeForAcceptTypes(request.acceptTypes),
    );
    if (result == null) return cancelled();
    final paths = [
      for (final file in result.files)
        if (file.path != null && file.path!.isNotEmpty) file.path!,
    ];
    if (paths.isEmpty) return cancelled();
    return responseForPaths(paths, android: Platform.isAndroid);
  }

  /// 只把单纯的图片/视频/音频 accept 映射成对应类型；其余交给网页继续校验，
  /// 不因为 MIME 映射不完整而把合法文件挡在选择器外。
  static FileType pickerTypeForAcceptTypes(List<String> acceptTypes) {
    final normalized = acceptTypes
        .map((value) => value.trim().toLowerCase())
        .where((value) => value.isNotEmpty)
        .toList();
    if (normalized.isEmpty) return FileType.any;
    if (normalized.every((value) => value.startsWith('image/'))) {
      return FileType.image;
    }
    if (normalized.every((value) => value.startsWith('video/'))) {
      return FileType.video;
    }
    if (normalized.every((value) => value.startsWith('audio/'))) {
      return FileType.audio;
    }
    return FileType.any;
  }

  /// Android 的 ValueCallback 需要 `file:` URI；Linux 的 WPE 请求选择器
  /// 需要本地文件路径，传 URI 会找不到文件。
  static ShowFileChooserResponse responseForPaths(
    List<String> paths, {
    required bool android,
  }) {
    final values = [
      for (final path in paths)
        if (android) Uri.file(path).toString() else path,
    ];
    return ShowFileChooserResponse(filePaths: values, handledByClient: true);
  }
}
