import 'package:flutter/material.dart';
import 'package:app_icons/app_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/app_state_refresher.dart';
import '../providers/core_providers.dart';
import '../providers/web_history_provider.dart';
import '../services/browser/browser_data_cleaner.dart';
import '../services/network/cookie/cookie_store_observer.dart';
import '../services/toast_service.dart';
import '../utils/dialog_utils.dart';

/// 浏览器“清除浏览数据”页面。
///
/// 与「数据管理」里的图片/AI 缓存区分：这里只处理 WebView 的网页缓存、
/// Cookie、站点存储和浏览历史。
class BrowserDataPage extends ConsumerStatefulWidget {
  const BrowserDataPage({super.key});

  @override
  ConsumerState<BrowserDataPage> createState() => _BrowserDataPageState();
}

enum _BrowserDataKind { cache, cookies, siteStorage, history }

class _BrowserDataPageState extends ConsumerState<BrowserDataPage> {
  final BrowserDataCleaner _cleaner = BrowserDataCleaner.platform();
  final Set<_BrowserDataKind> _selected = {
    _BrowserDataKind.cache,
    _BrowserDataKind.siteStorage,
  };
  bool _clearing = false;

  bool get _includesCookies => _selected.contains(_BrowserDataKind.cookies);

  Future<void> _clearSelected() async {
    if (_selected.isEmpty || _clearing) return;
    final kinds = {..._selected};

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除所选浏览数据？'),
        content: Text(
          [
            if (kinds.contains(_BrowserDataKind.cache)) '• 网页缓存：已下载的图片、脚本和页面副本',
            if (kinds.contains(_BrowserDataKind.cookies))
              '• Cookie：所有网站的登录状态，包括 linux.do（需要重新登录）',
            if (kinds.contains(_BrowserDataKind.siteStorage))
              '• 站点存储：网页的本地设置、离线数据和 IndexedDB',
            if (kinds.contains(_BrowserDataKind.history)) '• 浏览历史：本机记录，不影响书签',
            '',
            '此操作不可撤销。',
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    // 容器必须在任何 await 之前取好：清 Cookie 之后本页可能已被重建/销毁。
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _clearing = true);
    final errors = <String>[];
    final unsupported = <String>[];
    try {
      if (kinds.contains(_BrowserDataKind.cookies)) {
        try {
          final result = await _cleaner.clearCookies();
          if (result == BrowserDataClearResult.unsupported) {
            unsupported.add('Cookie');
          } else {
            await _resetForumSession(container);
          }
        } catch (e) {
          errors.add('Cookie：$e');
        }
      }
      if (kinds.contains(_BrowserDataKind.cache)) {
        try {
          final result = await _cleaner.clearCache();
          if (result == BrowserDataClearResult.unsupported) {
            unsupported.add('网页缓存');
          }
        } catch (e) {
          errors.add('网页缓存：$e');
        }
      }
      if (kinds.contains(_BrowserDataKind.siteStorage)) {
        try {
          final result = await _cleaner.clearSiteStorage();
          if (result == BrowserDataClearResult.unsupported) {
            unsupported.add('网站存储');
          }
        } catch (e) {
          errors.add('网站存储：$e');
        }
      }
      if (kinds.contains(_BrowserDataKind.history)) {
        ref.read(webHistoryProvider.notifier).clearAll();
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }

    if (!mounted) return;
    if (errors.isNotEmpty) {
      ToastService.showError('部分数据清除失败：${errors.join('；')}');
      return;
    }
    if (unsupported.isEmpty) {
      ToastService.showSuccess('已清除所选浏览数据');
      return;
    }
    ToastService.showInfo('已清除其余数据；当前平台不支持清理：${unsupported.join('、')}');
  }

  /// 清掉 Cookie 后，论坛的本地登录态也要一起收敛，否则界面会显示
  /// “已登录”但请求全部 403/需要重新验证。
  Future<void> _resetForumSession(ProviderContainer container) async {
    await ref.read(discourseServiceProvider).logout(callApi: false);
    await AppStateRefresher.resetForLogout(container);
    CookieStoreObserver.instance.notifyExternalChange();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('清除浏览数据')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text(
            '只清理浏览器数据，不影响应用设置、书签和已下载的文件。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _buildTile(
                  kind: _BrowserDataKind.cache,
                  icon: Symbols.cached_rounded,
                  title: '网页缓存',
                  subtitle: '图片、脚本和页面副本。清除后首次打开会重新下载，可能变慢。',
                ),
                const Divider(height: 1),
                _buildTile(
                  kind: _BrowserDataKind.cookies,
                  icon: Symbols.cookie_rounded,
                  title: 'Cookie 与登录状态',
                  subtitle: '所有网站的登录 Cookie，包括 linux.do。清除后需要重新登录。',
                  warning: true,
                ),
                const Divider(height: 1),
                _buildTile(
                  kind: _BrowserDataKind.siteStorage,
                  icon: Symbols.storage_rounded,
                  title: '网站存储',
                  subtitle: '网页保存的本地设置、离线数据和 IndexedDB。',
                ),
                const Divider(height: 1),
                _buildTile(
                  kind: _BrowserDataKind.history,
                  icon: Symbols.history_rounded,
                  title: '浏览历史',
                  subtitle: '本机的网页访问记录，不影响书签和快捷访问。',
                ),
              ],
            ),
          ),
          if (_includesCookies) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Symbols.warning_rounded,
                    size: 18,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '清除 Cookie 会退出 linux.do 登录，并重置本地会话状态。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _selected.isEmpty || _clearing ? null : _clearSelected,
            icon: _clearing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Symbols.delete_sweep_rounded),
            label: Text(_clearing ? '正在清除…' : '清除所选（${_selected.length}）'),
          ),
        ],
      ),
    );
  }

  Widget _buildTile({
    required _BrowserDataKind kind,
    required IconData icon,
    required String title,
    required String subtitle,
    bool warning = false,
  }) {
    final selected = _selected.contains(kind);
    return CheckboxListTile(
      value: selected,
      onChanged: _clearing
          ? null
          : (value) {
              setState(() {
                if (value == true) {
                  _selected.add(kind);
                } else {
                  _selected.remove(kind);
                }
              });
            },
      secondary: Icon(
        icon,
        color: warning && selected ? Theme.of(context).colorScheme.error : null,
      ),
      title: Text(title),
      subtitle: Text(subtitle),
      controlAffinity: ListTileControlAffinity.trailing,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    );
  }
}
