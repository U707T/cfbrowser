import 'package:cfbrowser/services/browser/web_page_ai_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('网页正文处理', () {
    test('清洗空白、去掉零宽字符并折叠多余空行', () {
      final raw =
          '  标题\r\n\r\n\r\n第一段\u00a0内容\t \n 第二段 \u200b结束 \n';

      expect(
        WebPageAiService.normalizePageText(raw),
        '标题\n\n第一段 内容\n第二段 结束',
      );
    });

    test('超长正文截断到段落边界并标记', () {
      final long = List.generate(4000, (i) => '第 $i 段正文').join('\n');
      final clamped = WebPageAiService.clampPageText(long);

      expect(clamped.truncated, isTrue);
      expect(
        clamped.text.length,
        lessThanOrEqualTo(WebPageAiService.maxPageChars),
      );
      // 不要劈开最后一行：截断点应落在换行处
      expect(clamped.text.endsWith('正文'), isTrue);
    });

    test('未超限时不截断', () {
      const text = '短正文';
      final clamped = WebPageAiService.clampPageText(text);

      expect(clamped.truncated, isFalse);
      expect(clamped.text, text);
    });
  });

  group('提示词', () {
    test('翻译提示词包含目标语言与网页标题', () {
      final prompt = WebPageAiService.translateSystemPrompt('简体中文', '示例页');

      expect(prompt, contains('简体中文'));
      expect(prompt, contains('示例页'));
      expect(prompt, contains('只输出译文本身'));
    });

    test('标题为空时用占位符而不是空字符串', () {
      final prompt = WebPageAiService.translateSystemPrompt('English', '');

      expect(prompt, contains('（未获取）'));
    });

    test('总结提示词要求结构化输出并带上页面地址', () {
      final prompt = WebPageAiService.summarizeSystemPrompt(
        '示例页',
        'https://example.com/a',
      );

      expect(prompt, contains('一句话结论'));
      expect(prompt, contains('要点'));
      expect(prompt, contains('https://example.com/a'));
      expect(prompt, contains('不臆测正文没有的信息'));
    });
  });
}
