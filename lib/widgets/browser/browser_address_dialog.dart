import 'package:flutter/material.dart';
import 'package:app_icons/app_icons.dart';

import '../../l10n/s.dart';
import '../../models/web_history_item.dart';
import '../../services/browser/browser_url_suggestions.dart';

/// 网页内地址栏的编辑对话框。
///
/// 首页地址栏有本地历史补全，网页里以前只有一个光秃秃的输入框；这里复用
/// 同一套排序，敲字时直接列出历史候选，避免「首页能补全、进网页后不能」。
class BrowserAddressDialog extends StatefulWidget {
  const BrowserAddressDialog({
    super.key,
    required this.initialUrl,
    required this.history,
    required this.onSubmit,
  });

  final String initialUrl;
  final List<WebHistoryItem> history;
  final ValueChanged<String> onSubmit;

  @override
  State<BrowserAddressDialog> createState() => _BrowserAddressDialogState();
}

class _BrowserAddressDialogState extends State<BrowserAddressDialog> {
  late final TextEditingController _controller;
  List<WebHistoryItem> _suggestions = const [];

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialUrl);
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initialUrl.length,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    final next = rankBrowserUrlSuggestions(widget.history, value);
    setState(() => _suggestions = next);
  }

  void _submit([String? value]) {
    final raw = value ?? _controller.text;
    Navigator.of(context).pop();
    widget.onSubmit(raw);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(l10n.webview_inputUrl),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.go,
              decoration: InputDecoration(
                hintText: '输入网址或搜索词',
                suffixIcon: IconButton(
                  tooltip: l10n.common_clear,
                  icon: const Icon(Symbols.clear_rounded, size: 18),
                  onPressed: () {
                    _controller.clear();
                    setState(() => _suggestions = const []);
                  },
                ),
              ),
              onChanged: _onChanged,
              onSubmitted: _submit,
            ),
            if (_suggestions.isNotEmpty) ...[
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 230),
                child: Material(
                  color: theme.colorScheme.surfaceContainerLow,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.35,
                      ),
                    ),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: _suggestions.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final item = _suggestions[index];
                      return ListTile(
                        dense: true,
                        leading: const Icon(Symbols.history_rounded, size: 18),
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
                        onTap: () => _submit(item.url),
                      );
                    },
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.common_cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.webview_go)),
      ],
    );
  }
}
