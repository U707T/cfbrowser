import 'dart:convert';

import 'package:cfbrowser/services/browser/browser_tabs_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final service = BrowserTabsService.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    service.resetForTest();
    await service.initialize(await SharedPreferences.getInstance());
  });

  tearDown(() => service.resetForTest());

  test('后台新标签不抢走当前页面，关闭后仍可恢复', () async {
    SharedPreferences.setMockInitialValues({});
    final service = BrowserTabsService.instance..resetForTest();
    await service.initialize(await SharedPreferences.getInstance());
    final current = service.create(url: 'https://current.example.com');
    final background = service.create(
      url: 'https://background.example.com',
      activate: false,
    );
    expect(service.activeTabId.value, current.id);
    expect(service.byId(background.id), isNotNull);
    service.close(background.id);
    expect(service.reopenLastClosed()?.url, background.url);
  });

  test('坏标签不影响其它标签恢复，并保留原始数据', () async {
    final row = service.create(url: 'https://example.com/good').toJson();
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode([
      '损坏的标签行',
      {'id': 123},
      {'id': row['id'], 'url': 'javascript:void(0)'},
      row,
      row,
    ]);
    await prefs.setString('browser_tabs_v1', raw);
    service.resetForTest();
    await service.initialize(prefs);
    await Future<void>.delayed(Duration.zero);
    expect(service.tabs.value, hasLength(1));
    expect(service.active!.url, 'https://example.com/good');
    expect(prefs.getString('browser_tabs_v1_corrupt_backup'), raw);
  });

  test('达到标签上限被淘汰的普通标签仍可重新打开', () {
    final first = service.create(url: 'https://example.com/first');
    for (var i = 0; i < BrowserTabsService.maxTabs; i++) {
      service.create(url: 'https://example.com/$i');
    }
    expect(service.tabs.value, hasLength(BrowserTabsService.maxTabs));
    expect(service.byId(first.id), isNull);
    expect(service.reopenLastClosed()!.url, first.url);
  });

  test('新建标签页时用初始地址初始化历史', () {
    final tab = service.create(url: 'https://example.com/a');
    expect(tab.history, <String>['https://example.com/a']);
    expect(tab.historyIndex, 0);
    expect(tab.canGoBack, isFalse);
    expect(tab.canGoForward, isFalse);
  });

  test('非 http(s) 文档只更新当前地址，不进 URL 历史', () {
    final tab = service.create(url: 'https://example.com/a');
    service.recordNavigation(tab.id, 'about:blank', title: '空白页');

    final current = service.byId(tab.id)!;
    // 地址必须跟着走：否则切标签回来还是旧页面，后退/前进继续沿陈旧历史。
    expect(current.url, 'about:blank');
    expect(current.title, '空白页');
    expect(current.history, <String>['https://example.com/a']);
    expect(current.historyIndex, 0);
    expect(current.scrollY, 0);
  });

  test('跨域跳转时不再沿用上一页标题', () {
    final tab = service.create(url: 'https://linux.do/', title: 'L 站');
    // onUpdateVisitedHistory 不带标题（新文档的标题还没到）
    service.recordNavigation(tab.id, 'https://example.com/x');
    expect(service.byId(tab.id)!.title, isEmpty);

    service.recordNavigation(tab.id, 'https://example.com/x', title: '示例');
    expect(service.byId(tab.id)!.title, '示例');
  });

  test('前进到新页面时追加历史，回退/前进只移动指针', () {
    final tab = service.create(url: 'https://example.com/a');
    service.recordNavigation(tab.id, 'https://example.com/b');

    var current = service.byId(tab.id)!;
    expect(current.history, <String>[
      'https://example.com/a',
      'https://example.com/b',
    ]);
    expect(current.historyIndex, 1);

    expect(service.stepBack(tab.id), 'https://example.com/a');
    current = service.byId(tab.id)!;
    expect(current.historyIndex, 0);
    expect(current.url, 'https://example.com/a');
    expect(current.canGoForward, isTrue);

    // 重建 WebView 后触发的 onUpdateVisitedHistory 不应再次追加
    service.recordNavigation(tab.id, 'https://example.com/a');
    expect(service.byId(tab.id)!.history.length, 2);

    expect(service.stepForward(tab.id), 'https://example.com/b');
    expect(service.byId(tab.id)!.historyIndex, 1);
  });

  test('从历史中间打开新页面会截断前进历史', () {
    final tab = service.create(url: 'https://example.com/a');
    service.recordNavigation(tab.id, 'https://example.com/b');
    service.stepBack(tab.id);
    service.recordNavigation(tab.id, 'https://example.com/c');

    final current = service.byId(tab.id)!;
    expect(current.history, <String>[
      'https://example.com/a',
      'https://example.com/c',
    ]);
    expect(current.historyIndex, 1);
    expect(current.canGoForward, isFalse);
  });

  test('再次导航到历史里出现过的 URL 会追加，而不是把指针跳回旧项', () {
    final tab = service.create(url: 'https://example.com/a');
    service.recordNavigation(tab.id, 'https://example.com/b');
    // 从 B 点站内链接回到 A：这是新的一次导航，WebView 会截断前进历史。
    service.recordNavigation(tab.id, 'https://example.com/a');

    final current = service.byId(tab.id)!;
    expect(current.history, <String>[
      'https://example.com/a',
      'https://example.com/b',
      'https://example.com/a',
    ]);
    expect(current.historyIndex, 2);
    expect(current.canGoForward, isFalse);
  });

  test('标记为历史遍历时只移动指针，不追加', () {
    final tab = service.create(url: 'https://example.com/a');
    service.recordNavigation(tab.id, 'https://example.com/b');

    // WebView 后退：回调里看到的还是 A，但这是遍历，不是新导航。
    service.recordNavigation(
      tab.id,
      'https://example.com/a',
      historyTraversal: true,
    );
    var current = service.byId(tab.id)!;
    expect(current.history.length, 2);
    expect(current.historyIndex, 0);
    expect(current.canGoForward, isTrue);

    service.recordNavigation(
      tab.id,
      'https://example.com/b',
      historyTraversal: true,
    );
    current = service.byId(tab.id)!;
    expect(current.history.length, 2);
    expect(current.historyIndex, 1);
  });

  test('历史遍历标记与相邻项对不上时退化成普通导航', () {
    final tab = service.create(url: 'https://example.com/a');
    service.recordNavigation(tab.id, 'https://example.com/b');

    // 指针在 B，标记成遍历但目标既不是前一项也不是后一项。
    service.recordNavigation(
      tab.id,
      'https://example.com/c',
      historyTraversal: true,
    );
    final current = service.byId(tab.id)!;
    expect(current.history, <String>[
      'https://example.com/a',
      'https://example.com/b',
      'https://example.com/c',
    ]);
    expect(current.historyIndex, 2);
  });

  test('重复 URL 历史按方向移动指针，前进不会被误判成后退', () {
    final tab = service.create(url: 'https://example.com/a');
    service.recordNavigation(tab.id, 'https://example.com/b');
    // 从 B 点链接回到 A：新导航，历史变成 A→B→A，指针在索引 2。
    service.recordNavigation(tab.id, 'https://example.com/a');

    // 后退到 B。
    service.recordNavigation(
      tab.id,
      'https://example.com/b',
      historyTraversal: true,
      traversalBack: true,
    );
    expect(service.byId(tab.id)!.historyIndex, 1);

    // 再前进到第二个 A：前后相邻项都是 A，必须按方向选后一项。
    service.recordNavigation(
      tab.id,
      'https://example.com/a',
      historyTraversal: true,
      traversalBack: false,
    );
    final current = service.byId(tab.id)!;
    expect(current.historyIndex, 2);
    expect(current.canGoForward, isFalse);
    expect(current.history.length, 3);
  });

  test('关闭标签页会选中相邻标签', () {
    final first = service.create(url: 'https://example.com/1');
    final second = service.create(url: 'https://example.com/2');
    expect(service.activeTabId.value, second.id);

    final next = service.close(second.id);
    expect(next?.id, first.id);
    expect(service.tabs.value.length, 1);
  });

  test('无痕标签不写入持久化', () async {
    service.create(url: 'https://example.com/normal');
    service.create(url: 'https://example.com/secret', isPrivate: true);
    await Future<void>.delayed(Duration.zero);

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('browser_tabs_v1') ?? '';
    expect(raw, contains('https://example.com/normal'));
    expect(raw, isNot(contains('https://example.com/secret')));
  });

  test('弹窗标签不写入持久化，也不进入最近关闭', () async {
    service.create(url: 'https://example.com/normal');
    final popup = service.create(
      url: 'https://example.com/oauth?code=one-time',
      isPopup: true,
    );
    await Future<void>.delayed(Duration.zero);

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('browser_tabs_v1') ?? '';
    expect(raw, isNot(contains('code=one-time')));

    service.close(popup.id);
    expect(service.recentlyClosedCount.value, 0);
  });

  test('从持久化恢复时丢弃无痕标签', () async {
    final normal = service.create(url: 'https://example.com/normal');
    service.create(url: 'https://example.com/secret', isPrivate: true);
    await Future<void>.delayed(Duration.zero);

    service.resetForTest();
    await service.initialize(await SharedPreferences.getInstance());

    expect(service.tabs.value.map((tab) => tab.id), contains(normal.id));
    expect(service.tabs.value.any((tab) => tab.isPrivate), isFalse);
  });

  test('重新打开最近关闭的标签：恢复地址、桌面版与 URL 历史', () {
    final tab = service.create(url: 'https://example.com/a');
    service.recordNavigation(tab.id, 'https://example.com/b');
    service.setDesktopMode(tab.id, true);
    service.updateTitle(tab.id, '标题');
    expect(service.recentlyClosedCount.value, 0);

    service.close(tab.id);
    expect(service.tabs.value, isEmpty);
    expect(service.recentlyClosedCount.value, 1);

    final reopened = service.reopenLastClosed()!;
    expect(reopened.url, 'https://example.com/b');
    expect(reopened.title, '标题');
    expect(reopened.desktopMode, isTrue);
    expect(reopened.history, <String>[
      'https://example.com/a',
      'https://example.com/b',
    ]);
    expect(reopened.historyIndex, 1);
    expect(service.activeTabId.value, reopened.id);
    expect(service.reopenLastClosed(), isNull);
  });

  test('重新打开时复用当前空标签页，无痕标签与空标签不进关闭栈', () {
    final blank = service.create();
    service.create(url: 'https://example.com/a', isPrivate: true);
    service.close(service.tabs.value.last.id);
    expect(service.recentlyClosedCount.value, 0);

    service.close(blank.id);
    expect(service.recentlyClosedCount.value, 0);

    final kept = service.create(url: 'https://example.com/b');
    service.create();
    expect(service.tabs.value.length, 2);
    service.close(kept.id);
    final before = service.tabs.value.length;
    final reopened = service.reopenLastClosed()!;
    expect(reopened.url, 'https://example.com/b');
    // 空标签被这次恢复占用，没有再额外新增一个标签。
    expect(service.tabs.value.length, before);
    expect(service.tabs.value.where((item) => item.url.isEmpty), isEmpty);
    expect(service.activeTabId.value, reopened.id);
  });

  test('全部关闭后可以按关闭顺序逐个恢复（后关的先恢复）', () {
    final first = service.create(url: 'https://example.com/1');
    service.create(url: 'https://example.com/2');
    service.closeAll();
    expect(service.tabs.value, isEmpty);
    expect(first.id, isNotEmpty);
    expect(service.recentlyClosedCount.value, 2);

    expect(service.reopenLastClosed()!.url, 'https://example.com/2');
    expect(service.reopenLastClosed()!.url, 'https://example.com/1');
    expect(service.reopenLastClosed(), isNull);
  });

  test('全部关闭包含固定标签；固定只保证关闭其它时保留', () {
    final pinned = service.create(url: 'https://example.com/pinned');
    final normal = service.create(url: 'https://example.com/normal');
    service.setPinned(pinned.id, true);

    service.closeOthers(normal.id);
    expect(service.tabs.value.map((tab) => tab.id), contains(pinned.id));

    service.closeAll();
    expect(service.tabs.value, isEmpty);
    expect(service.activeTabId.value, isNull);
  });

  test('滚动位置写回标签并持久化，重启后读回', () async {
    final tab = service.create(url: 'https://example.com/a');
    service.updateScroll(tab.id, 640);
    expect(service.byId(tab.id)!.scrollY, 640);

    // 模拟进程重启：用同一份 prefs 重新 initialize。
    final prefs = await SharedPreferences.getInstance();
    await Future<void>.delayed(Duration.zero);
    service.resetForTest();
    await service.initialize(prefs);

    expect(service.byId(tab.id)!.scrollY, 640);
  });

  test('新导航把滚动位置归零，后退/前进也不沿用旧偏移', () {
    final tab = service.create(url: 'https://example.com/a');
    service.updateScroll(tab.id, 900);
    service.recordNavigation(tab.id, 'https://example.com/b');
    expect(service.byId(tab.id)!.scrollY, 0);

    service.updateScroll(tab.id, 300);
    service.stepBack(tab.id);
    expect(service.byId(tab.id)!.scrollY, 0);

    service.updateScroll(tab.id, 200);
    service.stepForward(tab.id);
    expect(service.byId(tab.id)!.scrollY, 0);
  });

  test('坏滚动值不会写进标签', () {
    final tab = service.create(url: 'https://example.com/a');
    service.updateScroll(tab.id, -10);
    expect(service.byId(tab.id)!.scrollY, 0);
    service.updateScroll(tab.id, double.nan);
    expect(service.byId(tab.id)!.scrollY, 0);
    // 标签已经关掉时更新滚动位置是 no-op，不应抛异常。
    service.updateScroll('not-a-tab', 100);
  });

  test('重新打开关闭的标签保留滚动位置', () {
    final tab = service.create(url: 'https://example.com/a');
    service.updateScroll(tab.id, 700);
    service.close(tab.id);
    final reopened = service.reopenLastClosed()!;
    expect(reopened.scrollY, 700);
  });

  test('固定标签排在最前，取消固定后留在普通分组首位', () {
    final a = service.create(url: 'https://example.com/a');
    final b = service.create(url: 'https://example.com/b');
    final c = service.create(url: 'https://example.com/c');

    service.setPinned(c.id, true);
    expect(service.tabs.value.map((tab) => tab.id), [c.id, a.id, b.id]);

    // 与主流浏览器一致：取消固定后排在「固定组之后的第一位」，不跳回原位。
    service.setPinned(c.id, false);
    expect(service.tabs.value.map((tab) => tab.id), [c.id, a.id, b.id]);
  });

  test('拖拽只在同一分组内生效', () {
    final a = service.create(url: 'https://example.com/a');
    final b = service.create(url: 'https://example.com/b');
    final pinned = service.create(url: 'https://example.com/pinned');
    service.setPinned(pinned.id, true);

    // 固定组在前：pinned, a, b
    service.moveTab(1, 2);
    expect(service.tabs.value.map((tab) => tab.id), [pinned.id, b.id, a.id]);

    // 把普通标签拖进固定分组：应被拒绝，顺序不变
    service.moveTab(1, 0);
    expect(service.tabs.value.map((tab) => tab.id), [pinned.id, b.id, a.id]);
  });

  test('关闭其它标签保留固定标签与当前标签', () {
    final pinned = service.create(url: 'https://example.com/pinned');
    final middle = service.create(url: 'https://example.com/middle');
    final current = service.create(url: 'https://example.com/current');
    service.setPinned(pinned.id, true);

    service.closeOthers(current.id);

    final ids = service.tabs.value.map((tab) => tab.id).toList();
    expect(ids, containsAll([pinned.id, current.id]));
    expect(ids, isNot(contains(middle.id)));
    expect(service.activeTabId.value, current.id);
    // 被关掉的那条仍可恢复
    expect(service.recentlyClosed.any((tab) => tab.id == middle.id), isTrue);
  });

  test('关闭其它标签时当前标签被固定也会保留', () {
    final pinned = service.create(url: 'https://example.com/pinned');
    final other = service.create(url: 'https://example.com/other');
    service.setPinned(pinned.id, true);

    service.closeOthers(pinned.id);

    expect(service.tabs.value.map((tab) => tab.id), [pinned.id]);
    expect(service.activeTabId.value, pinned.id);
    expect(service.byId(other.id), isNull);
  });
}
