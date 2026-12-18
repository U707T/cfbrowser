import 'package:cfbrowser/services/browser/browser_file_chooser.dart';
import 'package:cfbrowser/services/browser/browser_runtime_permissions.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('网页文件选择器桥接', () {
    test('取消时明确告诉 WebView 由客户端处理且没有文件', () {
      final response = BrowserFileChooser.cancelled();
      expect(response.handledByClient, isTrue);
      expect(response.filePaths, isNull);
    });

    test('Android 返回 file URI，Linux 保留本地路径', () {
      const path = '/data/user/0/app/cache/my report.pdf';
      final android = BrowserFileChooser.responseForPaths([
        path,
      ], android: true);
      expect(android.handledByClient, isTrue);
      expect(android.filePaths, [Uri.file(path).toString()]);
      expect(android.filePaths!.single, startsWith('file:///'));

      final linux = BrowserFileChooser.responseForPaths([path], android: false);
      expect(linux.filePaths, [path]);
    });

    test('accept 全部是同一种媒体时收窄选择器，混合类型保持任意文件', () {
      expect(BrowserFileChooser.pickerTypeForAcceptTypes([]), FileType.any);
      expect(
        BrowserFileChooser.pickerTypeForAcceptTypes(['image/png', 'image/*']),
        FileType.image,
      );
      expect(
        BrowserFileChooser.pickerTypeForAcceptTypes(['video/mp4']),
        FileType.video,
      );
      expect(
        BrowserFileChooser.pickerTypeForAcceptTypes(['audio/mpeg']),
        FileType.audio,
      );
      expect(
        BrowserFileChooser.pickerTypeForAcceptTypes([
          'image/png',
          'application/pdf',
        ]),
        FileType.any,
      );
      expect(
        BrowserFileChooser.pickerTypeForAcceptTypes(['.pdf', '.docx']),
        FileType.any,
      );
    });
  });

  group('网页设备权限映射', () {
    test('摄像头、麦克风与组合请求映射到对应系统权限', () {
      expect(
        BrowserRuntimePermissions.wantsCamera([PermissionResourceType.CAMERA]),
        isTrue,
      );
      expect(
        BrowserRuntimePermissions.wantsCamera([
          PermissionResourceType.MICROPHONE,
        ]),
        isFalse,
      );
      expect(
        BrowserRuntimePermissions.wantsMicrophone([
          PermissionResourceType.CAMERA_AND_MICROPHONE,
        ]),
        isTrue,
      );
      expect(
        BrowserRuntimePermissions.wantsCamera([
          PermissionResourceType.CAMERA_AND_MICROPHONE,
        ]),
        isTrue,
      );
    });

    test('定位与其他资源不会误判成摄像头或麦克风', () {
      expect(
        BrowserRuntimePermissions.isGeolocation(
          PermissionResourceType.GEOLOCATION,
        ),
        isTrue,
      );
      expect(
        BrowserRuntimePermissions.wantsCamera([
          PermissionResourceType.GEOLOCATION,
        ]),
        isFalse,
      );
      expect(
        BrowserRuntimePermissions.wantsMicrophone([
          PermissionResourceType.MIDI_SYSEX,
        ]),
        isFalse,
      );
    });
  });
}
