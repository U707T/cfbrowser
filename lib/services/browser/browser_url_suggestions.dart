import '../../models/web_history_item.dart';

/// 地址栏补全的排序与去重（审计 🔵1）。
///
/// 顺序：主机名前缀命中 > URL 命中 > 标题命中；同一档内保持历史顺序
/// （历史本身是最近访问优先），按 URL 去重后最多返回 [limit] 条。
List<WebHistoryItem> rankBrowserUrlSuggestions(
  List<WebHistoryItem> history,
  String query, {
  int limit = 6,
}) {
  final value = query.trim().toLowerCase();
  if (value.isEmpty) return const [];

  final seen = <String>{};
  final ranked = <({int rank, int index, WebHistoryItem item})>[];
  for (var index = 0; index < history.length; index++) {
    final item = history[index];
    if (!seen.add(item.url)) continue;
    final url = item.url.toLowerCase();
    final host = _hostOf(item.url).toLowerCase();
    final int rank;
    if (host.startsWith(value)) {
      rank = 0;
    } else if (url.contains(value)) {
      rank = 1;
    } else if (item.title.toLowerCase().contains(value)) {
      rank = 2;
    } else {
      continue;
    }
    ranked.add((rank: rank, index: index, item: item));
  }
  ranked.sort((a, b) {
    if (a.rank != b.rank) return a.rank.compareTo(b.rank);
    return a.index.compareTo(b.index);
  });
  return [for (final entry in ranked.take(limit)) entry.item];
}

String _hostOf(String url) {
  final uri = Uri.tryParse(url);
  return uri != null && uri.host.isNotEmpty ? uri.host : url;
}
