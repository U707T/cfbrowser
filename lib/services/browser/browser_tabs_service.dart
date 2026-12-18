import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/browser_tab.dart';
import 'browser_url.dart';
import 'browser_storage_recovery.dart';

/// 全局标签页状态。
///
/// 只保存「地址 + URL 级历史」，不持有 WebView 控制器。WebViewPage 在
/// 切标签时用 [BrowserTab.url] 重建页面，后退/前进先走 WebView 自己的
/// 历史，走不通时再用这里的历史补位。
class BrowserTabsService {
  BrowserTabsService._();

  static final BrowserTabsService instance = BrowserTabsService._();

  static const String _tabsKey = 'browser_tabs_v1';
  static const String _activeKey = 'browser_tabs_active_v1';

  /// 每个标签最多保留的 URL 历史条数，防止长期浏览把 prefs 撑大。
  static const int maxHistoryPerTab = 100;

  /// 标签总数上限。超过时关闭最早的非当前标签，避免无上限增长。
  static const int maxTabs = 50;

  /// 最近关闭的标签最多记多少个；只存在内存，不写盘（关掉的页面可能含
  /// 隐私内容，也不应在重启后复活）。
  static const int maxRecentlyClosed = 20;

  final ValueNotifier<List<BrowserTab>> tabs = ValueNotifier<List<BrowserTab>>(
    const <BrowserTab>[],
  );

  final ValueNotifier<String?> activeTabId = ValueNotifier<String?>(null);

  SharedPreferences? _prefs;
  final _writer = BrowserStorageWriter();
  int _idSequence = 0;

  /// 最近关闭的标签（栈顶最新），只在内存里，供「重新打开」使用。
  final List<BrowserTab> _recentlyClosed = <BrowserTab>[];

  /// 最近关闭的标签数量（界面据此显示「重新打开」）。
  final ValueNotifier<int> recentlyClosedCount = ValueNotifier<int>(0);

  /// 最近关闭的标签，栈顶在前；无痕标签不会进入。
  List<BrowserTab> get recentlyClosed =>
      List<BrowserTab>.unmodifiable(_recentlyClosed.reversed);

  Future<void> initialize(SharedPreferences prefs) async {
    if (_prefs != null) return;
    _prefs = prefs;
    final raw = readBrowserStorage(prefs, _tabsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final restored = <BrowserTab>[];
          final ids = <String>{};
          for (final item in decoded) {
            if (item is! Map) {
              preserveBrowserStorage(prefs, _tabsKey, raw);
              continue;
            }
            try {
              final tab = BrowserTab.fromJson(
                item.map((key, value) => MapEntry(key.toString(), value)),
              );
              if (tab.isPrivate) continue;
              // 旧版本可能把普通 window.open 弹窗写进了磁盘；不要复活。
              if (tab.isPopup) continue;
              if (tab.id.isEmpty ||
                  (tab.url.isNotEmpty && !BrowserUrl.isWebUrl(tab.url))) {
                preserveBrowserStorage(prefs, _tabsKey, raw);
                continue;
              }
              if (!ids.add(tab.id)) continue;
              restored.add(tab);
              if (restored.length >= maxTabs) break;
            } catch (_) {
              preserveBrowserStorage(prefs, _tabsKey, raw);
            }
          }
          if (restored.isNotEmpty) {
            tabs.value = List<BrowserTab>.unmodifiable(restored);
          }
        } else {
          preserveBrowserStorage(prefs, _tabsKey, raw);
        }
      } catch (e) {
        preserveBrowserStorage(prefs, _tabsKey, raw);
        debugPrint('[BrowserTabs] 恢复标签页失败: $e');
      }
    }
    final storedActive = readBrowserStorage(prefs, _activeKey);
    final active = storedActive == null ? null : byId(storedActive);
    activeTabId.value =
        active?.id ?? (tabs.value.isEmpty ? null : tabs.value.first.id);
  }

  BrowserTab? byId(String id) {
    for (final tab in tabs.value) {
      if (tab.id == id) return tab;
    }
    return null;
  }

  BrowserTab? get active {
    final id = activeTabId.value;
    return id == null ? null : byId(id);
  }

  /// 新建标签页。空 [url] 表示新标签页（显示快捷入口）。
  ///
  /// [scrollY] 只在「重新打开关闭的标签」时传入，用来接回原阅读位置。
  BrowserTab create({
    String url = '',
    String title = '',
    bool isPrivate = false,
    bool isPopup = false,
    bool activate = true,
    bool desktopMode = false,
    double scrollY = 0,
  }) {
    final cleanUrl = url.trim();
    final history = _isWebUrl(cleanUrl) ? <String>[cleanUrl] : const <String>[];
    final tab = BrowserTab(
      id: _nextId(),
      url: cleanUrl,
      title: title.trim(),
      history: history,
      historyIndex: history.isEmpty ? -1 : 0,
      updatedAt: DateTime.now(),
      isPrivate: isPrivate,
      isPopup: isPopup,
      desktopMode: desktopMode,
      scrollY: _sanitizeScrollY(scrollY),
    );

    final list = <BrowserTab>[...tabs.value];
    // 超过上限时先关掉最早的非当前标签，保持行为可预期。
    while (list.length >= maxTabs && list.isNotEmpty) {
      final victim = list.firstWhere(
        (item) => item.id != activeTabId.value,
        orElse: () => list.first,
      );
      list.remove(victim);
      _rememberClosed(victim);
    }
    list.add(tab);
    _emit(list);
    if (activate || activeTabId.value == null) activeTabId.value = tab.id;
    _persist();
    return tab;
  }

  void setActive(String? id) {
    if (id != null && byId(id) == null) return;
    if (activeTabId.value == id) return;
    activeTabId.value = id;
    _persist();
  }

  /// 关闭标签页，返回关闭后应当展示的标签（没有则为 null）。
  BrowserTab? close(String id) {
    final list = <BrowserTab>[...tabs.value];
    final index = list.indexWhere((tab) => tab.id == id);
    if (index < 0) return active;
    final wasActive = activeTabId.value == id;
    final closed = list.removeAt(index);
    _rememberClosed(closed);
    _emit(list);
    if (list.isEmpty) {
      activeTabId.value = null;
      _persist();
      return null;
    }
    if (wasActive) {
      final next = list[index.clamp(0, list.length - 1).toInt()];
      activeTabId.value = next.id;
      _persist();
      return next;
    }
    _persist();
    return active;
  }

  void closeAll() {
    final activeId = activeTabId.value;
    final closing = <BrowserTab>[
      for (final tab in tabs.value)
        if (tab.id != activeId) tab,
      for (final tab in tabs.value)
        if (tab.id == activeId) tab,
    ];
    for (final tab in closing) {
      _rememberClosed(tab);
    }
    _emit(const <BrowserTab>[]);
    activeTabId.value = null;
    _persist();
  }

  /// 重新打开最近关闭的那个标签；没有可恢复的标签时返回 null。
  ///
  /// 只恢复地址、标题、桌面版设置与 URL 级历史，不恢复页面状态（与切标签
  /// 的既有语义一致）。当前标签为空标签页时会先把它关掉，避免恢复后
  /// 多出一个空白页。
  BrowserTab? reopenLastClosed() {
    while (_recentlyClosed.isNotEmpty) {
      final closed = _recentlyClosed.removeLast();
      _syncClosedCount();
      final blankActive = active;
      final reuseBlank =
          blankActive != null &&
          blankActive.url.isEmpty &&
          !blankActive.isPrivate;
      if (reuseBlank) {
        _emit(<BrowserTab>[
          for (final tab in tabs.value)
            if (tab.id != blankActive.id) tab,
        ]);
        if (activeTabId.value == blankActive.id) activeTabId.value = null;
      }
      final reopened = create(
        url: closed.url,
        title: closed.title,
        desktopMode: closed.desktopMode,
        scrollY: closed.scrollY,
      );
      if (closed.history.isNotEmpty) {
        final history = closed.history;
        _replaceAt(
          _indexOf(reopened.id),
          reopened.copyWith(
            history: List<String>.unmodifiable(history),
            historyIndex: closed.historyIndex
                .clamp(0, history.length - 1)
                .toInt(),
          ),
        );
      }
      return byId(reopened.id);
    }
    return null;
  }

  void _rememberClosed(BrowserTab tab) {
    if (tab.isPrivate || tab.isPopup || tab.url.isEmpty) return;
    _recentlyClosed.add(tab);
    if (_recentlyClosed.length > maxRecentlyClosed) {
      _recentlyClosed.removeRange(
        0,
        _recentlyClosed.length - maxRecentlyClosed,
      );
    }
    _syncClosedCount();
  }

  void _syncClosedCount() {
    recentlyClosedCount.value = _recentlyClosed.length;
  }

  void updateTitle(String id, String title) {
    final clean = title.trim();
    if (clean.isEmpty) return;
    final index = _indexOf(id);
    if (index < 0) return;
    final tab = tabs.value[index];
    if (tab.title == clean) return;
    _replaceAt(index, tab.copyWith(title: clean, updatedAt: DateTime.now()));
  }

  void setDesktopMode(String id, bool enabled) {
    final index = _indexOf(id);
    if (index < 0) return;
    final tab = tabs.value[index];
    if (tab.desktopMode == enabled) return;
    _replaceAt(
      index,
      tab.copyWith(desktopMode: enabled, updatedAt: DateTime.now()),
    );
  }

  /// 记录标签当前的纵向滚动位置（CSS 像素）。
  ///
  /// 只在切标签 / 关页 / 进后台时调用，不跟随每次滚动，避免滚动时反复
  /// 序列化整份标签列表。差值小于 1 px 视为没动，不触发写盘。
  void updateScroll(String id, double offset) {
    final index = _indexOf(id);
    if (index < 0) return;
    final tab = tabs.value[index];
    final next = _sanitizeScrollY(offset);
    if ((tab.scrollY - next).abs() < 1) return;
    _replaceAt(index, tab.copyWith(scrollY: next));
  }

  static double _sanitizeScrollY(double value) {
    if (!value.isFinite || value <= 0) return 0;
    // 页面高度异常时不至于写进一个天文数字。
    return value > 10000000 ? 10000000 : value;
  }

  /// 切换标签的固定状态。
  ///
  /// 固定后标签始终排在列表最前，「关闭其它」时保留；「全部关闭」仍会
  /// 关闭包括固定标签在内的所有标签（按钮语义是字面上的全部关闭）。
  void setPinned(String id, bool pinned) {
    final index = _indexOf(id);
    if (index < 0) return;
    final tab = tabs.value[index];
    if (tab.pinned == pinned) return;
    final list = <BrowserTab>[...tabs.value];
    list[index] = tab.copyWith(pinned: pinned, updatedAt: DateTime.now());
    _emit(_sorted(list));
  }

  /// 用户拖拽调整标签顺序。
  ///
  /// [newIndex] 与 Flutter `onReorderItem` 的语义一致：已经按「移除旧项后」
  /// 的列表计算过，不要再自行做 `> oldIndex` 的位移修正。
  /// 固定标签始终在前，所以只允许在同一分组内移动；跨分组拖动会被夹到
  /// 当前分组边界，避免「固定的反而不固定」。
  void moveTab(int oldIndex, int newIndex) {
    final list = _sorted(tabs.value);
    if (oldIndex < 0 || oldIndex >= list.length) return;
    final target = newIndex.clamp(0, list.length - 1).toInt();
    if (target == oldIndex) return;
    final moving = list[oldIndex];
    final pinnedCount = list.where((tab) => tab.pinned).length;
    final withinPinned = target < pinnedCount;
    if (moving.pinned != withinPinned) return;

    final reordered = <BrowserTab>[...list];
    reordered.removeAt(oldIndex);
    reordered.insert(target, moving);
    _emit(_sorted(reordered));
  }

  /// 关闭除 [id] 之外的标签，固定标签保留。
  void closeOthers(String id) {
    final kept = <BrowserTab>[
      for (final tab in tabs.value)
        if (tab.id == id || tab.pinned) tab,
    ];
    if (kept.length == tabs.value.length) return;
    for (final tab in tabs.value) {
      if (tab.id == id || tab.pinned) continue;
      _rememberClosed(tab);
    }
    _emit(_sorted(kept));
    if (!kept.any((tab) => tab.id == activeTabId.value)) {
      activeTabId.value = kept.isEmpty ? null : kept.first.id;
    }
    _persist();
  }

  /// 固定标签在前，其余保持原有相对顺序。
  static List<BrowserTab> _sorted(Iterable<BrowserTab> input) {
    final list = <BrowserTab>[...input];
    final pinned = list.where((tab) => tab.pinned).toList();
    final rest = list.where((tab) => !tab.pinned).toList();
    return <BrowserTab>[...pinned, ...rest];
  }

  /// 记录一次页面导航，同时同步标签的 URL 级历史。
  ///
  /// [historyTraversal] 表示这次导航来自 WebView 自己的后退/前进，而不是
  /// 一次新的页面跳转。回调里两者长得一模一样（都是「URL 变成了历史里的
  /// 某一项」），只有调用方知道区别，所以必须由调用方标记。
  /// [traversalBack] 进一步说明方向；同一 URL 在历史里出现两次时（A→B→A），
  /// 只靠 URL 会把「前进到第二个 A」误判成「后退到第一个 A」。
  /// - `historyTraversal: true`：只把指针移到相邻项；对不上相邻项时退化成
  ///   普通导航；
  /// - `historyTraversal: false`：截断前进历史后追加。**不能**因为 URL 在
  ///   历史里出现过就跳回旧项 —— 那样从 B 点链接回到 A 时，前进按钮会指向
  ///   一个 WebView 已经截断掉的页面。
  void recordNavigation(
    String id,
    String url, {
    String? title,
    bool historyTraversal = false,
    bool? traversalBack,
  }) {
    final index = _indexOf(id);
    if (index < 0) return;
    final tab = tabs.value[index];
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty) return;

    if (!_isWebUrl(cleanUrl)) {
      // 非 http(s) 文档（about:blank、blob、file）不进 URL 级历史，但当前
      // 地址必须跟着走：否则切标签回来还是旧页面，后退/前进也继续沿着
      // 一条陈旧的历史走。
      final cleanTitle = title?.trim() ?? '';
      final urlChanged = tab.url != cleanUrl;
      if (!urlChanged && (cleanTitle.isEmpty || cleanTitle == tab.title)) {
        return;
      }
      _replaceAt(
        index,
        tab.copyWith(
          url: cleanUrl,
          title: cleanTitle.isNotEmpty
              ? cleanTitle
              : (urlChanged ? '' : tab.title),
          scrollY: urlChanged ? 0 : tab.scrollY,
          updatedAt: DateTime.now(),
        ),
      );
      return;
    }

    final history = <String>[...tab.history];
    var historyIndex = tab.historyIndex;
    final prevMatches =
        historyIndex > 0 && history[historyIndex - 1] == cleanUrl;
    final nextMatches =
        historyIndex + 1 < history.length &&
        history[historyIndex + 1] == cleanUrl;

    if (history.isEmpty || historyIndex < 0) {
      history.add(cleanUrl);
      historyIndex = 0;
    } else if (history[historyIndex] == cleanUrl) {
      // 同一页面：标题可能后到，历史不动。
    } else if (historyTraversal && traversalBack == true && prevMatches) {
      // WebView 后退（方向已知时只认对应方向，避免重复 URL 歧义）。
      historyIndex -= 1;
    } else if (historyTraversal && traversalBack == false && nextMatches) {
      // WebView 前进。
      historyIndex += 1;
    } else if (historyTraversal && traversalBack == null && prevMatches) {
      // 老调用方不带方向：保留原来的双向兜底。
      historyIndex -= 1;
    } else if (historyTraversal && traversalBack == null && nextMatches) {
      historyIndex += 1;
    } else {
      // 从当前项之后截断，再追加新页面。
      history.removeRange(historyIndex + 1, history.length);
      history.add(cleanUrl);
      historyIndex = history.length - 1;
    }

    if (history.length > maxHistoryPerTab) {
      final drop = history.length - maxHistoryPerTab;
      history.removeRange(0, drop);
      historyIndex = (historyIndex - drop).clamp(0, history.length - 1).toInt();
    }

    final urlChanged = tab.url != cleanUrl;
    final nextTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : (urlChanged ? '' : tab.title);
    _replaceAt(
      index,
      tab.copyWith(
        url: cleanUrl,
        title: nextTitle,
        history: List<String>.unmodifiable(history),
        historyIndex: historyIndex,
        // 换了文档，上一页的滚动位置不再适用于这一页。
        scrollY: urlChanged ? 0 : tab.scrollY,
        updatedAt: DateTime.now(),
      ),
    );
  }

  /// WebView 没有后退历史时，用标签自己的 URL 历史补位。
  String? stepBack(String id) {
    final index = _indexOf(id);
    if (index < 0) return null;
    final tab = tabs.value[index];
    if (!tab.canGoBack) return null;
    final nextIndex = tab.historyIndex - 1;
    final url = tab.history[nextIndex];
    _replaceAt(
      index,
      tab.copyWith(
        url: url,
        title: '',
        historyIndex: nextIndex,
        // 后退由 WebView 自己恢复位置；这里先清掉，避免把上一页的偏移
        // 带到重建后的文档上。
        scrollY: 0,
        updatedAt: DateTime.now(),
      ),
    );
    return url;
  }

  String? stepForward(String id) {
    final index = _indexOf(id);
    if (index < 0) return null;
    final tab = tabs.value[index];
    if (!tab.canGoForward) return null;
    final nextIndex = tab.historyIndex + 1;
    final url = tab.history[nextIndex];
    _replaceAt(
      index,
      tab.copyWith(
        url: url,
        title: '',
        historyIndex: nextIndex,
        scrollY: 0,
        updatedAt: DateTime.now(),
      ),
    );
    return url;
  }

  /// 仅测试用：清空内存与持久化句柄，让 initialize 可以重新执行。
  @visibleForTesting
  void resetForTest() {
    _prefs = null;
    tabs.value = const <BrowserTab>[];
    activeTabId.value = null;
    _recentlyClosed.clear();
    _syncClosedCount();
    _idSequence = 0;
  }

  int _indexOf(String id) {
    return tabs.value.indexWhere((tab) => tab.id == id);
  }

  void _replaceAt(int index, BrowserTab tab) {
    final list = <BrowserTab>[...tabs.value];
    list[index] = tab;
    _emit(list);
  }

  void _emit(List<BrowserTab> list) {
    tabs.value = List<BrowserTab>.unmodifiable(list);
    _persist();
  }

  void _persist() {
    final prefs = _prefs;
    if (prefs == null) return;
    final persisted = tabs.value
        .where((tab) => !tab.isPrivate && !tab.isPopup)
        .toList();
    final json = jsonEncode(persisted.map((tab) => tab.toJson()).toList());
    final active = activeTabId.value;
    final activeTab = active == null ? null : byId(active);
    _writer.enqueue(() async {
      if (!await prefs.setString(_tabsKey, json)) return false;
      return activeTab == null || activeTab.isPrivate || activeTab.isPopup
          ? prefs.remove(_activeKey)
          : prefs.setString(_activeKey, activeTab.id);
    });
  }

  String _nextId() {
    _idSequence = (_idSequence + 1) % 0x10000;
    final now = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    return 'tab-$now-${_idSequence.toRadixString(36)}';
  }

  static bool _isWebUrl(String url) {
    return BrowserUrl.isWebUrl(url);
  }
}
