import 'package:cfbrowser/pages/chat/chat_search_page.dart';
import 'package:cfbrowser/pages/search_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('搜索页：旧查询结果不得覆盖新查询', () {
    test('新查询代次自增，旧代次不再有效', () {
      final generation = SearchQueryGeneration();

      final first = generation.begin();
      expect(generation.isCurrent(first), isTrue);

      final second = generation.begin();
      expect(second, greaterThan(first));
      expect(generation.isCurrent(first), isFalse);
      expect(generation.isCurrent(second), isTrue);
    });

    test('清空搜索会作废在途请求', () {
      final generation = SearchQueryGeneration();
      final inFlight = generation.begin();

      // 用户清空搜索框：清空流程也开新代次，迟到的结果必须被丢弃
      generation.begin();

      expect(generation.isCurrent(inFlight), isFalse);
    });

    test('新一代提交不影响同代内已提交的结果（翻页/首屏同代判定稳定）', () {
      final generation = SearchQueryGeneration();
      final current = generation.begin();

      expect(generation.isCurrent(current), isTrue);
      expect(generation.isCurrent(current), isTrue);
      expect(generation.isCurrent(current - 1), isFalse);
    });
  });

  group('聊天搜索页：清空与翻页也走代次保护', () {
    test('清空会同步作废旧查询，迟到的旧结果被丢弃', () {
      final generation = ChatSearchQueryGeneration();
      final inFlight = generation.begin();

      // 清空搜索：同步重置标志（_loading 等），旧结果不再被接受
      generation.begin();

      expect(generation.isCurrent(inFlight), isFalse);
    });

    test('翻页沿用的代次在查询变化后失效', () {
      final generation = ChatSearchQueryGeneration();
      final pageGeneration = generation.value;
      expect(generation.isCurrent(pageGeneration), isTrue);

      generation.begin(); // 用户改了关键词，重新搜索

      expect(generation.isCurrent(pageGeneration), isFalse);
    });

    test('新查询代次只接受本代结果', () {
      final generation = ChatSearchQueryGeneration();
      final first = generation.begin();
      final second = generation.begin();

      expect(generation.isCurrent(first), isFalse);
      expect(generation.isCurrent(second), isTrue);
    });
  });
}
