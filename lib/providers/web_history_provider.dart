import 'dart:convert';

// ignore: depend_on_referenced_packages
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/browser/browser_storage_recovery.dart';
import '../models/web_history_item.dart';
import '../services/browser/browser_url.dart';
import 'theme_provider.dart'; // sharedPreferencesProvider

/// 浏览历史最大条数
const int maxWebHistoryItems = 200;

/// 内置浏览器浏览历史状态管理
class WebHistoryNotifier extends StateNotifier<List<WebHistoryItem>> {
  static const String _storageKey = 'web_history_items';

  final SharedPreferences _prefs;
  final _writer = BrowserStorageWriter();

  WebHistoryNotifier(this._prefs) : super(_load(_prefs));

  static List<WebHistoryItem> _load(SharedPreferences prefs) {
    final jsonStr = readBrowserStorage(prefs, _storageKey);
    if (jsonStr == null) return [];
    try {
      final list = jsonDecode(jsonStr) as List;
      final result = <WebHistoryItem>[];
      final seen = <String>{};
      var damaged = false;
      for (final row in list) {
        try {
          final item = WebHistoryItem.fromJson(row as Map<String, dynamic>);
          if (BrowserUrl.isWebUrl(item.url) && seen.add(item.url))
            result.add(item);
        } catch (_) {
          damaged = true;
        }
      }
      if (damaged) _preserveCorruptJson(prefs, jsonStr);
      return result.take(maxWebHistoryItems).toList();
    } catch (_) {
      // 整表 JSON 坏掉：先把原串另存一份再当空表，否则下一次 _save() 会用空表
      // 覆盖原始数据，浏览历史就永久丢了（🔵2）。
      _preserveCorruptJson(prefs, jsonStr);
      return [];
    }
  }

  /// 每张表保留一份损坏原文，避免无限增加备份。
  static void _preserveCorruptJson(SharedPreferences prefs, String raw) {
    preserveBrowserStorage(prefs, _storageKey, raw);
  }

  /// 记录一条浏览历史
  /// 同 URL 去重：更新标题和时间，移到头部
  void record(String url, String title) {
    if (url.isEmpty) return;
    // 过滤掉 about:blank 等无意义页面
    if (!BrowserUrl.isWebUrl(url)) return;

    final now = DateTime.now();
    final list = state.where((e) => e.url != url).toList();
    list.insert(0, WebHistoryItem(url: url, title: title, visitedAt: now));
    // 超出上限则截断
    if (list.length > maxWebHistoryItems) {
      state = list.sublist(0, maxWebHistoryItems);
    } else {
      state = list;
    }
    _save();
  }

  /// 删除单条历史
  void removeByUrl(String url) {
    state = state.where((e) => e.url != url).toList();
    _save();
  }

  /// 清空全部历史
  void clearAll() {
    state = [];
    _save();
  }

  void _save() {
    final jsonStr = jsonEncode(state.map((e) => e.toJson()).toList());
    _writer.enqueue(() => _prefs.setString(_storageKey, jsonStr));
  }
}

final webHistoryProvider =
    StateNotifierProvider<WebHistoryNotifier, List<WebHistoryItem>>((ref) {
      final prefs = ref.watch(sharedPreferencesProvider);
      return WebHistoryNotifier(prefs);
    });
