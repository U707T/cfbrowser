import 'package:flutter/material.dart';
import 'package:app_icons/app_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ai_model_manager/ai_model_manager.dart'
    show SwipeActionCell, SwipeAction, SwipeActionScope;

import '../models/web_history_item.dart';
import '../services/browser/browser_url.dart';
import '../services/browser/browser_search_engine.dart';
import '../providers/web_bookmark_provider.dart';
import '../providers/web_history_provider.dart';
import '../utils/time_utils.dart';
import '../l10n/s.dart';
import '../utils/dialog_utils.dart';

import 'package:m3e_ui/m3e_ui.dart';

import 'bookmark_list_page.dart';
import 'webview_page.dart';
import 'download_list_page.dart';
import '../widgets/layout/master_detail_layout.dart';

// ---------------------------------------------------------------------------
// 内置浏览器主页 — 地址栏 + 功能入口
// ---------------------------------------------------------------------------

class MyBrowserPage extends ConsumerWidget {
  const MyBrowserPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bookmarkCount = ref.watch(
      webBookmarkProvider.select((list) => list.length),
    );

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.myBrowser_title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 地址栏
          _AddressBar(onSubmit: (url) => _openUrl(context, url)),
          const SizedBox(height: 24),
          // 功能入口
          SegmentedCardGroup(
            children: [
              _EntryTile(
                icon: Symbols.star_rounded,
                iconColor: Colors.amber,
                title: context.l10n.myBrowser_bookmarks,
                subtitle: context.l10n.myBrowser_bookmarkCount(bookmarkCount),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const BookmarkListPage()),
                ),
              ),
              _EntryTile(
                icon: Symbols.history_rounded,
                iconColor: Colors.purple,
                title: context.l10n.myBrowser_history,
                subtitle: context.l10n.myBrowser_historyDesc,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const WebHistoryPage()),
                ),
              ),
              _EntryTile(
                icon: Symbols.download_rounded,
                iconColor: Colors.teal,
                title: context.l10n.myBrowser_downloads,
                subtitle: context.l10n.myBrowser_downloadsDesc,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const DownloadListPage()),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _openUrl(BuildContext context, String input) {
    final url = BrowserUrl.normalize(
      input,
      template: BrowserSearchEngineService.instance.template,
    );
    if (url.isEmpty) return;
    WebViewPage.open(context, url);
  }
}

/// 地址输入栏
class _AddressBar extends StatefulWidget {
  final ValueChanged<String> onSubmit;

  const _AddressBar({required this.onSubmit});

  @override
  State<_AddressBar> createState() => _AddressBarState();
}

class _AddressBarState extends State<_AddressBar> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return TextField(
      controller: _controller,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.go,
      decoration: InputDecoration(
        hintText: context.l10n.myBrowser_inputUrl,
        prefixIcon: const Icon(Symbols.language_rounded),
        suffixIcon: IconButton(
          icon: const Icon(Symbols.arrow_forward_rounded),
          onPressed: () => _submit(),
        ),
        filled: true,
        fillColor: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.5,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 14,
        ),
      ),
      onSubmitted: (_) => _submit(),
    );
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    widget.onSubmit(text);
  }
}

/// 功能入口行
class _EntryTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _EntryTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: iconColor, size: 20),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Symbols.chevron_right_rounded,
              color: theme.colorScheme.outline.withValues(alpha: 0.4),
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 浏览历史页（二级页面）
// ---------------------------------------------------------------------------

class WebHistoryPage extends ConsumerStatefulWidget {
  const WebHistoryPage({super.key});

  @override
  ConsumerState<WebHistoryPage> createState() => _WebHistoryPageState();
}

class _WebHistoryPageState extends ConsumerState<WebHistoryPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final allHistory = ref.watch(webHistoryProvider);
    final history = allHistory
        .where(
          (item) =>
              item.url.toLowerCase().contains(_query) ||
              item.title.toLowerCase().contains(_query),
        )
        .toList();
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.myBrowser_history),
        actions: [
          if (allHistory.isNotEmpty)
            IconButton(
              icon: const Icon(Symbols.delete_sweep_rounded),
              tooltip: context.l10n.myBrowser_clearHistory,
              onPressed: () => _confirmClear(context, ref),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              decoration: const InputDecoration(
                hintText: '搜索历史标题或网址',
                prefixIcon: Icon(Symbols.search_rounded),
              ),
              onChanged: (value) =>
                  setState(() => _query = value.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: allHistory.isEmpty
                ? mojianEmptyState(
                        context,
                        Symbols.history_rounded,
                        context.l10n.myBrowser_historyEmpty,
                      ) ??
                      Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Symbols.history_rounded,
                              size: 64,
                              color: theme.colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.4),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              context.l10n.myBrowser_historyEmpty,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      )
                : history.isEmpty
                ? Center(
                    child: Text(
                      context.l10n.myBrowser_historySearchEmpty,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : SwipeActionScope(
                    child: ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: history.length,
                      itemBuilder: (context, index) {
                        final item = history[index];
                        return Padding(
                          padding: EdgeInsets.only(
                            bottom: index < history.length - 1 ? 12 : 0,
                          ),
                          child: SwipeActionCell(
                            key: ValueKey(
                              '${item.url}_${item.visitedAt.millisecondsSinceEpoch}',
                            ),
                            trailingActions: [
                              SwipeAction(
                                icon: Symbols.delete_rounded,
                                color: Colors.red,
                                label: S.current.myBrowser_delete,
                                onPressed: () => ref
                                    .read(webHistoryProvider.notifier)
                                    .removeByUrl(item.url),
                              ),
                            ],
                            child: _HistoryCard(
                              item: item,
                              onTap: () => WebViewPage.open(
                                context,
                                item.url,
                                title: item.title,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  void _confirmClear(BuildContext context, WidgetRef ref) {
    showAppDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.current.myBrowser_clearHistory),
        content: Text(S.current.myBrowser_clearHistoryConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(S.current.common_cancel),
          ),
          FilledButton(
            onPressed: () {
              ref.read(webHistoryProvider.notifier).clearAll();
              Navigator.pop(ctx);
            },
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: Text(S.current.myBrowser_clearHistory),
          ),
        ],
      ),
    );
  }
}

/// 历史卡片
class _HistoryCard extends StatelessWidget {
  final WebHistoryItem item;
  final VoidCallback onTap;

  const _HistoryCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final uri = Uri.tryParse(item.url);
    final host = uri?.host ?? '';

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.purple.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Symbols.history_rounded,
                color: Colors.purple,
                size: 24,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title.isNotEmpty ? item.title : item.url,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          host.isNotEmpty ? host : item.url,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        TimeUtils.formatRelativeTime(item.visitedAt),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Icon(
              Symbols.chevron_right_rounded,
              color: theme.colorScheme.outline.withValues(alpha: 0.4),
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}
