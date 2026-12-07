import 'package:cfbrowser/services/browser/browser_privacy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);
  test('Android 和 Linux 不调用会清空全局 Cookie 的无痕实现', () {
    for (final platform in [TargetPlatform.android, TargetPlatform.linux]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(BrowserPrivacy.isolatesSession, isFalse);
      expect(BrowserPrivacy.tabLabel, '不记历史标签页');
      expect(BrowserPrivacy.description, contains('共享 Cookie'));
    }
  });
  test('WebView2 使用独立 InPrivate 会话', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(BrowserPrivacy.isolatesSession, isTrue);
  });
}
