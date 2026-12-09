import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/browser_tab.dart';
import '../models/web_history_item.dart';
import '../providers/read_later_provider.dart' show appReadyProvider;
import '../providers/web_history_provider.dart';
import '../services/browser/browser_tabs_service.dart';
import '../services/browser/browser_search_engine.dart';
import '../services/browser/browser_url.dart';
import '../services/browser/browser_url_suggestions.dart';
import '../services/browser_trust_coordinator.dart';
import '../services/connectivity_service.dart';
import '../services/deep_link_service.dart';
import '../services/migration_notice.dart';
import '../services/toast_service.dart';
import '../utils/dialog_utils.dart';
import 'login_page.dart';
import '../services/network/doh/gateway_proxy_state.dart';
import '../services/network/doh/network_settings_service.dart';
import '../widgets/browser/browser_tabs_sheet.dart';
import '../widgets/browser/quick_access_grid.dart';
import 'browser_scope_page.dart';
import 'network_settings_page/network_settings_page.dart';
import 'bookmark_list_page.dart';
import 'browser_data_page.dart';
import 'download_list_page.dart';
import 'my_browser_page.dart';
import 'settings_page.dart';
import 'webview_page.dart';

/// cfbrowser 首页：原生浏览器体验 + 右上角收敛的原生论坛入口。
///
/// 打开 App 直接到这里，不再经过 linux.do 登录/预载页；论坛、书签、下载、
/// 加速范围都收进右上角菜单。linux.do 的代理保持待命，只有站内请求会走
/// MITM/ECH 范围。
class BrowserHomePage extends ConsumerStatefulWidget {
  /// 打开论坛列表的回调；为 null 时不显示入口
  final VoidCallback? onOpenForum;

  const BrowserHomePage({super.key, this.onOpenForum});

  @override
  ConsumerState<BrowserHomePage> createState() => _BrowserHomePageState();
}

class _BrowserHomePageState extends ConsumerState<BrowserHomePage> {
  final _urlController = TextEditingController();
  final _focusNode = FocusNode();
  final _scrollController = ScrollController();
  List<WebHistoryItem> _urlSuggestions = const [];

  /// B1：网关启动耗时（启动中状态行显示「已 Ns」）。
  DateTime? _gatewayStartingAt;
  Timer? _gatewayElapsedTimer;

  @override
  void initState() {
    super.initState();
    NetworkSettingsService.instance.isApplying.addListener(
      _onGatewayApplyChanged,
    );
    NetworkSettingsService.instance.restartPhase.addListener(
      _onGatewayApplyChanged,
    );
    // 失焦、滚动首页时收起补全建议（🔵1）
    _focusNode.addListener(_onFocusChanged);
    _scrollController.addListener(_onListScrolled);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 浏览器首页现在是启动页：这些原本由 MainPage/OnboardingGate 做的
      // 全局初始化要在这里补上，否则深链、CF 验证弹窗和“应用就绪”都没有上下文。
      ref.read(appReadyProvider.notifier).state = true;
      BrowserTrustCoordinator.instance.setNavigatorContext(context);
      DeepLinkService.instance.initialize(context);
      ConnectivityService().init();
      // 迁移导致登录态失效时，原本由 PreheatGate 弹的说明现在挂在这里
      // （PreheatGate 已不在首页链路上）。
      unawaited(showReloginRequiredIfNeeded(context));
    });
  }

  @override
  void dispose() {
    NetworkSettingsService.instance.isApplying.removeListener(
      _onGatewayApplyChanged,
    );
    NetworkSettingsService.instance.restartPhase.removeListener(
      _onGatewayApplyChanged,
    );
    _gatewayElapsedTimer?.cancel();
    _urlController.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// 网关开始/结束应用状态时维护「已 Ns」计时器（B1）。
  void _onGatewayApplyChanged() {
    final applying = NetworkSettingsService.instance.isApplying.value;
    if (applying) {
      _gatewayStartingAt ??= DateTime.now();
      _gatewayElapsedTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _gatewayStartingAt = null;
      _gatewayElapsedTimer?.cancel();
      _gatewayElapsedTimer = null;
    }
    if (mounted) setState(() {});
  }

  Future<void> _retryGateway() async {
    final ok = await NetworkSettingsService.instance.restartProxy();
    if (!mounted) return;
    if (ok) {
      ToastService.showSuccess('本地加速网关已重启');
    } else {
      ToastService.showError('重启失败，原因见网络设置');
    }
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus && _urlSuggestions.isNotEmpty && mounted) {
      setState(() => _urlSuggestions = const []);
    }
  }

  /// 首页一滚动就收起补全建议，避免挡住下面的内容（🔵1）。
  void _onListScrolled() {
    if (_scrollController.offset > 4 && _urlSuggestions.isNotEmpty && mounted) {
      setState(() => _urlSuggestions = const []);
    }
  }

  void _updateSuggestions(String query) {
    final value = query.trim().toLowerCase();
    if (value.length < 2) {
      if (mounted && _urlSuggestions.isNotEmpty) {
        setState(() => _urlSuggestions = const []);
      }
      return;
    }
    // 只读本地历史；主机名前缀命中优先于 URL/标题包含（🔵1）
    final results = rankBrowserUrlSuggestions(
      ref.read(webHistoryProvider),
      value,
    );
    if (!mounted) return;
    setState(() => _urlSuggestions = results);
  }

  void _selectSuggestion(WebHistoryItem item) {
    _urlController.text = item.url;
    _urlController.selection = TextSelection.collapsed(offset: item.url.length);
    _go(item.url);
  }

  void _go(String raw) {
    setState(() => _urlSuggestions = const []);
    final url = BrowserUrl.normalize(
      raw,
      template: BrowserSearchEngineService.instance.template,
    );
    if (url.isEmpty) return;
    _focusNode.unfocus();
    // 当前标签还是空白页时直接复用它，避免地址栏每输一次就多一个空标签。
    final active = BrowserTabsService.instance.active;
    if (active != null && active.url.isEmpty) {
      WebViewPage.openTab(context, active, url: url);
    } else {
      WebViewPage.open(context, url);
    }
  }

  /// DoH / 本地优选设置。放在首页右上角，避免每次都要先绕进「设置」。
  void _openNetworkSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const NetworkSettingsPage()),
    );
  }

  Future<void> _openScopeSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const BrowserScopePage()),
    );
    if (!mounted) return;
    setState(() {});
  }

  void _openTab(BrowserTab tab) {
    WebViewPage.openTab(context, tab);
  }

  Future<void> _showTabs() async {
    await showBrowserTabsSheet(context, onSelect: _openTab);
  }

  void _openLibrary() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const MyBrowserPage()),
    );
  }

  void _openBookmarks() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const BookmarkListPage()),
    );
  }

  /// 选搜索引擎：写偏好，地址栏与页内地址输入同时生效。
  Future<void> _chooseSearchEngine() async {
    final service = BrowserSearchEngineService.instance;
    final current = service.current.value;
    final picked = await showAppDialog<BrowserSearchEngine>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('搜索引擎'),
        children: [
          for (final engine in BrowserSearchEngine.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, engine),
              child: Row(
                children: [
                  Expanded(child: Text(engine.label)),
                  if (engine == current) const Icon(Symbols.check_rounded),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    await service.select(picked);
    if (!mounted) return;
    ToastService.showSuccess('搜索已切换到 ${picked.label}');
  }

  void _openDownloads() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const DownloadListPage()),
    );
  }

  void _openBrowserData() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const BrowserDataPage()),
    );
  }

  void _openSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SettingsPage()),
    );
  }

  Future<void> _openForum() async {
    // 进论坛前先唤醒 linux.do 代理，避免首页 API 直连撞 DNS 污染。
    final gatewayResult = await NetworkSettingsService.instance.leaveStandby();
    // 只有真的启动失败才提示；「按设计不需要跑」（DoH 关闭 / VPN 让路）
    // 是正常路径，以前会被误报成失败（🟡4）。
    if (gatewayResult == GatewayStandbyResult.failed && mounted) {
      // Y3：启动失败不能只留日志——这里给一次可见提示，网络设置里有详情。
      ToastService.showError('本地加速网关启动失败，请到「网络设置」查看原因');
    }
    if (mounted) widget.onOpenForum?.call();
  }

  void _handleMenuAction(String action) {
    switch (action) {
      case 'forum':
        unawaited(_openForum());
        break;
      case 'login':
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const LoginPage()),
        );
        break;
      case 'library':
        _openLibrary();
        break;
      case 'bookmarks':
        _openBookmarks();
        break;
      case 'search_engine':
        unawaited(_chooseSearchEngine());
        break;
      case 'reopen':
        _reopenClosedTab();
        break;
      case 'downloads':
        _openDownloads();
        break;
      case 'clear_data':
        _openBrowserData();
        break;
      case 'network':
        _openNetworkSettings();
        break;
      case 'scope':
        _openScopeSettings();
        break;
      case 'settings':
        _openSettings();
        break;
    }
  }

  void _reopenClosedTab() {
    final tab = BrowserTabsService.instance.reopenLastClosed();
    if (tab == null) {
      ToastService.showError('没有可重新打开的标签');
      return;
    }
    _openTab(tab);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final history = ref.watch(webHistoryProvider);
    final tabsService = BrowserTabsService.instance;

    return Scaffold(
      appBar: AppBar(
        title: const Text('cfbrowser'),
        actions: [
          IconButton(
            tooltip: '网络与优选（DoH）',
            onPressed: _openNetworkSettings,
            icon: const Icon(Symbols.bolt_rounded),
          ),
          ValueListenableBuilder<List<BrowserTab>>(
            valueListenable: tabsService.tabs,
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
          ValueListenableBuilder<int>(
            valueListenable: tabsService.recentlyClosedCount,
            builder: (context, closedCount, _) => PopupMenuButton<String>(
              tooltip: '更多',
              icon: const Icon(Symbols.more_vert_rounded),
              onSelected: _handleMenuAction,
              itemBuilder: (context) => [
                if (widget.onOpenForum != null)
                  const PopupMenuItem(
                    value: 'forum',
                    child: Row(
                      children: [
                        Icon(Symbols.forum_rounded),
                        SizedBox(width: 10),
                        Text('Linux.do 论坛'),
                      ],
                    ),
                  ),
                const PopupMenuItem(
                  value: 'login',
                  child: Row(
                    children: [
                      Icon(Symbols.login_rounded),
                      SizedBox(width: 10),
                      Text('登录 linux.do'),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'library',
                  child: Row(
                    children: [
                      Icon(Symbols.collections_bookmark_rounded),
                      SizedBox(width: 10),
                      Text('书签与历史'),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'bookmarks',
                  child: Row(
                    children: [
                      Icon(Symbols.star_rounded),
                      SizedBox(width: 10),
                      Text('书签'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'reopen',
                  enabled: closedCount > 0,
                  child: Row(
                    children: [
                      const Icon(Symbols.reopen_window_rounded),
                      const SizedBox(width: 10),
                      Text(
                        closedCount > 0
                            ? '重新打开关闭的标签（$closedCount）'
                            : '重新打开关闭的标签',
                      ),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'downloads',
                  child: Row(
                    children: [
                      Icon(Symbols.download_rounded),
                      SizedBox(width: 10),
                      Text('下载'),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'clear_data',
                  child: Row(
                    children: [
                      Icon(Symbols.delete_sweep_rounded),
                      SizedBox(width: 10),
                      Text('清除浏览数据'),
                    ],
                  ),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: 'network',
                  child: Row(
                    children: [
                      Icon(Symbols.bolt_rounded),
                      SizedBox(width: 10),
                      Text('网络与优选（DoH）'),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'scope',
                  child: Row(
                    children: [
                      Icon(Symbols.tune_rounded),
                      SizedBox(width: 10),
                      Text('加速范围'),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'search_engine',
                  child: Row(
                    children: [
                      Icon(Symbols.manage_search_rounded),
                      SizedBox(width: 10),
                      Text('搜索引擎'),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'settings',
                  child: Row(
                    children: [
                      Icon(Symbols.settings_rounded),
                      SizedBox(width: 10),
                      Text('设置'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      body: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          TextField(
            controller: _urlController,
            focusNode: _focusNode,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            autocorrect: false,
            onChanged: _updateSuggestions,
            onSubmitted: _go,
            decoration: InputDecoration(
              hintText: '输入网址或搜索词',
              prefixIcon: const Icon(Symbols.search_rounded),
              suffixIcon: IconButton(
                icon: const Icon(Symbols.arrow_forward_rounded),
                onPressed: () => _go(_urlController.text),
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
          ),
          if (_urlSuggestions.isNotEmpty)
            Card(
              margin: const EdgeInsets.only(top: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in _urlSuggestions)
                    ListTile(
                      dense: true,
                      leading: const Icon(Symbols.history_rounded),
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
                      onTap: () => _selectSuggestion(item),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          AnimatedBuilder(
            // Y3：首页状态行消费网关运行/失败状态与优选赢家，启动失败要在
            // 主路径可见，而不是只藏在「网络设置」一页里。
            // B1：并入 isApplying/restartPhase，区分「启动中/停止中/待命/关闭」。
            animation: Listenable.merge([
              NetworkSettingsService.instance.notifier,
              NetworkSettingsService.instance.selectStatusNotifier,
              NetworkSettingsService.instance.isApplying,
              NetworkSettingsService.instance.restartPhase,
            ]),
            builder: (context, _) {
              final service = NetworkSettingsService.instance;
              final serverIp = service.current.serverIp;
              final winnerIp = service.selectStatusNotifier.value?.winnerIp;
              final state = service.proxyState;
              final phase = service.restartPhase.value;
              final startedAt = _gatewayStartingAt;
              final elapsed = startedAt == null
                  ? 0
                  : DateTime.now().difference(startedAt).inSeconds;
              final hasFixedIp = serverIp != null && serverIp.isNotEmpty;
              final String text;
              IconData icon = Symbols.bolt_rounded;
              var isError = false;
              switch (state) {
                case GatewayProxyState.starting:
                  text = phase == GatewayRestartPhase.stopping
                      ? '本地加速网关：正在停止旧网关（已 ${elapsed}s）'
                      : '本地加速网关：启动中（已 ${elapsed}s，最多 15s）';
                case GatewayProxyState.running:
                  text = winnerIp != null && winnerIp.isNotEmpty
                      ? '本地加速网关运行中：出口 $winnerIp'
                      : '本地加速网关运行中';
                case GatewayProxyState.failed:
                  icon = Symbols.error_rounded;
                  isError = true;
                  text = '本地加速网关启动失败：点此查看网络设置';
                case GatewayProxyState.standby:
                  text = hasFixedIp
                      ? 'Linux.do 固定出口：$serverIp（按需启用）'
                      : 'Linux.do 加速：按需启用（首次访问加速站点时启动）';
                case GatewayProxyState.off:
                  text = hasFixedIp
                      ? 'Linux.do 固定出口：$serverIp（加速已关闭）'
                      : 'Linux.do 加速：已关闭（范围内站点走直连）';
              }
              return InkWell(
                onTap: _openNetworkSettings,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 6,
                    horizontal: 4,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 16,
                        color: isError
                            ? theme.colorScheme.error
                            : theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          text,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: isError ? theme.colorScheme.error : null,
                          ),
                        ),
                      ),
                      if (state == GatewayProxyState.failed)
                        TextButton(
                          onPressed: _retryGateway,
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          child: const Text('重试'),
                        ),
                      Icon(
                        Symbols.chevron_right_rounded,
                        size: 16,
                        color: theme.colorScheme.outline,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 20),
          QuickAccessGrid(onOpen: _go),
          ValueListenableBuilder<List<BrowserTab>>(
            valueListenable: tabsService.tabs,
            builder: (context, tabs, _) {
              if (tabs.isEmpty) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Text(
                        '标签页（${tabs.length}）',
                        style: theme.textTheme.titleSmall,
                      ),
                      const Spacer(),
                      TextButton(onPressed: _showTabs, child: const Text('管理')),
                    ],
                  ),
                  for (final tab in tabs.take(4))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(
                        tab.isPrivate
                            ? Symbols.visibility_off_rounded
                            : Symbols.public_rounded,
                        color: tab.isPrivate
                            ? theme.colorScheme.tertiary
                            : null,
                      ),
                      title: Text(
                        tab.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        tab.url.isEmpty ? '新标签页' : tab.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: IconButton(
                        tooltip: '关闭',
                        icon: const Icon(Symbols.close_rounded, size: 18),
                        onPressed: () => tabsService.close(tab.id),
                      ),
                      onTap: () => _openTab(tab),
                    ),
                  if (tabs.length > 4)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: _showTabs,
                        child: Text('还有 ${tabs.length - 4} 个标签页'),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 24),
          Text('最近访问', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          if (history.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('还没有记录', style: theme.textTheme.bodySmall),
            )
          else
            for (final item in history.take(20))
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
                onTap: () => _go(item.url),
              ),
        ],
      ),
    );
  }
}
