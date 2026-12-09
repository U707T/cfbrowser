import 'package:app_icons/app_icons.dart';
import 'package:flutter/material.dart';

import '../../models/browser_tab.dart';
import '../../services/browser/browser_tabs_service.dart';
import '../../services/browser/browser_privacy.dart';
import '../../services/toast_service.dart';

/// 打开标签页管理面板。
///
/// [onSelect] 在面板关闭后调用，调用方可以安全地 push/pushReplacement。
/// [onClose] 仅在关闭「当前标签」时调用：此时面板先关闭，调用方再决定
/// 切到哪个标签或退出浏览器页。
Future<void> showBrowserTabsSheet(
  BuildContext context, {
  required ValueChanged<BrowserTab> onSelect,
  ValueChanged<BrowserTab>? onClose,
  VoidCallback? onCloseAll,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => _BrowserTabsSheet(
      onSelect: onSelect,
      onClose: onClose,
      onCloseAll: onCloseAll,
    ),
  );
}

class _BrowserTabsSheet extends StatefulWidget {
  const _BrowserTabsSheet({
    required this.onSelect,
    this.onClose,
    this.onCloseAll,
  });

  final ValueChanged<BrowserTab> onSelect;
  final ValueChanged<BrowserTab>? onClose;
  final VoidCallback? onCloseAll;

  @override
  State<_BrowserTabsSheet> createState() => _BrowserTabsSheetState();
}

class _BrowserTabsSheetState extends State<_BrowserTabsSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(BrowserTab tab) {
    if (_query.isEmpty) return true;
    final needle = _query.toLowerCase();
    return tab.displayTitle.toLowerCase().contains(needle) ||
        tab.url.toLowerCase().contains(needle);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final service = BrowserTabsService.instance;

    return SizedBox(
      height: (MediaQuery.sizeOf(context).height * 0.72)
          .clamp(220.0, 620.0)
          .toDouble(),
      child: ValueListenableBuilder<List<BrowserTab>>(
        valueListenable: service.tabs,
        builder: (context, tabs, _) {
          return ValueListenableBuilder<String?>(
            valueListenable: service.activeTabId,
            builder: (context, activeId, _) {
              final filtered = tabs.where(_matches).toList();
              final searching = _query.isNotEmpty;
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 4,
                      children: [
                        Icon(Symbols.tab_rounded, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          '标签页（${tabs.length}）',
                          style: theme.textTheme.titleMedium,
                        ),
                        ValueListenableBuilder<int>(
                          valueListenable: service.recentlyClosedCount,
                          builder: (context, count, _) {
                            if (count == 0) return const SizedBox.shrink();
                            return TextButton.icon(
                              onPressed: () {
                                final reopened = service.reopenLastClosed();
                                Navigator.pop(context);
                                if (reopened != null) widget.onSelect(reopened);
                              },
                              icon: const Icon(
                                Symbols.reopen_window_rounded,
                                size: 18,
                              ),
                              label: Text('恢复（$count）'),
                            );
                          },
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              _createTab(context, isPrivate: false),
                          icon: const Icon(Symbols.add_rounded, size: 18),
                          label: const Text('新建'),
                        ),
                        TextButton.icon(
                          onPressed: () => _createTab(context, isPrivate: true),
                          icon: const Icon(
                            Symbols.visibility_off_rounded,
                            size: 18,
                          ),
                          label: Text(BrowserPrivacy.shortLabel),
                        ),
                      ],
                    ),
                  ),
                  if (tabs.length >= 5)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: TextField(
                        controller: _searchController,
                        onChanged: (value) => setState(() => _query = value),
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '搜索标签标题或网址',
                          prefixIcon: const Icon(Symbols.search_rounded),
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清空',
                                  icon: const Icon(Symbols.close_rounded),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _query = '');
                                  },
                                ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  const Divider(height: 1),
                  Expanded(
                    child: tabs.isEmpty
                        ? _buildEmpty(theme)
                        : filtered.isEmpty
                        ? Center(
                            child: Text(
                              '没有匹配的标签页',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          )
                        : _buildList(service, filtered, activeId, searching),
                  ),
                  if (tabs.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '长按标签可固定或关闭其它；固定标签始终排在最前',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.outline,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              service.closeAll();
                              Navigator.pop(context);
                              widget.onCloseAll?.call();
                            },
                            child: const Text('全部关闭'),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildEmpty(ThemeData theme) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Symbols.tab_rounded,
            size: 48,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 8),
          Text(
            '没有打开的标签页',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList(
    BrowserTabsService service,
    List<BrowserTab> visible,
    String? activeId,
    bool searching,
  ) {
    // 搜索时不允许拖拽：过滤后的索引和真实顺序对不上，拖了会把标签放错位置。
    if (searching) {
      return ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: visible.length,
        itemBuilder: (context, index) =>
            _buildTile(context, service, visible[index], activeId),
      );
    }
    return ReorderableListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: visible.length,
      onReorderItem: service.moveTab,
      buildDefaultDragHandles: false,
      itemBuilder: (context, index) => _buildTile(
        context,
        service,
        visible[index],
        activeId,
        dragIndex: index,
      ),
    );
  }

  Widget _buildTile(
    BuildContext context,
    BrowserTabsService service,
    BrowserTab tab,
    String? activeId, {
    int? dragIndex,
  }) {
    final theme = Theme.of(context);
    final selected = tab.id == activeId;
    return ListTile(
      key: ValueKey(tab.id),
      selected: selected,
      selectedTileColor: theme.colorScheme.primaryContainer.withValues(
        alpha: 0.35,
      ),
      leading: Icon(
        tab.pinned
            ? Symbols.push_pin_rounded
            : tab.isPrivate
            ? Symbols.visibility_off_rounded
            : Symbols.public_rounded,
        color: tab.isPrivate
            ? theme.colorScheme.tertiary
            : tab.pinned
            ? theme.colorScheme.primary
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
      onLongPress: () => _showTabMenu(context, service, tab, selected),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '关闭标签页',
            icon: const Icon(Symbols.close_rounded, size: 20),
            onPressed: () => _closeTab(context, tab, wasActive: selected),
          ),
          // 拖拽只从把手开始：整行都能拖会让列表没法上下滑动。
          if (dragIndex != null)
            ReorderableDragStartListener(
              index: dragIndex,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Icon(
                  Symbols.drag_handle_rounded,
                  size: 20,
                  color: theme.colorScheme.outline,
                ),
              ),
            ),
        ],
      ),
      onTap: () {
        Navigator.pop(context);
        widget.onSelect(tab);
      },
    );
  }

  Future<void> _showTabMenu(
    BuildContext context,
    BrowserTabsService service,
    BrowserTab tab,
    bool isActive,
  ) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Symbols.push_pin_rounded),
              title: Text(tab.pinned ? '取消固定' : '固定标签'),
              subtitle: Text(tab.pinned ? '固定后不会再挡在最前' : '固定在列表最前，关闭其它时保留'),
              onTap: () => Navigator.pop(sheetContext, 'pin'),
            ),
            ListTile(
              leading: const Icon(Symbols.close_rounded),
              title: const Text('关闭其它标签'),
              subtitle: const Text('固定标签会保留'),
              onTap: () => Navigator.pop(sheetContext, 'close_others'),
            ),
            ListTile(
              leading: const Icon(Symbols.reopen_window_rounded),
              title: const Text('重新打开关闭的标签'),
              enabled: service.recentlyClosed.isNotEmpty,
              onTap: () => Navigator.pop(sheetContext, 'reopen'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;

    switch (action) {
      case 'pin':
        service.setPinned(tab.id, !tab.pinned);
        ToastService.showSuccess(tab.pinned ? '已取消固定' : '已固定标签');
      case 'close_others':
        service.closeOthers(tab.id);
        final next = service.byId(tab.id);
        if (!mounted) return;
        Navigator.pop(this.context);
        if (next != null) {
          widget.onSelect(next);
        } else {
          widget.onClose?.call(tab);
        }
      case 'reopen':
        final reopened = service.reopenLastClosed();
        if (!mounted) return;
        Navigator.pop(this.context);
        if (reopened != null) widget.onSelect(reopened);
    }
  }

  void _createTab(BuildContext context, {required bool isPrivate}) {
    final tab = BrowserTabsService.instance.create(isPrivate: isPrivate);
    Navigator.pop(context);
    widget.onSelect(tab);
  }

  void _closeTab(
    BuildContext context,
    BrowserTab tab, {
    required bool wasActive,
  }) {
    BrowserTabsService.instance.close(tab.id);
    if (wasActive) {
      Navigator.pop(context);
      widget.onClose?.call(tab);
    }
  }
}
