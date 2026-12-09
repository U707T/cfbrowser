import 'package:ai_model_manager/ai_model_manager.dart';

import '../ai_translation_service.dart';

/// 网页正文的 AI 处理（翻译 / 总结）。
///
/// 复用论坛已有的 [AiChatService] 与模型/API Key 配置：用户只要在
/// 「AI 模型」里配过供应商，网页翻译与总结就直接可用，不额外接第三方服务。
/// 差旅上只比帖子翻译多一层「网页正文」的提示词与截断策略。
class WebPageAiService {
  WebPageAiService(this._chatService);

  final AiChatService _chatService;

  /// 单页送翻/送总结的字符上限。网页正文普遍比帖子长，仍要防上下文爆炸
  /// 与用户自己的 token 消耗；超限截在段落边界，并在 UI 里注明只处理了开头。
  static const int maxPageChars = 24000;

  /// 网页正文提取脚本：只取可见文本，顺带丢掉脚本/样式/导航噪声。
  static const String extractPageTextScript = r'''
(function () {
  try {
    var root = document.body || document.documentElement;
    if (!root) return '';
    var clone = root.cloneNode(true);
    var drop = clone.querySelectorAll(
      'script,style,noscript,template,svg,canvas,iframe,header,footer,nav,form'
    );
    for (var i = 0; i < drop.length; i++) {
      if (drop[i].parentNode) drop[i].parentNode.removeChild(drop[i]);
    }
    var text = clone.innerText || clone.textContent || '';
    return String(text);
  } catch (e) {
    return '';
  }
})();
''';

  /// 清洗网页正文：统一换行、压掉连续空白与多余空行。
  static String normalizePageText(String raw) {
    return raw
        .replaceAll(RegExp(r'\r\n?'), '\n')
        .replaceAll(RegExp(r'[\u00a0\u200b]'), ' ')
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r' *\n *'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  /// 超过 [maxPageChars] 时截断，尽量截在换行处。
  static ({String text, bool truncated}) clampPageText(String text) {
    if (text.length <= maxPageChars) return (text: text, truncated: false);
    var cut = text.lastIndexOf('\n', maxPageChars);
    if (cut < maxPageChars ~/ 2) cut = maxPageChars;
    return (text: text.substring(0, cut).trimRight(), truncated: true);
  }

  static String translateSystemPrompt(String targetLanguage, String pageTitle) {
    return '''
你是一名专业网页翻译。把用户发来的网页正文完整翻译成目标语言：$targetLanguage。

网页标题：${pageTitle.isEmpty ? '（未获取）' : pageTitle}

要求：
1. 只输出译文本身，不要前言、解释或“以下是翻译”。
2. 保留原有段落与列表结构，不要把多段合成一段。
3. 代码块、命令、URL、邮箱、@用户名、软件名/型号保持原样。
4. 导航、页脚等重复内容如果原样出现在正文里，可以按原位置翻译，不要合并。
5. 如果原文已经是目标语言，原样输出并在末尾另起一行注明「（原文即目标语言）」。
''';
  }

  static String summarizeSystemPrompt(String pageTitle, String pageUrl) {
    return '''
你是一名网页内容摘要助手。请阅读用户发来的网页正文，用中文给出结构化总结。

网页标题：${pageTitle.isEmpty ? '（未获取）' : pageTitle}
网页地址：$pageUrl

输出格式（严格照此，不要增加其它小节）：
**一句话结论**：用一句话说明这个页面讲了什么。

**要点**
- 3~6 条要点，每条一行，按重要性排序。

**适合谁看**
- 一句话说明目标读者，以及阅读前需要的前置知识。

要求：
1. 只依据正文，不臆测正文没有的信息；正文明显不完整时在末尾注明。
2. 数字、版本号、结论性数据要保留。
3. 不要复述原文大段句子，用自己的话概括。
''';
  }

  /// 流式翻译网页正文，每个事件是一段增量文本。
  Stream<String> translateStream({
    required AiProvider provider,
    required AiModel model,
    required String apiKey,
    required String text,
    required String targetLanguage,
    required String pageTitle,
  }) {
    return _stream(
      provider: provider,
      model: model,
      apiKey: apiKey,
      systemPrompt: translateSystemPrompt(targetLanguage, pageTitle),
      text: text,
    );
  }

  /// 流式总结网页正文。
  Stream<String> summarizeStream({
    required AiProvider provider,
    required AiModel model,
    required String apiKey,
    required String text,
    required String pageTitle,
    required String pageUrl,
  }) {
    return _stream(
      provider: provider,
      model: model,
      apiKey: apiKey,
      systemPrompt: summarizeSystemPrompt(pageTitle, pageUrl),
      text: text,
    );
  }

  Stream<String> _stream({
    required AiProvider provider,
    required AiModel model,
    required String apiKey,
    required String systemPrompt,
    required String text,
  }) async* {
    final stream = _chatService.sendChatStream(
      provider: provider,
      model: model.id,
      apiKey: apiKey,
      systemPrompt: systemPrompt,
      messages: [
        AiChatMessage(
          id: 'web-page-ai-request',
          role: ChatRole.user,
          content: text,
          createdAt: DateTime.now(),
        ),
      ],
      thinkingConfig: const ThinkingConfig(),
    );
    await for (final chunk in stream) {
      if (chunk is TextDelta) yield chunk.text;
    }
  }
}

/// 与 [AiTranslationService.maxTranslateChars] 同源的截断提示文案。
String webPageAiTruncatedHint(int totalChars) =>
    '正文较长，本次只处理了前约 $totalChars 个字符；如需完整内容请分段处理。';
