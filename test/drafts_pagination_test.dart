import 'package:cfbrowser/models/draft.dart';
import 'package:cfbrowser/pages/drafts_page.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _draftJson(int index) => {'draft_key': 'topic_$index'};

void main() {
  group('草稿分页：服务端不给 has_more 也要继续翻', () {
    test('缺 has_more 时按本页是否拉满判断还有下一页', () {
      // Discourse 实测 /drafts.json 未必下发 has_more：解析后是 false
      final fullPage = DraftListResponse.fromJson({
        'drafts': List.generate(kDraftsPageSize, _draftJson),
      });
      expect(fullPage.drafts, hasLength(kDraftsPageSize));
      expect(fullPage.hasMore, isFalse);
      // 只看 has_more 会让分页整段空转，这里必须继续翻
      expect(draftsHasMore(fullPage), isTrue);

      // 没拉满一页 = 到底了
      final shortPage = DraftListResponse.fromJson({
        'drafts': List.generate(kDraftsPageSize - 1, _draftJson),
      });
      expect(draftsHasMore(shortPage), isFalse);

      // 空页（多翻一次时最常见）一定停
      final emptyPage = DraftListResponse.fromJson({'drafts': const []});
      expect(draftsHasMore(emptyPage), isFalse);
    });

    test('服务端明确给了 has_more: true 时即使没拉满也继续翻', () {
      final response = DraftListResponse.fromJson({
        'drafts': [_draftJson(1)],
        'has_more': true,
      });
      expect(response.hasMore, isTrue);
      expect(draftsHasMore(response), isTrue);
    });

    test('页大小与 getDrafts 的 limit 默认值一致', () {
      // 写死成别的数字就会和请求的 limit 对不上，判断「拉满一页」失效
      expect(kDraftsPageSize, 20);
    });
  });
}
