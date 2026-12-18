import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:flutter/material.dart';
import 'package:app_icons/app_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../constants.dart';
import '../models/browser_tab.dart';
import '../services/browser/browser_scope_service.dart';
import '../services/browser/browser_tabs_service.dart';
import '../services/browser/browser_predictive_back.dart';
import '../services/browser/browser_file_chooser.dart';
import '../services/browser/browser_runtime_permissions.dart';
import '../services/browser/browser_search_engine.dart';
import '../services/browser/browser_url.dart';
import '../services/browser/browser_privacy.dart';
import '../services/browser/browser_webview_tuning.dart';
import '../services/browser/offline_snapshot.dart';
import '../services/browser/scroll_restore_gate.dart';
import '../services/browser/site_acceleration_toggle.dart';
import '../services/browser/web_page_ai_service.dart';
import '../services/network/doh/network_settings_service.dart';
import '../services/navigation/app_route_observer.dart';
import '../utils/frame_jank_monitor.dart';
import '../utils/link_launcher.dart';
import '../services/deep_link_service.dart';
import '../services/toast_service.dart';
import '../services/app_link_service.dart';
import '../services/network/cookie/cookie_store_observer.dart';
import '../services/session/webview_use.dart';
import '../services/webview_render_gone.dart';
import '../services/startup/forum_bootstrap.dart';
import '../services/webview_settings.dart';
import '../services/windows_webview_environment_service.dart';
import '../widgets/browser/browser_tabs_sheet.dart';
import '../widgets/browser/browser_address_dialog.dart';
import '../widgets/browser/quick_access_grid.dart';
import '../widgets/browser/web_page_ai_sheet.dart';
import '../widgets/common/app_link_confirm_dialog.dart';
import '../providers/web_bookmark_provider.dart';
import '../providers/web_history_provider.dart';
import '../providers/download_provider.dart';

import 'package:common_ui/common_ui.dart';

import '../l10n/s.dart';
import '../utils/dialog_utils.dart';
import 'bookmark_list_page.dart';
import 'download_list_page.dart';
import 'browser_data_page.dart';
import 'my_browser_page.dart';
import 'network_settings_page/network_settings_page.dart';

/// 通用内置浏览器页面。
///
/// 一个 WebViewPage 对应一个标签页；标签的地址与 URL 级历史由
/// [BrowserTabsService] 统一保存，切换标签时用保存的地址重建 WebView。
/// 这样标签列表可以跨页面/跨重启存在；代价是切标签会丢未提交表单、媒体
/// 进度和单页应用内部状态，只尽量恢复 URL 与窗口级滚动位置。
class WebViewPage extends ConsumerStatefulWidget {
  final String url;
  final String? title;
  final String? injectCss;

  /// 已存在的标签 id；为空时本页会新建一个标签。
  final String? tabId;

  /// 新建标签时是否使用无痕模式（仅在 [tabId] 为空时生效）。
  final bool private;

  /// 允许网页用 `window.open` / `target=_blank` 开新窗口：新窗口作为一页
  /// 浏览器叠在上面，网页 `window.close()` 时关掉（支付/授权弹窗要靠它回传）。
  /// 只对用户手势触发的 `window.open` 生效（不开
  /// `javaScriptCanOpenWindowsAutomatically`），避免广告弹窗刷屏。
  final bool allowPopups;

  /// 由 [allowPopups] 开出的新窗口：WebView 由网页创建，不再自己加载 [url]。
  final int? windowId;

  /// 打开这个弹窗的标签 id：关窗时把活动标签还回去。
  final String? openerTabId;

  const WebViewPage({
    super.key,
    required this.url,
    this.title,
    this.injectCss,
    this.tabId,
    this.private = false,
    this.allowPopups = true,
    this.windowId,
    this.openerTabId,
  });

  /// 打开浏览器，url 为空字符串时显示新标签页。
  static Future<T?> open<T extends Object?>(
    BuildContext context,
    String url, {
    String? title,
    String? injectCss,
    bool allowPopups = true,
  }) {
    return Navigator.push<T>(
      context,
      MaterialPageRoute(
        builder: (_) => WebViewPage(
          url: url,
          title: title,
          injectCss: injectCss,
          allowPopups: allowPopups,
        ),
      ),
    );
  }

  /// 打开一个已存在的标签。
  static Future<T?> openTab<T extends Object?>(
    BuildContext context,
    BrowserTab tab, {
    String? url,
  }) {
    return Navigator.push<T>(
      context,
      MaterialPageRoute(
        builder: (_) => WebViewPage(url: url ?? tab.url, tabId: tab.id),
      ),
    );
  }

  /// 新建标签并打开。
  static Future<T?> openNewTab<T extends Object?>(
    BuildContext context, {
    bool private = false,
  }) {
    final tab = BrowserTabsService.instance.create(isPrivate: private);
    return openTab<T>(context, tab);
  }

  @override
  ConsumerState<WebViewPage> createState() => _WebViewPageState();
}

class _WebViewPageState extends ConsumerState<WebViewPage>
    with
        WebViewRenderGoneState<WebViewPage>,
        WidgetsBindingObserver,
        RouteAware {
  InAppWebViewController? _controller;
  bool _isLoading = true;
  String _currentUrl = '';
  String _currentTitle = '';

  /// 最近一次 [onLoadStart] 收到的地址。
  ///
  /// `_currentUrl` 会被 onLoadStop / onUpdateVisitedHistory 改写，跨域重定向
  /// 失败时错误回调里的 URL 与它可能对不上，于是错误被吞掉（不出错误页、
  /// 空白页、失败地址还被当正常访问写进历史）。判定失败归属要用跳转发起时
  /// 的地址，所以单独记一份。
  String _lastStartedUrl = '';

  /// WebView 还没创建完时用户就要求打开的地址（新标签首帧点书签/快捷入口、
  /// 错误页重试）。以前这种情况直接丢弃，表现为「点了没有任何反应」。
  String? _pendingLoadUrl;
  double _progress = 0;
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _historyStateSettled = false;
  int _navigationRevision = 0;

  /// 页面最近一次上报的纵向滚动位置（CSS 像素）。
  ///
  /// 页面里的脚本按 500ms 节流回传，Dart 侧只更新这个字段；切标签、
  /// 关页、进后台时才写回 [BrowserTabsService]，避免滚动时反复写盘。
  double _scrollY = 0;

  /// 当前文档是否已经上报过滚动；恢复位置时用它判断「用户已经自己滚过」。
  bool _scrollReportedSinceLoad = false;

  /// 阅读位置恢复期间区分「程序化滚动 / 用户滚动」（审计 🟡2）。
  final _scrollRestoreGate = ScrollRestoreGate();

  /// 切回标签时要恢复的滚动位置，以及它所属的文档 URL。
  /// 只尝试一次，加载完成即清空。
  double _pendingScrollRestore = 0;
  String? _pendingScrollRestoreUrl;

  /// 本页是否已经请求过 BFCache。
  ///
  /// 请求两次：WebView 创建后的下一帧一次，首次加载完成后一次。平台视图在
  /// 创建回调里可能还没挂到视图树上（尤其是切标签的转场期间），加载完成
  /// 那次是兜底。
  bool _bfcacheRequestedOnCreate = false;
  bool _bfcacheRequestedOnLoad = false;

  /// 刚发起后退/前进时记下的目标 URL；只有落地的导航等于它才算历史遍历。
  /// 没消费掉就说明这次遍历没成功，后续导航仍按新导航处理。
  String? _pendingTraversalTarget;

  /// [pendingTraversalTarget] 对应的方向：true=后退，false=前进。
  ///
  /// 同一 URL 可能在历史里出现多次（A→B→A），只比较 URL 会把前进记成
  /// 后退、指针落到错误的旧项，因此必须把方向一起带下来。
  bool _pendingTraversalBack = true;

  /// 历史遍历标记的过期定时器。
  Timer? _pendingTraversalExpiry;

  /// 落地标记只等这么久：跨域重定向会改写落地 URL，标记一旦永远匹配不上
  /// 就会悬挂，之后一次普通导航被误判成历史遍历，标签历史指针落到错误的
  /// 旧项（表现为前进按钮消失、前进跳到别的页面）。
  static const Duration _traversalExpiry = Duration(seconds: 10);

  void _armTraversalExpiry() {
    _pendingTraversalExpiry?.cancel();
    _pendingTraversalExpiry = Timer(_traversalExpiry, () {
      _pendingTraversalTarget = null;
      _pendingTraversalExpiry = null;
    });
  }

  void _clearPendingTraversal() {
    _pendingTraversalTarget = null;
    _pendingTraversalExpiry?.cancel();
    _pendingTraversalExpiry = null;
  }

  /// Android 预测返回手势接管。
  ///
  /// 有网页历史时 `PopScope.canPop` 为 false，框架与本仓的「全屏侧滑返回」
  /// 都据此放弃认领手势（见 [BrowserPredictiveBack] 的类注释），因此这里
  /// 自己认领，把系统手势映射成浏览器后退。
  late final BrowserPredictiveBack _predictiveBack;

  /// 主文档加载失败时的提示（null 表示当前没有错误页）。
  ///
  /// 只认主框架的失败：图片、统计脚本、广告位这类子资源失败是常态，
  /// 不能因此把整页换成错误页。
  _LoadFailure? _loadFailure;

  /// 网关正在启动/重启的可见进度（B1）。
  ///
  /// 网页加载前会 `await leaveStandby()`；FFI 队列或启动慢时以前页面完全
  /// 没有反馈。这里在顶部显示「正在启动本地加速网关（已 Ns）」，最多等
  /// `standbyExitTimeout`（15s），随后由错误页给出失败原因（B6）。
  int _gatewayStartDepth = 0;
  DateTime? _gatewayStartingAt;
  Timer? _gatewayElapsedTimer;

  /// A1 一键加速开关：同刻只允许一次重启 + 350ms 去抖。
  bool _siteAccelBusy = false;
  DateTime? _lastSiteAccelToggleAt;
  static const Duration _siteAccelDebounce = Duration(milliseconds: 350);

  /// A3 离线快照：保存中避免重复触发。
  bool _snapshotSaving = false;
  bool _linkMenuOpen = false;
  bool _navigationBusy = false;

  late final BrowserTabsService _tabs;
  late final String _tabId;
  late final bool _isPrivate;
  late bool _desktopMode;

  /// 页内查找。Android 走 WebView.findAllAsync，桌面端由插件映射到
  /// WebKitGTK / WebView2 的查找接口。
  late final FindInteractionController _findController;
  final ValueNotifier<String> _findStatus = ValueNotifier<String>('');

  /// 对话框期间用静态截图盖住 WebView，避免 BackdropFilter 对
  /// hybrid composition（Android）/HWND（Windows）实时回读造成卡顿。
  Uint8List? _webViewSnapshot;

  /// 这个页面的 WebView 使用期：开始时从 jar 重灌，期间定期、关页时把 `_t`
  /// 交 SessionTokenAuthority（用户浏览不把页面 cookie 带回 jar）。
  /// 无痕标签不参与这套逻辑，避免把站点登录态带进无痕页面。
  WebViewUse? _webViewUse;

  /// 这一页是网页 `window.open` 开出来的弹窗（WebView 由网页创建）。
  bool get _isPopup => widget.windowId != null;

  /// 站内页面长时间停留时 XHR 会让 WebView 自己轮换 _t，而 jar 只在页面
  /// 加载完成时跟一次。定期对账，避免两边分叉超过轮换窗口后 jar 的值被判死。
  Timer? _sessionTokenReconcileTimer;
  static const Duration _sessionTokenReconcileInterval = Duration(seconds: 60);

  /// 本页是否还在导航栈顶。
  ///
  /// 浏览器页允许叠加（从书签/历史/我的浏览器再 push 一个 WebViewPage），
  /// 被盖住的那页 `MaterialPageRoute` 默认 keep 住整棵子树。非当前路由时必须
  /// 停掉 60s 会话对账定时器、跳过全局标签列表触发的整页 setState，否则
  /// 两个 WebView 同时活着、不可见页还在写 cookie（审计 02-2）。
  bool _isCurrentRoute = true;
  ModalRoute<dynamic>? _subscribedRoute;

  @override
  void initState() {
    super.initState();
    _tabs = BrowserTabsService.instance;

    final existing = widget.tabId == null ? null : _tabs.byId(widget.tabId!);
    final tab =
        existing ??
        _tabs.create(
          url: widget.url,
          title: widget.title ?? '',
          isPrivate: widget.private,
          // 网页 window.open 弹窗是一次性页面（OAuth/支付回调），不落盘、
          // 不进最近关闭，关闭即消失。
          isPopup: widget.windowId != null,
        );
    _tabId = tab.id;
    _isPrivate = tab.isPrivate;
    _desktopMode = tab.desktopMode;
    _tabs.setActive(_tabId);
    _tabs.tabs.addListener(_onTabsChanged);

    _currentUrl = widget.url.isNotEmpty ? widget.url : tab.url;
    _currentTitle = (widget.title != null && widget.title!.isNotEmpty)
        ? widget.title!
        : tab.title;
    // 新标签页没有要加载的地址，不要一进来就挂一条进度条。
    _isLoading = _currentUrl.isNotEmpty;

    // 切回标签时接回上次的阅读位置；只认同一个文档，重定向后不再抢滚动。
    _pendingScrollRestore = tab.scrollY;
    _pendingScrollRestoreUrl = tab.url.isNotEmpty ? tab.url : _currentUrl;
    _scrollY = tab.scrollY;

    WidgetsBinding.instance.addObserver(this);

    _findController = FindInteractionController(
      onFindResultReceived: (_, activeMatch, numberOfMatches, isDoneCounting) {
        if (!mounted) return;
        if (numberOfMatches <= 0) {
          _findStatus.value = isDoneCounting ? '无结果' : '';
        } else {
          _findStatus.value = '${activeMatch + 1}/$numberOfMatches';
        }
      },
    );

    // 站内使用期在 onWebViewCreated 里启动：那里可以先等代理结束待命，
    // 避免 priming 走直连撞 DNS 污染。

    // 可见 WebView(hybrid composition)在位期间会参与每帧合成,
    // 打点让诊断时间轴能对齐"WebView 页在前台"与掉帧段
    _predictiveBack = BrowserPredictiveBack(
      isEnabled: _canSwipeBack,
      onBack: () => unawaited(_handleBackNavigation()),
    )..attach();

    FrameJankMonitor.logEvent('WEBVIEW', 'WebViewPage mount');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && !identical(route, _subscribedRoute)) {
      if (_subscribedRoute != null) appRouteObserver.unsubscribe(this);
      appRouteObserver.subscribe(this, route);
      _subscribedRoute = route;
    }
    _isCurrentRoute = route?.isCurrent ?? true;
  }

  @override
  void didPushNext() {
    // 上层页面（书签/历史/我的浏览器/新 WebViewPage）盖住本页：停掉 60s
    // 会话对账，避免不可见 WebView 继续写 cookie。
    _isCurrentRoute = false;
    _sessionTokenReconcileTimer?.cancel();
    _sessionTokenReconcileTimer = null;
  }

  @override
  void didPopNext() {
    _isCurrentRoute = true;
    if (_tabs.byId(_tabId) == null) {
      // 标签可能在上层面板中被关闭，返回时不能复活无主的 WebView。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop();
        }
      });
      return;
    }
    _tabs.setActive(_tabId);
    _syncSessionReconcileTimer(_currentUrl);
    // 被盖住期间 _t 可能已经过期：回来时立即补一次会话对账，不用等
    // 60s 定时器才收敛（🔵3）。
    _reconcileSessionToken('in_app_browser_resume');
    if (mounted) setState(() {});
  }

  /// 系统返回手势是否应由本页接管：本页在前台，且有网页历史或标签历史可回退。
  ///
  /// 只在同一个函数里判定，认领与提交共用，避免出现「认领了却什么都不做」。
  ///
  /// **必须判本页是不是当前路由**：`BrowserPredictiveBack` 是挂在
  /// `WidgetsBinding` 上的全局 observer，从 `initState` 活到 `dispose`，
  /// 而本页被压到下层时仍留在导航栈里（`maintainState`）。不判当前路由，
  /// 在浏览器页上打开书签页 / 历史页 / 标签面板 / 页内查找时，一次右滑会
  /// 同时驱动上层路由弹出**和**下层网页后退 —— 两个动作都执行，等于多退
  /// 一页，面板也会在网页已经后退的情况下还开着。
  ///
  /// 框架自己的预测返回探测器同样以 `route.isCurrent` 为闸门
  /// （`_PredictiveBackGestureDetectorState._isEnabled`），这里与它对齐。
  bool _canSwipeBack() {
    if (!mounted) return false;
    // 上层有页面或弹层压着时不算当前路由，把这次手势交回框架处理那一层。
    final route = ModalRoute.of(context);
    return shouldClaimBackGesture(
      isCurrentRoute: route == null || route.isCurrent,
      hasHistory: _tabs.byId(_tabId)?.canGoBack ?? _canGoBack,
      renderGone: webViewRenderGone,
      isPopup: _isPopup,
      hasController: _controller != null,
    );
  }

  @override
  void dispose() {
    FrameJankMonitor.logEvent('WEBVIEW', 'WebViewPage dispose');
    WidgetsBinding.instance.removeObserver(this);
    _gatewayElapsedTimer?.cancel();
    _gatewayElapsedTimer = null;
    if (_subscribedRoute != null) {
      appRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    // 先摘掉自己的监听，再写回滚动位置：updateScroll 会通知标签列表，
    // 不能让它在本页 dispose 途中回调 setState。
    _tabs.tabs.removeListener(_onTabsChanged);
    // 关页/切标签前把最后的位置写回标签；此后 `_tabs.close` 已经把标签
    // 摘掉的情况会自动 no-op。
    _saveScrollToTab();
    _predictiveBack.dispose();
    _sessionTokenReconcileTimer?.cancel();
    _sessionTokenReconcileTimer = null;
    _pendingTraversalExpiry?.cancel();
    _pendingTraversalExpiry = null;

    // 关页前最后对一次账：页面里最后几次 XHR 的轮换结果要交给 authority
    final use = _webViewUse;
    if (use != null) {
      final siteUrl = _siteUrlCandidate();
      unawaited(
        siteUrl == null
            ? use.end(WebViewUseOutcome.aborted)
            : use.end(
                WebViewUseOutcome.loaded,
                reason: 'in_app_browser_dispose',
                url: siteUrl,
              ),
      );
    }
    // 弹窗关掉后把它的标签一起收走，并把活动标签还给打开它的那一页；
    // 否则标签列表里会留下一堆 OAuth/支付弹窗。
    if (_isPopup) {
      _tabs.close(_tabId);
      final opener = widget.openerTabId;
      if (opener != null && _tabs.byId(opener) != null) {
        _tabs.setActive(opener);
      }
    }
    _controller?.dispose();
    _findController.dispose();
    _findStatus.dispose();
    super.dispose();
  }

  void _onTabsChanged() {
    // 被上层页面盖住时不重建整页：旧 WebView 不可见，不该为别人的
    // 标题/导航/滚动保存反复 setState。
    if (!mounted || !_isCurrentRoute) return;
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 进后台不一定会走 dispose（系统可能直接杀进程），先落一次盘。
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _saveScrollToTab();
    }
  }

  /// 把当前滚动位置写回标签。
  ///
  /// 无痕标签也会写，但 [BrowserTabsService] 不持久化无痕标签，
  /// 只在本次进程内有效。
  void _saveScrollToTab() {
    if (_isPopup) return;
    _tabs.updateScroll(_tabId, _scrollY);
  }

  /// 请求原生打开 BFCache。
  ///
  /// [afterLoad] 区分「创建后」与「加载完成后」两次请求，各只发一次；
  /// 平台视图没挂上时直接跳过也不报错。
  Future<void> _ensureBackForwardCache({required bool afterLoad}) async {
    if (afterLoad) {
      if (_bfcacheRequestedOnLoad) return;
      _bfcacheRequestedOnLoad = true;
    } else {
      if (_bfcacheRequestedOnCreate) return;
      _bfcacheRequestedOnCreate = true;
    }
    await BrowserWebViewTuning.enableBackForwardCache();
  }

  /// 把页面滚回上次离开时的位置。
  ///
  /// 只滚一次往往不够：图片、字体晚到会把文档撑高，第一次 scrollTo 被
  /// 截断。700ms 后补一次，但用户已经自己滚动过就不再抢。
  ///
  /// 「用户自己滚过」的判定必须排除我们自己触发的滚动：页面脚本会把
  /// `scrollTo` 的 scroll 事件也回传，500ms 节流后正好落在 700ms 判定之前。
  /// 恢复期间用 [ScrollRestoreGate] + 页面的一次性 `programmatic` 标记区分
  /// （审计 🟡2）。
  Future<void> _restoreScrollPosition(
    InAppWebViewController controller,
    double target, {
    required int navigationRevision,
  }) async {
    final y = target.round();
    if (y <= 0) return;
    // 加载完成前用户已经自己滚过（慢页面很常见）：不要再把页面拉回旧位置。
    // 原来只在 700ms 补滚前检查，第一次 scrollTo 仍会抢走用户的位置。
    if (_scrollReportedSinceLoad || webViewRenderGone) return;

    _scrollRestoreGate.begin(y.toDouble());
    Future<void> scrollOnce() async {
      try {
        // 优先走页面脚本里的恢复入口：它会给下一次滚动上报打上
        // `programmatic` 标记；脚本还没注入的老文档回落到原生 scrollTo。
        await controller.evaluateJavascript(
          source:
              '''
(function () {
  var y = $y;
  if (typeof window.__cfbrowserRestoreScroll === 'function') {
    window.__cfbrowserRestoreScroll(y);
  } else {
    window.scrollTo(0, y);
  }
})();
''',
        );
      } catch (e) {
        debugPrint('[WebViewPage] 恢复滚动位置失败: $e');
      }
    }

    try {
      await scrollOnce();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (!mounted ||
          _controller != controller ||
          navigationRevision != _navigationRevision ||
          _scrollReportedSinceLoad ||
          webViewRenderGone) {
        return;
      }
      await scrollOnce();
    } finally {
      _scrollRestoreGate.end();
    }
  }

  /// 同一个文档：忽略 `#fragment` 的差异。
  static bool _sameDocument(String a, String b) {
    if (a == b) return true;
    final indexA = a.indexOf('#');
    final indexB = b.indexOf('#');
    final baseA = indexA < 0 ? a : a.substring(0, indexA);
    final baseB = indexB < 0 ? b : b.substring(0, indexB);
    return baseA == baseB;
  }

  @override
  void onWebViewDiscarded() {
    _controller = null;
    _isLoading = false;
    _canGoBack = false;
    _canGoForward = false;
    _historyStateSettled = true;
    _webViewSnapshot = null;
  }

  void _reconcileSessionToken(String reason) {
    final use = _webViewUse;
    if (use == null) return;
    // 初始 url 或当前 url 之一在站内才有对账意义；reconcile 自己会按
    // 站点域名再过滤一次，站外页面直接跳过。
    final siteUrl = _siteUrlCandidate();
    if (siteUrl == null) return;
    // 站内页打开期间 WebView 的 _t 被服务端删掉（页内请求带了死值）时，
    // 把 jar 里仍有效的值推过去，页面下一次请求就能恢复登录态（口径在
    // WebViewUses）。
    unawaited(
      use.checkpoint(WebViewUseOutcome.loaded, reason: reason, url: siteUrl),
    );
  }

  static bool _isSiteUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase();
    if (host == null || host.isEmpty) return false;
    final siteHost = Uri.parse(AppConstants.baseUrl).host.toLowerCase();
    return host == siteHost || host.endsWith('.$siteHost');
  }

  /// 是否落在用户配置的加速范围（MITM/ECH）内。用来决定是否需要把
  /// 本地代理由待命唤醒；与站内 cookie 逻辑（[_isSiteUrl]）解耦。
  static bool _isAcceleratedUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase();
    if (host == null || host.isEmpty) return false;
    return BrowserScopeService.instance.covers(host);
  }

  /// 当前页面是否已在加速范围里（A1 菜单文案/开关状态用）。
  bool get _isCurrentAccelerated => _isAcceleratedUrl(_currentUrl);

  /// 加速范围内的页面加载前唤醒本地网关。
  ///
  /// 启动失败不再悄悄直连：记一条日志，[_buildErrorPage] 会读取
  /// [NetworkSettingsService.lastStartFailed] 把失败原因和入口显示出来
  /// （审计 Y3）。「按设计不需要跑」是正常路径，不当作失败（🟡4）。
  ///
  /// B1：启动过程给可见进度（顶部横幅 + 已用秒数），不再让页面空白干等。
  Future<void> _ensureGatewayStarted(String url) async {
    _beginGatewayStarting();
    try {
      final result = await NetworkSettingsService.instance.leaveStandby();
      if (result == GatewayStandbyResult.failed) {
        debugPrint('[WebViewPage] 本地加速网关启动失败，页面将直连: $url');
      }
    } finally {
      _endGatewayStarting();
    }
  }

  /// 开始/结束「网关启动中」提示。多个入口（创建 WebView、onLoadStart、
  /// URL 拦截）可能重叠调用，用计数避免提前收起。
  void _beginGatewayStarting() {
    _gatewayStartDepth++;
    if (_gatewayStartDepth > 1) return;
    _gatewayStartingAt = DateTime.now();
    _gatewayElapsedTimer?.cancel();
    _gatewayElapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    if (mounted) setState(() {});
  }

  void _endGatewayStarting() {
    if (_gatewayStartDepth == 0) return;
    _gatewayStartDepth--;
    if (_gatewayStartDepth > 0) return;
    _gatewayStartingAt = null;
    _gatewayElapsedTimer?.cancel();
    _gatewayElapsedTimer = null;
    if (mounted) setState(() {});
  }

  Widget _buildGatewayStartingBanner(ThemeData theme) {
    final startedAt = _gatewayStartingAt;
    final elapsed = startedAt == null
        ? 0
        : DateTime.now().difference(startedAt).inSeconds;
    return Material(
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '正在启动本地加速网关（已 ${elapsed}s，最多等 15s）',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 本次页面会话内已经做过的权限决定（键含 origin + 资源类型）。
  final Map<String, bool> _permissionDecisions = <String, bool>{};

  /// 已经提示过「网页权限被拒绝」的 origin，避免页面反复请求时刷屏。
  final Set<String> _deniedPermissionOrigins = <String>{};

  static String _originHost(String origin) {
    final host = Uri.tryParse(origin)?.host;
    return host == null || host.isEmpty ? origin : host;
  }

  static String _permissionResourceLabel(PermissionResourceType resource) {
    return switch (resource.toString()) {
      'MICROPHONE' => '麦克风',
      'CAMERA' => '摄像头',
      'CAMERA_AND_MICROPHONE' => '摄像头和麦克风',
      'GEOLOCATION' => '定位',
      'MIDI_SYSEX' => 'MIDI 设备',
      _ => '',
    };
  }

  void _notifyPermissionDenied({required String key, required String message}) {
    if (!_deniedPermissionOrigins.add(key)) return;
    if (!mounted) return;
    ToastService.showInfo(message);
  }

  String _permissionDecisionKey(
    String origin,
    Iterable<PermissionResourceType> resources,
  ) {
    final names = resources.map((resource) => resource.toString()).toList()
      ..sort();
    return '$origin|${names.join(',')}';
  }

  Future<bool?> _askWebPermission({
    required String host,
    required String resourceLabel,
  }) {
    return showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('允许网页使用$resourceLabel？'),
        content: Text(
          '$host 请求使用$resourceLabel。\n\n'
          '仅在你信任该网站时允许；授权仅在本次页面打开期间有效，不会提供给其他网站。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(S.current.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('允许'),
          ),
        ],
      ),
    );
  }

  /// 网页请求摄像头/麦克风：先由用户确认站点，再申请 Android 系统权限。
  ///
  /// 未接线时插件默认拒绝，用户只看到「设备不可用」。现在拒绝也会区分
  /// 「用户不同意」和「系统没给权限」，每种资源的决定只在本次页面会话内缓存。
  Future<PermissionResponse?> _handlePermissionRequest(
    InAppWebViewController controller,
    PermissionRequest request,
  ) async {
    final origin = request.origin.toString();
    final host = _originHost(origin);
    final resources = request.resources;
    final resourceLabel = resources
        .map(_permissionResourceLabel)
        .where((label) => label.isNotEmpty)
        .toSet()
        .join('、');
    final supported = resources.every(
      (resource) =>
          BrowserRuntimePermissions.wantsCamera([resource]) ||
          BrowserRuntimePermissions.wantsMicrophone([resource]),
    );
    if (!supported || resources.isEmpty) {
      _notifyPermissionDenied(
        key: 'media:$origin',
        message:
            '网页 $host 请求使用${resourceLabel.isEmpty ? '受限设备' : resourceLabel}：'
            '当前版本暂不支持这类设备，已拒绝。',
      );
      return _denyPermission(request);
    }

    final key = _permissionDecisionKey(origin, resources);
    var allowed = _permissionDecisions[key];
    if (allowed == null) {
      if (!mounted) return _denyPermission(request);
      allowed = await _askWebPermission(
        host: host,
        resourceLabel: resourceLabel,
      );
      _permissionDecisions[key] = allowed == true;
    }
    if (allowed != true) return _denyPermission(request);

    final systemGranted = await BrowserRuntimePermissions.request(
      camera: BrowserRuntimePermissions.wantsCamera(resources),
      microphone: BrowserRuntimePermissions.wantsMicrophone(resources),
    );
    if (!systemGranted) {
      _permissionDecisions[key] = false;
      if (mounted) {
        ToastService.showError('系统未授予$resourceLabel权限，网页无法使用相关设备');
      }
      return _denyPermission(request);
    }
    return PermissionResponse(
      resources: request.resources,
      action: PermissionResponseAction.GRANT,
    );
  }

  PermissionResponse _denyPermission(PermissionRequest request) {
    return PermissionResponse(
      resources: request.resources,
      action: PermissionResponseAction.DENY,
    );
  }

  Future<ShowFileChooserResponse> _handleShowFileChooser(
    ShowFileChooserRequest request,
  ) async {
    try {
      return await BrowserFileChooser.pick(request);
    } catch (e) {
      debugPrint('[WebViewPage] 文件选择器失败: $e');
      if (mounted) ToastService.showError('无法打开文件选择器，请重试');
      return BrowserFileChooser.cancelled();
    }
  }

  /// 定位权限：同样先问用户，再向系统申请；拒绝时保留清晰的原因提示。
  Future<GeolocationPermissionShowPromptResponse>
  _onGeolocationPermissionRequest(String origin) async {
    final host = _originHost(origin);
    final key = 'geo:$origin';
    if (!_permissionDecisions.containsKey(key)) {
      if (!mounted) return _geolocationDenied(origin);
      final allowed = await _askWebPermission(host: host, resourceLabel: '定位');
      _permissionDecisions[key] = allowed == true;
    }
    if (_permissionDecisions[key] != true) {
      return _geolocationDenied(origin);
    }
    final systemGranted = await BrowserRuntimePermissions.request(
      location: true,
    );
    if (!systemGranted) {
      _permissionDecisions[key] = false;
      if (mounted) {
        ToastService.showError('系统未授予定位权限，网页无法获取当前位置');
      }
      return _geolocationDenied(origin);
    }
    return GeolocationPermissionShowPromptResponse(
      origin: origin,
      allow: true,
      retain: true,
    );
  }

  GeolocationPermissionShowPromptResponse _geolocationDenied(String origin) {
    return GeolocationPermissionShowPromptResponse(
      origin: origin,
      allow: false,
      retain: false,
    );
  }

  /// 站内 URL 首次出现时启动 WebViewUse（无痕标签永远不启动）。
  void _ensureWebViewUse(String url) {
    if (!mounted || _isPrivate || !_isSiteUrl(url)) return;
    // 站内页面出现 = 论坛网络栈真正要用的时候：统一从这里启动
    // priming / 预加载 / 会话判定（幂等，MainPage 也会调）。
    unawaited(ensureForumNetworkReady(reason: 'in_app_browser'));
    if (_webViewUse != null) return;
    _webViewUse = WebViewUses.instance.start(
      WebViewUsePurpose.browsing,
      url: url,
      reason: 'in_app_browser',
    );
    _syncSessionReconcileTimer(url);
  }

  /// 只在站内页面停留时做周期对账。跳到站外必须停掉：否则页面在第三方站点
  /// 上，计时器还在读/写 linux.do 的 cookie（与「站外跳过 sweep」相悖）。
  void _syncSessionReconcileTimer(String url) {
    if (!mounted || _isPrivate || _webViewUse == null) return;
    if (!_isSiteUrl(url)) {
      _sessionTokenReconcileTimer?.cancel();
      _sessionTokenReconcileTimer = null;
      return;
    }
    // 被上层页面盖住时先不建定时器：不可见页面没必要每 60s 对账写 cookie。
    // didPopNext 会重新调用本方法恢复。
    if (!_isCurrentRoute) {
      _sessionTokenReconcileTimer?.cancel();
      _sessionTokenReconcileTimer = null;
      return;
    }
    _sessionTokenReconcileTimer ??= Timer.periodic(
      _sessionTokenReconcileInterval,
      (_) => _reconcileSessionToken('in_app_browser_tick'),
    );
  }

  String? _siteUrlCandidate() {
    if (_isSiteUrl(_currentUrl)) return _currentUrl;
    // 初始地址已由 _currentUrl 承接；只有还没开始导航时才回退。
    if (_currentUrl.isEmpty && _isSiteUrl(widget.url)) return widget.url;
    return null;
  }

  InAppWebViewSettings _buildSettings() {
    final settings = WebViewSettings.visible;
    if (_isPrivate) {
      settings.incognito = BrowserPrivacy.isolatesSession;
      settings.sharedCookiesEnabled = !BrowserPrivacy.isolatesSession;
      settings.cacheEnabled = false;
      settings.isInspectable = false;
    }
    // setSettings 会整份替换设置，这里必须把 URL 拦截重新打开，
    // 否则切一次桌面版后应用链接确认框就失效了。
    settings.useShouldOverrideUrlLoading = true;
    // Android 的插件实现是「先拦下、等 Dart 回 ALLOW 再用 loadUrl 重发」
    // （InAppWebViewClient.shouldOverrideUrlLoading 对主框架直接 return
    // true，ALLOW 时走 webView.loadUrl(url, headers)）。也就是说每次主框架
    // 导航都会被取消重发一次：
    // - POST 表单（SSO form_post、支付/授权回跳）丢掉请求体，退化成 GET，
    //   目标站 400/405；
    // - 重发期间页面不动、地址栏不变，看起来就是「点了链接没反应」。
    // 让 http(s)/about/data/blob 同步放行，拦截回调只留给应用链接确认。
    if (io.Platform.isAndroid) {
      settings.regexToAllowSyncUrlLoading = r'(?i)^(https?|about|data|blob):.*';
      settings.useOnShowFileChooser = true;
    }
    if (widget.allowPopups) {
      // 只认用户手势触发的 window.open；不开
      // javaScriptCanOpenWindowsAutomatically，避免广告自动弹窗刷屏。
      settings.supportMultipleWindows = true;
    }
    // 移动端也打开双指缩放；桌面版再放宽视口，让站点按桌面宽度排版。
    settings.supportZoom = true;
    settings.builtInZoomControls = true;
    settings.displayZoomControls = false;
    if (_desktopMode) {
      settings.userAgent = WebViewSettings.desktopUserAgent;
      settings.useWideViewPort = true;
      settings.loadWithOverviewMode = true;
    }
    return settings;
  }

  static bool _isBlankUrl(String? url) =>
      url == null || url.isEmpty || url == 'about:blank';

  @override
  Widget build(BuildContext context) {
    final windowsWebViewEnvironment =
        WindowsWebViewEnvironmentService.instance.environment;

    final theme = Theme.of(context);
    final tab = _tabs.byId(_tabId);
    final canGoBack = tab?.canGoBack ?? _canGoBack;
    final canGoForward = tab?.canGoForward ?? _canGoForward;
    final isBookmarked = ref.watch(
      webBookmarkProvider.select(
        (list) => list.any((e) => e.url == _currentUrl),
      ),
    );

    return PopScope(
      // WebView 还有历史时，返回键先回退网页；到首层后交给路由，
      // 这样离开浏览器页面可以使用 Android 预测式返回动画。
      // 历史状态未稳定时保守拦截并实时查询，避免新页面刚开始导航、
      // _canGoBack 尚未回填的窗口里把整个 WebView 路由直接退出。
      canPop: _historyStateSettled && !canGoBack,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _handleBackNavigation();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          title: GestureDetector(
            onTap: _showUrlInput,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.5,
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  Icon(
                    _isPrivate
                        ? Symbols.visibility_off_rounded
                        : (_currentUrl.startsWith('https://')
                              ? Symbols.lock_rounded
                              : Symbols.public_rounded),
                    size: 14,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _currentTitle.isNotEmpty
                          ? _currentTitle
                          : (_currentUrl.isNotEmpty ? _currentUrl : '输入网址'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color:
                            _currentTitle.isNotEmpty || _currentUrl.isNotEmpty
                            ? theme.colorScheme.onSurface
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (_desktopMode)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Icon(
                        Symbols.desktop_windows_rounded,
                        size: 14,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                ],
              ),
            ),
          ),
          leading: Center(
            child: GestureDetector(
              onTap: _closeActiveTab,
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Symbols.close_rounded,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          leadingWidth: 48,
          actions: [
            // 弹窗页只保留关闭：标签按钮/菜单在多窗口里切走会把弹窗顶掉。
            if (!_isPopup) ...[
              ValueListenableBuilder<List<BrowserTab>>(
                valueListenable: _tabs.tabs,
                builder: (context, tabs, _) {
                  return IconButton(
                    tooltip: '标签页',
                    onPressed: _showTabs,
                    icon: Badge.count(
                      count: tabs.length,
                      isLabelVisible: tabs.length > 1,
                      child: const Icon(Symbols.tab_rounded),
                    ),
                  );
                },
              ),
              SwipeDismissiblePopupMenuButton<String>(
                onSelected: _handleMenuAction,
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'new_tab',
                    child: Row(
                      children: [
                        const Icon(Symbols.add_rounded),
                        const SizedBox(width: 8),
                        const Text('新建标签页'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'new_private_tab',
                    child: Row(
                      children: [
                        const Icon(Symbols.visibility_off_rounded),
                        const SizedBox(width: 8),
                        Text(BrowserPrivacy.tabLabel),
                      ],
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'find',
                    child: Row(
                      children: [
                        const Icon(Symbols.find_in_page_rounded),
                        const SizedBox(width: 8),
                        const Text('在页面中查找'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'toggle_desktop',
                    child: Row(
                      children: [
                        Icon(
                          Symbols.desktop_windows_rounded,
                          fill: _desktopMode ? 1 : 0,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(child: Text('桌面版网站')),
                        if (_desktopMode)
                          const Icon(Symbols.check_rounded, size: 18),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'toggle_site_accel',
                    enabled: !_isPrivate && BrowserUrl.isWebUrl(_currentUrl),
                    child: Row(
                      children: [
                        Icon(
                          Symbols.bolt_rounded,
                          fill: _isCurrentAccelerated ? 1 : 0,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _isCurrentAccelerated ? '停止加速当前站点' : '加速当前站点',
                          ),
                        ),
                        if (_isCurrentAccelerated)
                          const Icon(Symbols.check_rounded, size: 18),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'offline_snapshot',
                    enabled:
                        !_isPrivate &&
                        !_snapshotSaving &&
                        BrowserUrl.isWebUrl(_currentUrl),
                    child: Row(
                      children: [
                        const Icon(Symbols.download_rounded),
                        const SizedBox(width: 8),
                        Text(_snapshotSaving ? '正在保存离线快照…' : '保存离线快照'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'reopen_closed',
                    enabled: _tabs.recentlyClosed.isNotEmpty,
                    child: Row(
                      children: [
                        const Icon(Symbols.reopen_window_rounded),
                        const SizedBox(width: 8),
                        const Text('重新打开关闭的标签'),
                      ],
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'toggle_bookmark',
                    enabled: !_isPrivate && BrowserUrl.isWebUrl(_currentUrl),
                    child: Row(
                      children: [
                        Icon(Symbols.star_rounded, fill: isBookmarked ? 1 : 0),
                        const SizedBox(width: 8),
                        Text(
                          isBookmarked
                              ? context.l10n.webview_removeBookmark
                              : context.l10n.webview_addBookmark,
                        ),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'share',
                    child: Row(
                      children: [
                        const Icon(Symbols.share_rounded),
                        const SizedBox(width: 8),
                        const Text('分享页面'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'bookmarks',
                    child: Row(
                      children: [
                        const Icon(Symbols.star_rounded),
                        const SizedBox(width: 8),
                        const Text('书签'),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'history',
                    child: Row(
                      children: [
                        Icon(Symbols.history_rounded),
                        SizedBox(width: 8),
                        Text('浏览历史'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'downloads',
                    child: const Row(
                      children: [
                        Icon(Symbols.download_rounded),
                        SizedBox(width: 8),
                        Text('下载'),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'clear_data',
                    child: Row(
                      children: [
                        Icon(Symbols.delete_sweep_rounded),
                        SizedBox(width: 8),
                        Text('清除浏览数据'),
                      ],
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'translate_page',
                    enabled: BrowserUrl.isWebUrl(_currentUrl),
                    child: const Row(
                      children: [
                        Icon(Symbols.translate_rounded),
                        SizedBox(width: 8),
                        Text('翻译网页'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'summarize_page',
                    enabled: BrowserUrl.isWebUrl(_currentUrl),
                    child: const Row(
                      children: [
                        Icon(Symbols.summarize_rounded),
                        SizedBox(width: 8),
                        Text('总结网页'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'copy_url',
                    child: Row(
                      children: [
                        const Icon(Symbols.content_copy_rounded),
                        const SizedBox(width: 8),
                        Text(context.l10n.common_copyLink),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'open_external',
                    child: Row(
                      children: [
                        const Icon(Symbols.open_in_browser_rounded),
                        const SizedBox(width: 8),
                        Text(context.l10n.webview_openExternal),
                      ],
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'home',
                    child: Row(
                      children: [
                        const Icon(Symbols.home_rounded),
                        const SizedBox(width: 8),
                        const Text('回到主页'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
        body: Column(
          children: [
            if (_isLoading)
              M3eLinearProgress(
                value: _progress,
                trackColor: theme.colorScheme.surfaceContainerHighest,
              ),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (webViewRenderGone)
                    // 渲染进程没了：摘掉 WebView 换成占位，重新加载时靠
                    // ValueKey(webViewGeneration) 建新实例。
                    WebViewRenderGoneView(onReload: reloadAfterRenderGone)
                  else
                    Offstage(
                      offstage: _webViewSnapshot != null,
                      child: WebViewSettings.wrapWithScrollFix(
                        InAppWebView(
                          key: ValueKey(webViewGeneration),
                          windowId: widget.windowId,
                          webViewEnvironment: windowsWebViewEnvironment,
                          initialSettings: _buildSettings(),
                          initialUserScripts:
                              WebViewSettings.browserUserScripts,
                          findInteractionController: _findController,
                          shouldOverrideUrlLoading: _shouldOverrideUrlLoading,
                          onLongPressHitTestResult: (controller, hit) =>
                              unawaited(_showLinkActions(controller, hit)),
                          onCreateWindow: widget.allowPopups
                              ? _openPopupWindow
                              : null,
                          onCloseWindow: _isPopup
                              ? (_) => _closePopupWindow()
                              : null,
                          onReceivedServerTrustAuthRequest: (_, challenge) =>
                              WebViewSettings.handleServerTrustAuthRequest(
                                challenge,
                              ),
                          onRenderProcessGone: (_, detail) =>
                              handleWebViewRenderGone('in_app_browser', detail),
                          // 网页权限请求（摄像头/麦克风）：以前没接线，插件默认
                          // 直接 deny，页面只看到「设备不可用」（🟡5）。
                          onPermissionRequest: _handlePermissionRequest,
                          onGeolocationPermissionsShowPrompt: (_, origin) =>
                              _onGeolocationPermissionRequest(origin),
                          onShowFileChooser: (_, request) =>
                              _handleShowFileChooser(request),
                          onWebViewCreated: (controller) async {
                            _controller = controller;
                            // 老 WKWebView 的 JS 运行时错误回传到 LogWriter。
                            WebViewSettings.registerJsErrorReporter(controller);
                            // BFCache 探针：页面从后退/前进缓存恢复时记一条日志。
                            WebViewSettings.registerBfcacheProbe(controller);
                            // 页面滚动位置回传（500ms 节流，见 WebViewSettings）。
                            controller.addJavaScriptHandler(
                              handlerName: 'cfbrowserScroll',
                              callback: (args) {
                                if (args.isEmpty || args[0] is! Map) {
                                  return null;
                                }
                                final data = Map<String, dynamic>.from(
                                  args[0] as Map,
                                );
                                final y = (data['y'] as num?)?.toDouble();
                                if (y == null || !y.isFinite || y < 0) {
                                  return null;
                                }
                                final url = data['url']?.toString();
                                // 导航途中旧文档的迟到上报不能算到新页面上。
                                if (url != null &&
                                    url.isNotEmpty &&
                                    _currentUrl.isNotEmpty &&
                                    !_sameDocument(url, _currentUrl)) {
                                  return null;
                                }
                                // 被上层页面盖住时忽略滚动上报：不可见页
                                // 不该继续“假装用户在看”，也不该吞掉回退
                                // 后的位置恢复判定。
                                if (!_isCurrentRoute) return null;
                                _scrollY = y;
                                // 程序化恢复（阅读位置）触发的滚动只更新位置，
                                // 不算「用户已经自己滚过」，否则 700ms 补滚会被
                                // 我们自己的上报挡掉（审计 🟡2）。
                                if (_scrollRestoreGate.isProgrammaticReport(
                                  y,
                                  pageMarkedProgrammatic:
                                      data['programmatic'] == true,
                                )) {
                                  return null;
                                }
                                _scrollReportedSinceLoad = true;
                                return null;
                              },
                            );
                            // BFCache 必须等 WebView 挂到视图树上再开。
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              unawaited(
                                _ensureBackForwardCache(afterLoad: false),
                              );
                            });
                            // 渲染进程退出后重建：接着打开刚才的页面。
                            // 创建完成前用户点过地址栏/书签/重试时，以那次请求
                            // 为准（以前直接丢弃，表现为点了没反应）。
                            final pending = _pendingLoadUrl;
                            _pendingLoadUrl = null;
                            final initialUrl = pending ?? _currentUrl;
                            if (pending != null) {
                              _currentUrl = pending;
                              _currentTitle = '';
                              _loadFailure = null;
                              _lastStartedUrl = pending;
                            }
                            // 弹窗的页面由网页自己往窗口里塞，不能在这里再 load 一次。
                            if (!_isPopup && initialUrl.isNotEmpty) {
                              // 站内页面先把本地代理从待命唤醒，再做 cookie
                              // 重灌/加载；站外页面完全不动代理。
                              if (_isAcceleratedUrl(initialUrl)) {
                                await _ensureGatewayStarted(initialUrl);
                                // 等网关的几秒里用户可能已经关页/切标签：
                                // 不能给已销毁的 State 启动使用期和 60s 对账。
                                if (!mounted || _controller != controller) {
                                  return;
                                }
                              }
                              // 等使用期的准备（重灌）完成再加载；准备失败
                              // 也照常加载（取代 RawSetCookieQueue.flush）
                              _ensureWebViewUse(initialUrl);
                              final use = _webViewUse;
                              if (use != null) await use.ready;
                              if (!mounted || _controller != controller) return;
                              await controller.loadUrl(
                                urlRequest: URLRequest(url: WebUri(initialUrl)),
                              );
                            }
                            // Android: 启用 WebAuthn/PassKey 支持
                            if (io.Platform.isAndroid) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                const MethodChannel('com.fluxdo/webauthn')
                                    .invokeMethod('enableWebAuthentication');
                              });
                            }
                          },
                          onLoadStart: (controller, url) {
                            if (!mounted || _controller != controller) return;
                            final urlString = url?.toString() ?? '';
                            if (_loadFailure != null) {
                              setState(() => _loadFailure = null);
                            }
                            // 新标签页的 about:blank 不算一次导航，否则快捷入口
                            // 会被一个空白页盖掉。
                            if (_currentUrl.isEmpty && _isBlankUrl(urlString)) {
                              return;
                            }
                            if (_isAcceleratedUrl(urlString)) {
                              unawaited(_ensureGatewayStarted(urlString));
                            }
                            _lastStartedUrl = urlString;
                            _ensureWebViewUse(urlString);
                            _syncSessionReconcileTimer(urlString);
                            setState(() {
                              _navigationRevision += 1;
                              _historyStateSettled = false;
                              _isLoading = true;
                              _progress = 0;
                              if (_currentUrl != urlString) _currentTitle = '';
                              _currentUrl = urlString;
                              // 新文档从顶部开始；但如果这次加载正是要恢复
                              // 阅读位置的那一次，保留原值，避免加载没完成
                              // 就切走时把位置丢掉。
                              final restoring =
                                  _pendingScrollRestore > 0 &&
                                  _pendingScrollRestoreUrl != null &&
                                  _sameDocument(
                                    _pendingScrollRestoreUrl!,
                                    urlString,
                                  );
                              if (!restoring) _scrollY = 0;
                              _scrollReportedSinceLoad = false;
                            });
                          },
                          onProgressChanged: (controller, progress) {
                            if (!mounted || _controller != controller) return;
                            setState(() => _progress = progress / 100);
                          },
                          onLoadStop: (controller, url) async {
                            if (!mounted || _controller != controller) return;
                            final revision = _navigationRevision;
                            if (mounted) setState(() => _isLoading = false);
                            // 无痕标签不把 WebView cookie 带回 jar；站外页面也
                            // 没有需要 sweep 的站点 cookie。
                            if (!_isPrivate && _isSiteUrl(_currentUrl)) {
                              CookieStoreObserver.instance
                                  .notifyExternalChange();
                            }
                            final String? title;
                            final bool canGoBack;
                            final bool canGoForward;
                            try {
                              await WebViewSettings.injectScrollFix(controller);
                              title = await controller.getTitle();
                              canGoBack = await controller.canGoBack();
                              canGoForward = await controller.canGoForward();
                            } catch (e) {
                              // 页面在回调途中被关闭 / 控制器已销毁时，
                              // 这些查询会抛平台异常；这一帧的信息已经没用，
                              // 直接丢掉，别把未处理异常打到日志里。
                              debugPrint('[WebViewPage] onLoadStop 查询失败: $e');
                              return;
                            }
                            if (!mounted ||
                                _controller != controller ||
                                revision != _navigationRevision) {
                              return;
                            }
                            final urlString = url?.toString();
                            if (_currentUrl.isEmpty && _isBlankUrl(urlString)) {
                              return;
                            }
                            setState(() {
                              _currentUrl = urlString ?? '';
                              _canGoBack = canGoBack;
                              _canGoForward = canGoForward;
                              _historyStateSettled = true;
                              if (title != null && title.isNotEmpty) {
                                _currentTitle = title;
                              }
                            });
                            // 切标签的转场里，创建回调可能早于平台视图挂载；
                            // 加载完成后兜一次。每个页面实例只发这一次。
                            unawaited(_ensureBackForwardCache(afterLoad: true));
                            // 切回标签时接回阅读位置；只认同一个文档，重定向或
                            // 登录跳转后不再把旧偏移套到新页面上。
                            final restoreTarget = _pendingScrollRestore;
                            final restoreUrl = _pendingScrollRestoreUrl;
                            _pendingScrollRestore = 0;
                            _pendingScrollRestoreUrl = null;
                            if (restoreTarget > 0 &&
                                restoreUrl != null &&
                                _sameDocument(
                                  restoreUrl,
                                  urlString ?? _currentUrl,
                                )) {
                              unawaited(
                                _restoreScrollPosition(
                                  controller,
                                  restoreTarget,
                                  navigationRevision: revision,
                                ),
                              );
                            }
                            if (widget.injectCss != null) {
                              unawaited(
                                controller
                                    .injectCSSCode(source: widget.injectCss!)
                                    .catchError((Object e) {
                                      debugPrint('[WebViewPage] 注入 CSS 失败: $e');
                                    }),
                              );
                            }
                            // 记录浏览历史（无痕标签只维护内存里的标签历史）。
                            // 主文档加载失败时 onLoadStop 仍可能回调，这不算
                            // 一次真正访问，不能写进持久历史。
                            if (urlString != null && urlString.isNotEmpty) {
                              final failed =
                                  _loadFailure != null &&
                                  _loadFailure!.url == urlString;
                              if (!_isPrivate && !failed) {
                                ref
                                    .read(webHistoryProvider.notifier)
                                    .record(urlString, _currentTitle);
                              }
                              _recordNavigation(
                                urlString,
                                title: _currentTitle,
                              );
                            }
                          },
                          onUpdateVisitedHistory:
                              (controller, url, isReload) async {
                                if (!mounted || _controller != controller) {
                                  return;
                                }
                                final revision = _navigationRevision;
                                final urlString = url?.toString();
                                if (_currentUrl.isEmpty &&
                                    _isBlankUrl(urlString)) {
                                  return;
                                }
                                // 后退/前进落到旧文档时，之前的偏移属于上一页；
                                // 清掉，等页面自己上报恢复后的位置。
                                final traversal =
                                    urlString != null &&
                                    urlString == _pendingTraversalTarget;
                                final bool canGoBack;
                                final bool canGoForward;
                                String? pageTitle;
                                try {
                                  canGoBack = await controller.canGoBack();
                                  canGoForward = await controller
                                      .canGoForward();
                                  // 后退命中 BFCache 时不会走 onLoadStop，
                                  // 标题只能在这里补；只对历史遍历多查一次。
                                  if (traversal) {
                                    pageTitle = await controller.getTitle();
                                  }
                                } catch (e) {
                                  debugPrint('[WebViewPage] 读取历史状态失败: $e');
                                  return;
                                }
                                if (!mounted ||
                                    _controller != controller ||
                                    revision != _navigationRevision) {
                                  return;
                                }
                                setState(() {
                                  _currentUrl = urlString ?? '';
                                  _canGoBack = canGoBack;
                                  _canGoForward = canGoForward;
                                  _historyStateSettled = true;
                                  if (traversal) _scrollY = 0;
                                  if (pageTitle != null &&
                                      pageTitle.isNotEmpty) {
                                    _currentTitle = pageTitle;
                                  }
                                  // 离开失败页后错误提示要撤掉：BFCache 恢复
                                  // 不会触发 onLoadStart，否则错误页会盖住
                                  // 已经正常恢复的页面。
                                  if (_loadFailure != null &&
                                      _loadFailure!.url != (urlString ?? '')) {
                                    _loadFailure = null;
                                  }
                                });
                                if (urlString != null && urlString.isNotEmpty) {
                                  _recordNavigation(
                                    urlString,
                                    // 新文档的 onTitleChanged 还没到，不能把上
                                    // 一页的标题带进来：服务层「URL 变了就清标
                                    // 题」会被这里的旧标题顶掉，跨域跳转后标签
                                    // 列表一直显示站内旧标题。
                                    title: traversal ? pageTitle : null,
                                  );
                                }
                              },
                          onTitleChanged: (controller, title) {
                            if (!mounted || _controller != controller) return;
                            if (title != null && title.isNotEmpty) {
                              setState(() => _currentTitle = title);
                              _tabs.updateTitle(_tabId, title);
                            }
                          },
                          onReceivedError: (controller, request, error) {
                            if (!mounted || _controller != controller) return;
                            if (request.isForMainFrame == false) return;
                            final failedUrl = request.url.toString();
                            // 只认「这一次导航」的失败：除了 `_currentUrl`，
                            // 还要比对本次 onLoadStart 的地址。跨域重定向后
                            // `_currentUrl` 可能还停在上一跳，旧逻辑会把错误
                            // 整条吞掉——没有错误页、页面空白，失败地址还被
                            // 当成一次正常访问写进历史（站外跳转打不开的主因）。
                            final belongs =
                                failedUrl.isNotEmpty &&
                                (failedUrl == _lastStartedUrl ||
                                    failedUrl == _currentUrl);
                            if (!belongs) return;
                            setState(() {
                              _isLoading = false;
                              _historyStateSettled = true;
                              if (failedUrl.isNotEmpty) _currentUrl = failedUrl;
                              _loadFailure = _LoadFailure(
                                url: failedUrl,
                                message: error.description,
                              );
                            });
                          },
                          onDownloadStarting: (controller, request) {
                            final url = request.url.toString();
                            unawaited(
                              _downloadFromPage(
                                url: url,
                                suggestedFilename: request.suggestedFilename,
                                mimeType: request.mimeType,
                                contentLength: request.contentLength,
                              ),
                            );
                            // Windows（WebView2）收到 null 会继续走平台默认下载，
                            // 和我们这里的应用内下载变成两份（一份进系统下载目录）；
                            // 显式取消平台下载，Android 忽略该返回值。
                            return DownloadStartResponse(
                              handled: true,
                              action: DownloadStartResponseAction.CANCEL,
                            );
                          },
                        ),
                        getController: () => _controller,
                      ),
                    ),
                  if (_currentUrl.isEmpty &&
                      !_isPopup &&
                      _webViewSnapshot == null)
                    _buildNewTabPage(theme),
                  if (_loadFailure != null && _webViewSnapshot == null)
                    _buildErrorPage(theme, _loadFailure!),
                  // B1：网关启动中给可见进度，别让加速页面加载前整页空白。
                  if (_gatewayStartDepth > 0 && _webViewSnapshot == null)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: _buildGatewayStartingBanner(theme),
                    ),
                  if (_webViewSnapshot != null)
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: Image.memory(
                          _webViewSnapshot!,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        bottomNavigationBar: _buildBottomBar(
          theme,
          canGoBack: canGoBack,
          canGoForward: canGoForward,
        ),
      ),
    );
  }

  Widget _buildBottomBar(
    ThemeData theme, {
    required bool canGoBack,
    required bool canGoForward,
  }) {
    return BottomAppBar(
      padding: EdgeInsets.zero,
      height: 52,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          IconButton(
            tooltip: context.l10n.webview_goBack,
            onPressed: canGoBack ? _goBack : null,
            icon: const Icon(Symbols.arrow_back_rounded),
          ),
          IconButton(
            tooltip: context.l10n.webview_goForward,
            onPressed: canGoForward ? _goForward : null,
            icon: const Icon(Symbols.arrow_forward_rounded),
          ),
          IconButton(
            tooltip: _isLoading ? '停止' : context.l10n.common_refresh,
            onPressed: _refreshOrStop,
            icon: Icon(
              _isLoading ? Symbols.close_rounded : Symbols.refresh_rounded,
            ),
          ),
          if (_isPopup)
            IconButton(
              tooltip: '关闭',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Symbols.close_rounded),
            )
          else
            IconButton(
              tooltip: '主页',
              onPressed: _goHome,
              icon: const Icon(Symbols.home_rounded),
            ),
          IconButton(
            tooltip: '分享',
            onPressed: _currentUrl.isEmpty ? null : _share,
            icon: const Icon(Symbols.share_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildNewTabPage(ThemeData theme) {
    final bookmarks = ref.watch(webBookmarkProvider).take(6).toList();
    // 不记历史/无痕标签的新标签页不能展示普通浏览历史。
    final history = _isPrivate
        ? null
        : ref.watch(webHistoryProvider).take(6).toList();

    return Container(
      color: theme.colorScheme.surface,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 56, 24, 32),
        children: [
          Icon(
            _isPrivate
                ? Symbols.visibility_off_rounded
                : Symbols.public_rounded,
            size: 56,
            color: _isPrivate
                ? theme.colorScheme.tertiary
                : theme.colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text(
            _isPrivate ? BrowserPrivacy.tabLabel : 'cfbrowser',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          Text(
            _isPrivate ? BrowserPrivacy.description : '输入网址，或从下面的入口开始',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 24),
          QuickAccessGrid(onOpen: _navigateToUrl),
          if (bookmarks.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('书签', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final bookmark in bookmarks)
                  ActionChip(
                    avatar: const Icon(Symbols.star_rounded, size: 16),
                    label: Text(
                      bookmark.title.isEmpty
                          ? BrowserUrl.hostOf(bookmark.url)
                          : bookmark.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: () => _navigateToUrl(bookmark.url),
                  ),
              ],
            ),
          ],
          if (history != null && history.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('最近访问', style: theme.textTheme.titleSmall),
            for (final item in history)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Symbols.public_rounded),
                title: Text(
                  item.title.isEmpty ? item.url : item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  item.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _navigateToUrl(item.url),
              ),
          ],
        ],
      ),
    );
  }

  /// 错误页只显示一行失败原因摘要（B6）；完整原文留在网络设置/诊断日志。
  static String? _proxyErrorSummary() {
    final error = NetworkSettingsService.instance.proxyService.lastError
        ?.trim();
    if (error == null || error.isEmpty) return null;
    final oneLine = error.replaceAll(RegExp(r'\s+'), ' ');
    return oneLine.length <= 120 ? oneLine : '${oneLine.substring(0, 120)}…';
  }

  /// 主文档加载失败时盖在 WebView 上的提示页。
  ///
  /// 保留原 WebView 不销毁：点「重试」直接 reload，失败多半是网络问题，
  /// 不需要重建整个标签页。
  Widget _buildErrorPage(ThemeData theme, _LoadFailure failure) {
    final host = BrowserUrl.hostOf(failure.url);
    return Container(
      color: theme.colorScheme.surface,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Symbols.cloud_off_rounded,
            size: 56,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 16),
          Text(
            '无法打开这个页面',
            style: theme.textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            host.isEmpty ? failure.url : host,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
          if (failure.message.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              failure.message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          // Y3：范围内站点打不开时，如果是本地加速网关没起来，必须给出
          // 明确线索和一跳入口，否则会被误判成站点/网络故障。
          if (NetworkSettingsService.instance.lastStartFailed &&
              _isAcceleratedUrl(failure.url)) ...[
            const SizedBox(height: 12),
            Text(
              '本地加速网关启动失败，范围内站点无法加速。去网络设置查看原因。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
              textAlign: TextAlign.center,
            ),
            // B6：直接显示一行失败原因摘要，完整错误仍可在网络设置里复制。
            if (_proxyErrorSummary() case final proxyError?) ...[
              const SizedBox(height: 6),
              GestureDetector(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: proxyError));
                  ToastService.showInfo('失败原因已复制');
                },
                child: Text(
                  '原因：$proxyError',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const NetworkSettingsPage()),
              ),
              icon: const Icon(Symbols.settings_rounded, size: 18),
              label: const Text('检查网络设置'),
            ),
          ],
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: () => _navigateToUrl(failure.url),
                icon: const Icon(Symbols.refresh_rounded, size: 18),
                label: const Text('重试'),
              ),
              const SizedBox(width: 12),
              if (_tabs.byId(_tabId)?.canGoBack == true)
                TextButton.icon(
                  onPressed: _goBack,
                  icon: const Icon(Symbols.arrow_back_rounded, size: 18),
                  label: const Text('返回上一页'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _refreshOrStop() async {
    final controller = _controller;
    try {
      if (webViewRenderGone) {
        reloadAfterRenderGone();
      } else if (_isLoading) {
        await controller?.stopLoading();
        if (mounted) {
          setState(() {
            _isLoading = false;
            _historyStateSettled = true;
          });
        }
      } else if (_currentUrl.isNotEmpty) {
        await controller?.reload();
      }
    } catch (_) {
      if (mounted) ToastService.showError('页面操作失败，请重新打开标签');
    }
  }

  /// 只处理链接与图片，普通文本长按仍交给 WebView 的选字菜单。
  Future<void> _showLinkActions(
    InAppWebViewController controller,
    InAppWebViewHitTestResult hit,
  ) async {
    if (!mounted || !_isCurrentRoute || _linkMenuOpen || _isPopup) return;
    final type = hit.type;
    final isImage =
        type == InAppWebViewHitTestResultType.IMAGE_TYPE ||
        type == InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE;
    final isLink =
        type == InAppWebViewHitTestResultType.SRC_ANCHOR_TYPE ||
        type == InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE;
    if (!isImage && !isLink) return;
    _linkMenuOpen = true;
    try {
      String? link = isLink && !isImage ? hit.extra : null;
      String? image = isImage ? hit.extra : null;
      if (isLink && isImage) {
        try {
          final node = await controller.requestFocusNodeHref();
          link = node?.url?.toString();
          image = node?.src?.toString() ?? image;
        } catch (_) {}
      }
      if (!mounted || _controller != controller) return;
      final linkUrl = link != null && BrowserUrl.isWebUrl(link) ? link : null;
      final imageUrl = image != null && BrowserUrl.isWebUrl(image)
          ? image
          : null;
      final target = linkUrl ?? imageUrl;
      if (target == null) return;
      final action = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        builder: (sheetContext) => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                child: Text(
                  target,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ListTile(
                leading: const Icon(Symbols.open_in_new_rounded),
                title: Text(
                  _isPrivate ? '在新的${BrowserPrivacy.tabLabel}打开' : '在新标签页打开',
                ),
                onTap: () => Navigator.pop(sheetContext, 'open'),
              ),
              ListTile(
                leading: const Icon(Symbols.tab_rounded),
                title: const Text('在后台标签页打开'),
                onTap: () => Navigator.pop(sheetContext, 'background'),
              ),
              ListTile(
                leading: const Icon(Symbols.content_copy_rounded),
                title: const Text('复制地址'),
                onTap: () => Navigator.pop(sheetContext, 'copy'),
              ),
              if (imageUrl != null)
                ListTile(
                  leading: const Icon(Symbols.image_rounded),
                  title: const Text('打开图片'),
                  onTap: () => Navigator.pop(sheetContext, 'image'),
                ),
              if (imageUrl != null)
                ListTile(
                  leading: const Icon(Symbols.content_copy_rounded),
                  title: const Text('复制图片地址'),
                  onTap: () => Navigator.pop(sheetContext, 'copy_image'),
                ),
              ListTile(
                leading: const Icon(Symbols.download_rounded),
                title: Text(imageUrl != null ? '下载图片' : '下载链接'),
                onTap: () => Navigator.pop(sheetContext, 'download'),
              ),
            ],
          ),
        ),
      );
      if (!mounted) return;
      switch (action) {
        case 'open':
        case 'image':
          _saveScrollToTab();
          final tab = _tabs.create(
            url: action == 'image' ? imageUrl! : target,
            isPrivate: _isPrivate,
          );
          _switchToTab(tab);
        case 'background':
          _tabs.create(url: target, isPrivate: _isPrivate, activate: false);
          ToastService.showSuccess('已加入后台标签页');
        case 'copy_image':
          await Clipboard.setData(ClipboardData(text: imageUrl!));
          if (mounted) ToastService.showSuccess('图片地址已复制');
        case 'copy':
          await Clipboard.setData(ClipboardData(text: target));
          if (mounted) ToastService.showSuccess('地址已复制');
        case 'download':
          await _downloadFromPage(url: imageUrl ?? target);
      }
    } catch (_) {
      if (mounted) ToastService.showError('无法读取这个链接，请重试');
    } finally {
      _linkMenuOpen = false;
    }
  }

  Future<void> _downloadFromPage({
    required String url,
    String? suggestedFilename,
    String? mimeType,
    int? contentLength,
  }) async {
    if (!mounted) return;
    if (!BrowserUrl.isWebUrl(url)) {
      ToastService.showInfo('暂不支持此类网页下载，请使用网站提供的直接下载链接');
      return;
    }
    if (_isPrivate) {
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('保存下载文件'),
          content: const Text(
            '下载文件和下载记录会保留在本机，关闭标签不会删除它们。下载器使用普通会话，隔离会话中的登录附件可能无法下载。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('下载'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    try {
      await ref
          .read(downloadProvider.notifier)
          .startDownload(
            url: url,
            suggestedFilename: suggestedFilename,
            mimeType: mimeType,
            contentLength: contentLength,
          );
    } catch (_) {
      if (mounted) ToastService.showError('无法创建下载，请检查存储空间后重试');
    }
  }

  Future<void> _goBack() => _traverseHistory(back: true);

  Future<void> _goForward() => _traverseHistory(back: false);

  bool _traversing = false;

  Future<void> _traverseHistory({required bool back}) async {
    final controller = _controller;
    final tab = _tabs.byId(_tabId);
    if (tab == null || _traversing) return;
    final target = back ? tab.backUrl : tab.forwardUrl;
    if (target == null) return;
    if (controller == null) {
      if (webViewRenderGone) {
        _pendingTraversalTarget = target;
        _pendingTraversalBack = back;
        await _navigateToUrl(target);
      }
      return;
    }
    _traversing = true;
    try {
      // 冷恢复后的 WebView 只有当前页。用 loadUrl 回退一次后，它的原生
      // 历史会与标签历史方向相反；必须核对目标，不能只看 canGoBack。
      String? nativeTarget;
      try {
        final history = await controller.getCopyBackForwardList();
        final entries = history?.list;
        final current = history?.currentIndex;
        if (entries != null && current != null) {
          final index = current + (back ? -1 : 1);
          if (index >= 0 && index < entries.length) {
            nativeTarget = entries[index].url?.toString();
          }
        }
      } catch (_) {
        // 平台不支持历史快照时使用已保存的 URL 历史。
      }
      if (!mounted || controller != _controller) return;
      _pendingTraversalTarget = target;
      _pendingTraversalBack = back;
      _armTraversalExpiry();
      if (nativeTarget == target) {
        if (back) {
          await controller.goBack();
        } else {
          await controller.goForward();
        }
      } else {
        await controller.loadUrl(urlRequest: URLRequest(url: WebUri(target)));
      }
    } catch (_) {
      _clearPendingTraversal();
      if (mounted) ToastService.showError('页面切换失败，请重试');
    } finally {
      _traversing = false;
    }
  }

  /// 把一次已完成的导航写进标签历史。
  ///
  /// 只有「刚点过后退/前进，且落地的 URL 正好是那一步的目标」才标记成
  /// 历史遍历；其余一律按新导航处理（截断前进历史后追加）。
  void _recordNavigation(String url, {String? title}) {
    final traversal = url == _pendingTraversalTarget;
    final traversalBack = traversal ? _pendingTraversalBack : null;
    if (traversal) _clearPendingTraversal();
    _tabs.recordNavigation(
      _tabId,
      url,
      title: title,
      historyTraversal: traversal,
      traversalBack: traversalBack,
    );
  }

  void _goHome() {
    if (_isPopup) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _share() async {
    if (_currentUrl.isEmpty) return;
    try {
      await SharePlus.instance.share(
        ShareParams(text: _currentUrl, subject: _currentTitle),
      );
    } catch (e) {
      if (mounted) ToastService.showError('分享失败：$e');
    }
  }

  void _openBookmarks() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const BookmarkListPage()),
    );
  }

  void _switchToTab(BrowserTab tab) {
    if (tab.id == _tabId) return;
    // 先落位置再换页：pushReplacement 会等转场结束才 dispose 旧页面，
    // 等它来保存就来不及给新页面用了。
    _saveScrollToTab();
    _tabs.setActive(tab.id);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => WebViewPage(url: tab.url, tabId: tab.id),
      ),
    );
  }

  void _closeActiveTab() {
    _saveScrollToTab();
    if (_isPopup) {
      _tabs.close(_tabId);
      final opener = widget.openerTabId;
      if (opener != null && _tabs.byId(opener) != null) {
        _tabs.setActive(opener);
      }
      Navigator.of(context).pop();
      return;
    }
    final next = _tabs.close(_tabId);
    if (!mounted) return;
    if (next == null) {
      Navigator.of(context).pop();
    } else {
      _switchToTab(next);
    }
  }

  Future<void> _showTabs() async {
    _saveScrollToTab();
    _tabs.setActive(_tabId);
    await showBrowserTabsSheet(
      context,
      onSelect: (tab) {
        if (!mounted) return;
        _switchToTab(tab);
      },
      onClose: (tab) {
        if (!mounted) return;
        final next = _tabs.active;
        if (next == null) {
          Navigator.of(context).pop();
        } else {
          _switchToTab(next);
        }
      },
      onCloseAll: () {
        // 标签已经全部关闭：只 pop 一层会退回被压住的旧 WebView 页，
        // 出现「有页面无标签」。直接退回根路由（与“主页”按钮一致）。
        if (!mounted) return;
        Navigator.of(context).popUntil((route) => route.isFirst);
      },
    );
  }

  Future<void> _showFindSheet() async {
    if (_currentUrl.isEmpty) return;
    if (!FindInteractionController.isClassSupported()) {
      ToastService.showError('当前平台不支持页内查找');
      return;
    }
    _findStatus.value = '';
    final textController = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            MediaQuery.viewInsetsOf(sheetContext).bottom + 12,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: textController,
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: '在页面中查找',
                  prefixIcon: Icon(Symbols.find_in_page_rounded),
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) {
                  if (value.isEmpty) {
                    unawaited(_findController.clearMatches());
                    _findStatus.value = '';
                  } else {
                    unawaited(_findController.findAll(find: value));
                  }
                },
                onSubmitted: (_) =>
                    unawaited(_findController.findNext(forward: true)),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  ValueListenableBuilder<String>(
                    valueListenable: _findStatus,
                    builder: (context, status, _) {
                      return Text(
                        status,
                        style: Theme.of(context).textTheme.bodySmall,
                      );
                    },
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '上一个',
                    onPressed: () =>
                        unawaited(_findController.findNext(forward: false)),
                    icon: const Icon(Symbols.keyboard_arrow_up_rounded),
                  ),
                  IconButton(
                    tooltip: '下一个',
                    onPressed: () =>
                        unawaited(_findController.findNext(forward: true)),
                    icon: const Icon(Symbols.keyboard_arrow_down_rounded),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
    textController.dispose();
    if (!mounted) return;
    await _findController.clearMatches();
    _findStatus.value = '';
  }

  Future<void> _toggleDesktopMode() async {
    final next = !_desktopMode;
    setState(() => _desktopMode = next);
    _tabs.setDesktopMode(_tabId, next);
    final controller = _controller;
    if (controller == null) return;
    await controller.setSettings(settings: _buildSettings());
    await controller.reload();
  }

  /// A1：为当前站点一键启用/停用加速。
  ///
  /// 复用 Wave A 修好的 [NetworkSettingsService.restartProxy]（真 stop+start、
  /// 返回真实结果、同刻只允许一次）；这里再加 350ms 去抖，避免菜单连点把
  /// 在途请求反复打断。新增范围会扩大设备 CA 的解密面，必须先二次确认。
  Future<void> _toggleCurrentSiteAcceleration() async {
    if (_isPrivate) {
      ToastService.showInfo('无痕标签不提供一键加速（改动会写入全局加速范围）');
      return;
    }
    if (!BrowserUrl.isWebUrl(_currentUrl)) {
      ToastService.showInfo('当前页面不是网页，无法加速');
      return;
    }
    final now = DateTime.now();
    final lastAt = _lastSiteAccelToggleAt;
    if (lastAt != null && now.difference(lastAt) < _siteAccelDebounce) {
      // 350ms 去抖：菜单关闭/连点时的重复选择只执行一次。
      return;
    }
    _lastSiteAccelToggleAt = now;
    if (_siteAccelBusy) {
      ToastService.showInfo('网关正在重启，请稍候');
      return;
    }

    final plan = SiteAccelerationToggle.plan(
      currentHosts: BrowserScopeService.instance.mitmHosts,
      urlOrHost: _currentUrl,
    );
    if (!plan.isValid) {
      ToastService.showError(plan.error ?? '无法识别站点域名');
      return;
    }
    // 确认框也算「在途」：对话框打开期间菜单还能再触发一次，若等确认后
    // 才置位 busy，会出现两次 setMitmHosts + 两次网关重启（QA-3）。
    _siteAccelBusy = true;
    setState(() {});
    try {
      if (plan.requiresConfirm) {
        final confirmed = await _confirmSiteAcceleration(plan);
        if (confirmed != true || !mounted) return;
      }
      final update = await BrowserScopeService.instance.setMitmHosts(
        plan.nextHosts,
      );
      final restarted = await NetworkSettingsService.instance.restartProxy();
      final processMode = NetworkSettingsService.instance.proxyIsProcessMode;
      if (!mounted) return;
      final String message;
      if (plan.enabledAfter) {
        message = processMode
            ? '已加入加速范围，但桌面预览为进程模式：不会生效'
            : restarted
            ? '已启用 ${plan.host} 加速：刷新页面后生效'
            : '范围已保存，但网关重启失败（原因见网络设置）';
      } else if (update.restoredDefaults) {
        // 停用的是最后一个自定义域名：范围会回到默认值，不能只说
        // 「已停止加速」，否则用户会以为范围被清空（QA-1）。
        message = processMode
            ? '已停止加速 ${plan.host}，范围恢复默认（linux.do/ldstatic.com）：桌面进程模式不会生效'
            : restarted
            ? '已停止加速 ${plan.host}，范围恢复默认（linux.do/ldstatic.com）：刷新页面后生效'
            : '范围已恢复默认，但网关重启失败（原因见网络设置）';
      } else {
        message = processMode
            ? '已从加速范围移除，但桌面预览为进程模式：不会生效'
            : restarted
            ? '已停止加速 ${plan.host}：刷新页面后直连'
            : '范围已保存，但网关重启失败（原因见网络设置）';
      }
      if (processMode) {
        ToastService.showInfo(message);
      } else if (restarted) {
        ToastService.showSuccess(message);
      } else {
        ToastService.showError(message);
      }
    } catch (e) {
      if (mounted) ToastService.showError('切换加速失败：$e');
    } finally {
      _siteAccelBusy = false;
      if (mounted) setState(() {});
    }
  }

  Future<bool?> _confirmSiteAcceleration(SiteAccelerationPlan plan) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          plan.enabledAfter ? '将 ${plan.host} 加入加速范围？' : '停止加速 ${plan.host}？',
        ),
        content: Text(plan.confirmReason ?? ''),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(plan.enabledAfter ? '加入并重启网关' : '停止加速'),
          ),
        ],
      ),
    );
  }

  /// A3：把当前页面另存为静态离线快照（zip：HTML + 已抓取图片）。
  ///
  /// 只对用户显式点击执行；无痕标签不提供，避免把浏览内容留在磁盘。动态
  /// 渲染页（Discourse 等）保存后交互失效，提示文案里明确「静态快照」。
  Future<void> _saveOfflineSnapshot() async {
    if (_snapshotSaving) return;
    if (_isPrivate) {
      ToastService.showInfo('无痕标签不提供离线快照（避免把浏览内容留在磁盘）');
      return;
    }
    final controller = _controller;
    if (controller == null || !BrowserUrl.isWebUrl(_currentUrl)) {
      ToastService.showInfo('当前页面不能保存离线快照');
      return;
    }
    setState(() => _snapshotSaving = true);
    // 保存可能跨越路由销毁，预先取得全局 notifier，不能完成后再读已失效的 ref。
    final downloads = ref.read(downloadProvider.notifier);
    ToastService.showInfo('正在保存离线快照（仅静态内容，动态功能会失效）…');
    try {
      final raw = await controller.evaluateJavascript(
        source: offlineSnapshotCollectScript,
      );
      final data = _snapshotPayload(raw);
      final html = data?['html']?.toString() ?? '';
      if (html.isEmpty) {
        ToastService.showError('离线快照保存失败：没有取到页面内容');
        return;
      }
      final returnedUrl = data?['url']?.toString().trim() ?? '';
      final pageUrl = returnedUrl.isEmpty ? _currentUrl : returnedUrl;
      final returnedTitle = data?['title']?.toString().trim() ?? '';
      final title = returnedTitle.isEmpty ? _currentTitle : returnedTitle;
      final images =
          (data?['images'] as List?)?.map((e) => e.toString()) ??
          const <String>[];
      final result = await OfflineSnapshotService.save(
        url: pageUrl,
        title: title,
        html: html,
        imageUrls: images,
      );
      if (result == null) {
        ToastService.showError('离线快照保存失败：没有可保存的内容');
        return;
      }
      downloads.addCompletedFile(
        url: pageUrl,
        fileName: p.basename(result.savePath),
        savePath: result.savePath,
        fileSize: result.bytes,
        mimeType: 'application/zip',
      );
      if (!mounted) return;
      final missing = result.missingAssetCount > 0
          ? '，${result.missingAssetCount} 个图片未抓到'
          : '';
      ToastService.show(
        '离线快照已保存（${result.assetCount} 张图片$missing），可在下载列表查看',
        actionLabel: '查看',
        onAction: () => DownloadListPage.navigateTo(),
      );
    } catch (e) {
      ToastService.showError('离线快照保存失败：$e');
    } finally {
      if (mounted) setState(() => _snapshotSaving = false);
    }
  }

  /// 解析 WebView 注入脚本返回值（Android 可能直接给 Map，WKWebView 给 JSON 串）。
  static Map<String, dynamic>? _snapshotPayload(Object? raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  /// 提取当前网页正文并打开 AI 翻译/总结面板。
  ///
  /// 只读取可见文本，不上传页面 HTML；正文为空（登录墙、还没加载完）时
  /// 直接提示，避免给模型送一段空白。
  Future<void> _runPageAi(WebPageAiMode mode) async {
    final controller = _controller;
    if (controller == null || !BrowserUrl.isWebUrl(_currentUrl)) {
      ToastService.showInfo('当前页面没有可处理的网页正文');
      return;
    }
    try {
      final raw = await controller.evaluateJavascript(
        source: WebPageAiService.extractPageTextScript,
      );
      final text = raw is String ? raw : raw?.toString() ?? '';
      if (!mounted) return;
      if (WebPageAiService.normalizePageText(text).isEmpty) {
        ToastService.showInfo('没有取到网页正文，可能这个页面需要登录或还没加载完');
        return;
      }
      await showWebPageAiSheet(
        context,
        mode: mode,
        pageUrl: _currentUrl,
        pageTitle: _currentTitle,
        pageText: text,
      );
    } catch (e) {
      debugPrint('[WebViewPage] 提取网页正文失败: $e');
      if (mounted) ToastService.showError('无法读取网页正文，请稍后重试');
    }
  }

  void _handleMenuAction(String action) {
    switch (action) {
      case 'new_tab':
        _tabs.create();
        final tab = _tabs.active;
        if (tab != null && mounted) _switchToTab(tab);
        break;
      case 'new_private_tab':
        final tab = _tabs.create(isPrivate: true);
        if (mounted) _switchToTab(tab);
        break;
      case 'find':
        _showFindSheet();
        break;
      case 'toggle_desktop':
        _toggleDesktopMode();
        break;
      case 'toggle_site_accel':
        unawaited(_toggleCurrentSiteAcceleration());
        break;
      case 'offline_snapshot':
        unawaited(_saveOfflineSnapshot());
        break;
      case 'reopen_closed':
        final reopened = _tabs.reopenLastClosed();
        if (reopened == null) {
          ToastService.showError('没有可重新打开的标签');
        } else if (mounted) {
          _switchToTab(reopened);
        }
        break;
      case 'toggle_bookmark':
        _toggleBookmark();
        break;
      case 'share':
        _share();
        break;
      case 'bookmarks':
        _openBookmarks();
        break;
      case 'history':
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const WebHistoryPage()),
        );
        break;
      case 'downloads':
        DownloadListPage.navigateTo();
        break;
      case 'clear_data':
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const BrowserDataPage()),
        );
        break;
      case 'translate_page':
        unawaited(_runPageAi(WebPageAiMode.translate));
        break;
      case 'summarize_page':
        unawaited(_runPageAi(WebPageAiMode.summarize));
        break;
      case 'copy_url':
        _copyUrl();
        break;
      case 'open_external':
        _openInExternalBrowser();
        break;
      case 'home':
        _goHome();
        break;
    }
  }

  /// 网页要开新窗口（`window.open` / `target=_blank`）：叠一页浏览器承载它。
  ///
  /// 必须同步答应，网页拿到的窗口对象才是这一页（支付弹窗先开空窗口再改地址）。
  Future<bool?> _openPopupWindow(
    InAppWebViewController controller,
    CreateWindowAction action,
  ) async {
    final url = action.request.url?.toString() ?? '';
    if (!mounted || _controller != controller) return false;
    if (action.hasGesture == false) {
      // 没有用户手势（Promise / 异步回调里的 window.open、WebView2 的
      // IsUserInitiated=false）时插件不会再建窗。以前这里直接 return false，
      // 用户看到的就是「点了站外链接完全没反应」：有地址就在当前标签打开，
      // 没地址就明确提示被拦截，不要静默丢弃。
      if (url.isNotEmpty && url != 'about:blank') {
        unawaited(_navigateToUrl(url));
        ToastService.showInfo('已阻止弹窗，改在当前标签打开');
      } else {
        ToastService.showInfo('网页尝试打开新窗口，已被拦截');
      }
      return false;
    }
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => WebViewPage(
            url: url,
            allowPopups: true,
            windowId: action.windowId,
            openerTabId: _tabId,
            private: _isPrivate,
          ),
        ),
      ),
    );
    return true;
  }

  /// 网页 `window.close()`：关掉自己开的那一页。
  void _closePopupWindow() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).removeRoute(route);
    }
  }

  /// 允许 WebView 内部加载的 scheme
  static const _allowedSchemes = {'http', 'https', 'about', 'data', 'blob'};

  /// 拦截 URL 加载：对非 HTTP(S) 的应用链接弹出确认对话框
  Future<NavigationActionPolicy> _shouldOverrideUrlLoading(
    InAppWebViewController controller,
    NavigationAction navigationAction,
  ) async {
    final url = navigationAction.request.url;
    if (url == null) return NavigationActionPolicy.ALLOW;

    final scheme = url.scheme.toLowerCase();

    // HTTP(S) 和内部 scheme 正常加载
    if (_allowedSchemes.contains(scheme)) {
      if (scheme == 'http' || scheme == 'https') {
        final urlString = url.toString();
        if (_isAcceleratedUrl(urlString)) {
          // 不在拦截回调里 await 网关：standbyExitTimeout 最长 15s，而
          // 这个回调返回前导航根本没开始（Android 上是「先拦下再重发」），
          // 表现就是点了链接没反应、地址栏还停在旧地址。网关启动交给
          // onLoadStart / onWebViewCreated / _navigateToUrl 的既有路径。
          unawaited(_ensureGatewayStarted(urlString));
        }
        if (navigationAction.isForMainFrame) _ensureWebViewUse(urlString);
      }
      return NavigationActionPolicy.ALLOW;
    }

    // javascript: 静默阻止
    if (scheme == 'javascript') {
      return NavigationActionPolicy.CANCEL;
    }

    // 应用自有 scheme 直接交给深链服务，避免授权回调被当成外部应用
    // 链接弹出确认框，或在 WebView 内导航失败。
    if (scheme == 'fluxdo' || scheme == 'discourse') {
      DeepLinkService.instance.handleUri(url);
      return NavigationActionPolicy.CANCEL;
    }

    // 其他 scheme（应用链接）：解析目标应用并弹出确认对话框
    final urlString = url.toString();
    if (!mounted) return NavigationActionPolicy.CANCEL;

    // 通过原生代码解析目标应用信息
    final appInfo = await AppLinkService.resolveAppLink(urlString);

    if (!mounted) return NavigationActionPolicy.CANCEL;

    final confirmed = await showAppLinkConfirmDialog(
      context,
      urlString,
      appName: appInfo.appName,
      appIcon: appInfo.appIcon,
    );

    if (confirmed == true) {
      final success = await AppLinkService.launchAppLink(urlString);
      if (!success && mounted) {
        ToastService.showError(S.current.webview_noAppForLink);
      }
    }

    // 无论用户选择如何，都不让 WebView 加载此 URL
    return NavigationActionPolicy.CANCEL;
  }

  /// 弹出 URL 输入对话框。
  ///
  /// 为避免 BackdropFilter 对实时 WebView 做高斯模糊导致的掉帧，
  /// 先截图盖在 WebView 之上，让对话框模糊的是静态图像。
  /// 截图覆盖后 WebView 也不再持有 InputConnection，键盘可立即弹出。
  Future<void> _showUrlInput() async {
    Uint8List? snapshot;
    try {
      snapshot = await _controller?.takeScreenshot();
    } catch (_) {
      // 截图失败仍允许输入地址（例如渲染进程刚被回收）。
    }
    if (!mounted) return;
    if (snapshot != null) {
      setState(() => _webViewSnapshot = snapshot);
    }

    final history = ref.read(webHistoryProvider);
    try {
      await showAppDialog<void>(
        context: context,
        builder: (_) => BrowserAddressDialog(
          initialUrl: _currentUrl,
          history: history,
          onSubmit: (value) => unawaited(_navigateToUrl(value)),
        ),
      );
    } finally {
      if (mounted && _webViewSnapshot != null) {
        setState(() => _webViewSnapshot = null);
      }
    }
  }

  Future<void> _navigateToUrl(String input) async {
    final url = BrowserUrl.normalize(
      input,
      template: BrowserSearchEngineService.instance.template,
    );
    if (url.isEmpty) return;
    final controller = _controller;
    if (controller == null) {
      if (!mounted) return;
      // WebView 还没建好（混合合成首帧、切标签转场中）或渲染进程刚退出：
      // 把这次请求挂到创建流程上。以前这里直接 return，用户点书签/快捷
      // 入口/错误页「重试」毫无反应，地址栏还显示旧内容。
      setState(() {
        _pendingLoadUrl = url;
        _currentUrl = url;
        _currentTitle = '';
        _loadFailure = null;
        _lastStartedUrl = url;
      });
      if (webViewRenderGone) reloadAfterRenderGone();
      return;
    }
    try {
      if (_isAcceleratedUrl(url)) {
        await _ensureGatewayStarted(url);
        if (!mounted || _controller != controller) return;
      }
      _ensureWebViewUse(url);
      _clearPendingTraversal();
      await controller.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
    } catch (e) {
      debugPrint('[WebViewPage] 地址栏加载失败: $e');
      if (mounted) ToastService.showError('打开失败：$e');
    }
  }

  Future<void> _toggleBookmark() async {
    final url = _currentUrl;
    if (_isPrivate || !BrowserUrl.isWebUrl(url)) return;
    try {
      final added = await ref
          .read(webBookmarkProvider.notifier)
          .toggle(url, _currentTitle);
      if (!mounted) return;
      ToastService.showSuccess(
        added
            ? S.current.webview_bookmarkAdded
            : S.current.webview_bookmarkRemoved,
      );
    } catch (_) {
      if (mounted) ToastService.showError('未能保存书签更改，请重试');
    }
  }

  Future<void> _handleBackNavigation() async {
    if (_navigationBusy) return;
    _navigationBusy = true;
    try {
      if (_tabs.byId(_tabId)?.canGoBack == true &&
          (_controller != null || webViewRenderGone)) {
        await _goBack();
      } else if (mounted) {
        Navigator.of(context).pop();
      }
    } finally {
      _navigationBusy = false;
    }
  }

  Future<void> _copyUrl() async {
    if (_currentUrl.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: _currentUrl));
      if (mounted) {
        ToastService.showSuccess(S.current.common_linkCopied);
      }
    }
  }

  Future<void> _openInExternalBrowser() async {
    if (_currentUrl.isEmpty) return;

    try {
      final success = await launchInExternalBrowser(_currentUrl);
      if (!success && mounted) {
        ToastService.showError(S.current.webview_cannotOpenBrowser);
      }
    } catch (e) {
      if (mounted) {
        ToastService.showError(S.current.webview_openFailed(e.toString()));
      }
    }
  }
}

/// 主文档加载失败的信息（只在内存里，用于错误页展示）。
class _LoadFailure {
  const _LoadFailure({required this.url, required this.message});

  final String url;
  final String message;
}
