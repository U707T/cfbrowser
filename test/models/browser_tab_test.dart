import 'package:cfbrowser/models/browser_tab.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  BrowserTab buildTab({double scrollY = 0}) => BrowserTab(
    id: 'tab-1',
    url: 'https://example.com/a',
    title: 'A',
    history: const <String>['https://example.com/a'],
    historyIndex: 0,
    updatedAt: DateTime.utc(2026, 11, 29),
    scrollY: scrollY,
  );

  test('滚动位置随 JSON 往返', () {
    final restored = BrowserTab.fromJson(buildTab(scrollY: 1234.5).toJson());
    expect(restored.scrollY, 1234.5);
  });

  test('恢复历史会过滤非法地址、执行上限并保留当前位置', () {
    final data = buildTab().toJson();
    data['history'] = [
      'javascript:alert(1)',
      ...List.generate(130, (i) => 'https://example.com/$i'),
    ];
    data['historyIndex'] = 110;
    final tab = BrowserTab.fromJson(data);
    expect(tab.history, hasLength(100));
    expect(tab.history[tab.historyIndex], 'https://example.com/109');
    expect(tab.history.any((url) => url.startsWith('javascript:')), isFalse);
    data['history'] = [];
    expect(BrowserTab.fromJson(data).historyIndex, -1);
  });

  test('老数据缺少 scrollY 时按 0 处理', () {
    final json = buildTab().toJson()..remove('scrollY');
    expect(BrowserTab.fromJson(json).scrollY, 0);
  });

  test('坏滚动数据一律回落到 0', () {
    final json = buildTab(scrollY: 88).toJson();
    for (final bad in <Object?>[-5, double.nan, double.infinity, 'x', null]) {
      json['scrollY'] = bad;
      expect(
        BrowserTab.fromJson(Map<String, dynamic>.from(json)).scrollY,
        0,
        reason: 'scrollY=$bad 应被丢弃',
      );
    }
  });

  test('copyWith 不改动未指定的滚动位置', () {
    final tab = buildTab(scrollY: 800);
    expect(tab.copyWith(title: 'B').scrollY, 800);
    expect(tab.copyWith(scrollY: 0).scrollY, 0);
  });
}
