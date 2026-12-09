import '../services/browser/browser_privacy.dart';
import '../services/browser/browser_url.dart';
import '../utils/time_utils.dart';

/// 浏览器标签页。
///
/// cfbrowser 的标签页是「轻量级」的：不保持后台 WebView 常驻，只保存
/// 当前地址、一条 URL 级历史与滚动位置。切回标签页时用保存的地址重建
/// WebView，后退/前进优先走 WebView 自己的历史，走不通时再回落到这里的历史。
///
/// 这样做的代价是切标签会丢未提交的表单和媒体播放进度，收益是：
/// - 标签页数量不受 WebView 内存占用限制；
/// - 标签列表可以持久化，App 重启后仍能恢复；
/// - 不需要把 WebViewPage 重构成多 WebView 的 IndexedStack。
class BrowserTab {
  const BrowserTab({
    required this.id,
    required this.url,
    required this.title,
    required this.history,
    required this.historyIndex,
    required this.updatedAt,
    this.isPrivate = false,
    this.isPopup = false,
    this.pinned = false,
    this.desktopMode = false,
    this.scrollY = 0,
  });

  final String id;
  final String url;
  final String title;

  /// URL 级历史，按访问顺序排列。
  final List<String> history;

  /// [history] 中当前所在的位置；空历史为 -1。
  final int historyIndex;

  final DateTime updatedAt;

  /// 无痕标签页：不写浏览历史、不灌入站点登录态，也不参与持久化。
  final bool isPrivate;

  /// 网页 `window.open` 开出的临时弹窗：不持久化，也不进入「最近关闭」。
  ///
  /// OAuth/支付弹窗的 URL 常带一次性 `code`/`state`，关闭后不应被当成普通
  /// 标签恢复。
  final bool isPopup;

  /// 固定标签：始终排在标签列表最前，且「全部关闭/关闭其它」时保留。
  final bool pinned;

  /// 桌面版网站（覆盖 User-Agent）。
  final bool desktopMode;

  /// 上次离开该标签时的纵向滚动位置（CSS 像素）。
  ///
  /// 只在切标签 / 关页 / 进后台时写回；新导航会归零，后退/前进仍由
  /// WebView 自己恢复。它是「读到哪里」的近似值，不保证像素级精确。
  final double scrollY;

  bool get canGoBack => historyIndex > 0 && history.isNotEmpty;

  bool get canGoForward =>
      historyIndex >= 0 && historyIndex < history.length - 1;

  String? get backUrl => canGoBack ? history[historyIndex - 1] : null;

  String? get forwardUrl => canGoForward ? history[historyIndex + 1] : null;

  /// 标签列表 / 地址栏里显示的标题。
  String get displayTitle {
    final trimmed = title.trim();
    if (trimmed.isNotEmpty) return trimmed;
    final host = Uri.tryParse(url)?.host;
    if (host != null && host.isNotEmpty) return host;
    return isPrivate ? BrowserPrivacy.tabLabel : '新标签页';
  }

  BrowserTab copyWith({
    String? url,
    String? title,
    List<String>? history,
    int? historyIndex,
    DateTime? updatedAt,
    bool? isPrivate,
    bool? isPopup,
    bool? pinned,
    bool? desktopMode,
    double? scrollY,
  }) {
    return BrowserTab(
      id: id,
      url: url ?? this.url,
      title: title ?? this.title,
      history: history ?? this.history,
      historyIndex: historyIndex ?? this.historyIndex,
      updatedAt: updatedAt ?? this.updatedAt,
      isPrivate: isPrivate ?? this.isPrivate,
      isPopup: isPopup ?? this.isPopup,
      pinned: pinned ?? this.pinned,
      desktopMode: desktopMode ?? this.desktopMode,
      scrollY: scrollY ?? this.scrollY,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'url': url,
      'title': title,
      'history': history,
      'historyIndex': historyIndex,
      'updatedAt': updatedAt.toIso8601String(),
      'isPrivate': isPrivate,
      'isPopup': isPopup,
      'pinned': pinned,
      'desktopMode': desktopMode,
      'scrollY': scrollY,
    };
  }

  factory BrowserTab.fromJson(Map<String, dynamic> json) {
    final rawHistory = json['history'];
    final history = <String>[];
    final rawIndex = json['historyIndex'];
    var index = -1;
    if (rawHistory is List && rawHistory.isNotEmpty) {
      final originalIndex = rawIndex is int && rawIndex >= 0
          ? rawIndex.clamp(0, rawHistory.length - 1)
          : rawHistory.length - 1;
      for (var i = 0; i < rawHistory.length; i++) {
        final value = rawHistory[i];
        if (value is! String || !BrowserUrl.isWebUrl(value)) continue;
        history.add(value);
        if (i <= originalIndex) index = history.length - 1;
      }
    }
    if (history.isNotEmpty && index < 0) index = 0;
    // 保留当前位置及其附近历史，恢复时也执行上限。
    if (history.length > 100) {
      final start = (index - 99).clamp(0, history.length - 100);
      final kept = history.sublist(start, start + 100);
      history
        ..clear()
        ..addAll(kept);
      index -= start;
    }
    return BrowserTab(
      id: json['id'] as String? ?? '',
      url: json['url'] as String? ?? '',
      title: json['title'] as String? ?? '',
      history: history,
      historyIndex: index,
      updatedAt:
          TimeUtils.parseUtcTime(json['updatedAt'] as String?) ??
          DateTime.now(),
      isPrivate: json['isPrivate'] as bool? ?? false,
      isPopup: json['isPopup'] as bool? ?? false,
      pinned: json['pinned'] as bool? ?? false,
      desktopMode: json['desktopMode'] as bool? ?? false,
      scrollY: _parseScrollY(json['scrollY']),
    );
  }

  /// 老版本没有 `scrollY`，坏数据（负数 / NaN / 字符串）一律当 0。
  static double _parseScrollY(Object? raw) {
    final value = raw is num ? raw.toDouble() : 0.0;
    if (!value.isFinite || value <= 0) return 0;
    return value;
  }
}
