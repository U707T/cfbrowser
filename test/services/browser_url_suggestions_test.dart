import 'package:cfbrowser/models/web_history_item.dart';
import 'package:cfbrowser/services/browser/browser_url_suggestions.dart';
import 'package:flutter_test/flutter_test.dart';

WebHistoryItem _item(String url, {String title = ''}) => WebHistoryItem(
  url: url,
  title: title,
  visitedAt: DateTime(2026, 12, 1),
);

void main() {
  group('地址栏补全排序（🔵1）', () {
    test('主机名前缀命中优先于 URL/标题包含命中', () {
      final history = [
        _item('https://www.digitalocean.com/community/tutorials/git'),
        _item('https://github.com/explore', title: 'GitHub'),
        _item('https://example.com/git-guide', title: 'git 入门'),
      ];

      final result = rankBrowserUrlSuggestions(history, 'git');

      expect(result.first.url, 'https://github.com/explore');
      // 主机前缀 > URL 包含 > 标题包含
      expect(
        result.map((item) => item.url).toList(),
        [
          'https://github.com/explore',
          'https://www.digitalocean.com/community/tutorials/git',
          'https://example.com/git-guide',
        ],
      );
    });

    test('同一档内保持历史顺序（最近访问优先）', () {
      final history = [
        _item('https://a.example.com/x'),
        _item('https://b.example.com/y'),
      ];
      final result = rankBrowserUrlSuggestions(history, 'example');
      expect(result.map((item) => item.url), [
        'https://a.example.com/x',
        'https://b.example.com/y',
      ]);
    });

    test('按 URL 去重，最多 6 条', () {
      final history = [
        for (var i = 0; i < 10; i++) _item('https://site$i.example.com/'),
        _item('https://site0.example.com/'),
      ];
      final result = rankBrowserUrlSuggestions(history, 'example');
      expect(result, hasLength(6));
      expect(
        result.map((item) => item.url).toSet(),
        hasLength(result.length),
      );
    });

    test('空查询返回空（2 字符门槛由页面控制）', () {
      final history = [_item('https://github.com', title: 'GitHub')];
      expect(rankBrowserUrlSuggestions(history, ''), isEmpty);
      expect(rankBrowserUrlSuggestions(history, '   '), isEmpty);
    });

    test('标题命中也能被找到', () {
      final history = [_item('https://linux.do/t/1', title: 'Flutter 学习笔记')];
      final result = rankBrowserUrlSuggestions(history, 'flutter');
      expect(result.single.title, 'Flutter 学习笔记');
    });
  });
}
