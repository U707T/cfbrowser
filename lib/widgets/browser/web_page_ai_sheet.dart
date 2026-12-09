import 'dart:async';

import 'package:ai_model_manager/ai_model_manager.dart';
import 'package:app_icons/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/s.dart';
import '../../providers/ai_translation_provider.dart';
import '../../services/browser/web_page_ai_service.dart';
import '../../services/toast_service.dart';
import '../../utils/dialog_utils.dart';
import '../common/app_bottom_sheet.dart';

/// 网页 AI 面板的两种用途。
enum WebPageAiMode { translate, summarize }

/// 打开「网页翻译 / 网页总结」面板。
///
/// 只接收已提取好的正文，避免把 HTML 塞进弹层再解析一次；模型与目标语言
/// 直接复用帖子翻译的设置。
Future<void> showWebPageAiSheet(
  BuildContext context, {
  required WebPageAiMode mode,
  required String pageUrl,
  required String pageTitle,
  required String pageText,
}) {
  return showAppBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => AppSheetScaffold(
      maxHeightFactor: 0.88,
      child: _WebPageAiSheetBody(
        mode: mode,
        pageUrl: pageUrl,
        pageTitle: pageTitle,
        pageText: pageText,
      ),
    ),
  );
}

class _WebPageAiSheetBody extends ConsumerStatefulWidget {
  const _WebPageAiSheetBody({
    required this.mode,
    required this.pageUrl,
    required this.pageTitle,
    required this.pageText,
  });

  final WebPageAiMode mode;
  final String pageUrl;
  final String pageTitle;
  final String pageText;

  @override
  ConsumerState<_WebPageAiSheetBody> createState() =>
      _WebPageAiSheetBodyState();
}

class _WebPageAiSheetBodyState extends ConsumerState<_WebPageAiSheetBody> {
  final StringBuffer _result = StringBuffer();
  StreamSubscription<String>? _subscription;
  Timer? _flushTimer;
  bool _dirty = false;
  bool _firstDeltaShown = false;
  bool _streaming = false;
  bool _truncated = false;
  String? _error;

  /// 高频 token 合并为约 12 FPS 的 UI 更新。
  static const _flushInterval = Duration(milliseconds: 80);

  bool get _isTranslate => widget.mode == WebPageAiMode.translate;

  String get _title => _isTranslate ? '网页翻译' : '网页总结';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    _subscription?.cancel();
    super.dispose();
  }

  void _markDirty() {
    if (!_firstDeltaShown) {
      _firstDeltaShown = true;
      _dirty = false;
      setState(() {});
      return;
    }
    _dirty = true;
    _flushTimer ??= Timer(_flushInterval, () {
      _flushTimer = null;
      if (!mounted || !_dirty) return;
      _dirty = false;
      setState(() {});
    });
  }

  Future<void> _start() async {
    if (!mounted) return;
    await _subscription?.cancel();
    setState(() {
      _result.clear();
      _error = null;
      _firstDeltaShown = false;
      _truncated = false;
      _streaming = true;
    });

    final selected = ref.read(aiTranslationSelectedModelProvider);
    if (selected == null) {
      setState(() {
        _streaming = false;
        _error = S.current.ai_translationNoModel;
      });
      return;
    }
    final apiKey = await AiProviderListNotifier.getApiKey(selected.provider.id);
    if (!mounted) return;
    if (apiKey == null || apiKey.trim().isEmpty) {
      setState(() {
        _streaming = false;
        _error = S.current.ai_translationNoApiKey;
      });
      return;
    }

    final normalized = WebPageAiService.normalizePageText(widget.pageText);
    if (normalized.isEmpty) {
      setState(() {
        _streaming = false;
        _error = '没有取到网页正文，可能这个页面需要登录或还没加载完';
      });
      return;
    }
    final clamped = WebPageAiService.clampPageText(normalized);
    if (clamped.truncated) {
      setState(() => _truncated = true);
    }

    final service = ref.read(webPageAiServiceProvider);
    final target = ref.read(aiTranslationTargetLanguageProvider);
    final stream = _isTranslate
        ? service.translateStream(
            provider: selected.provider,
            model: selected.model,
            apiKey: apiKey.trim(),
            text: clamped.text,
            targetLanguage: aiTranslationLanguageLabel(target),
            pageTitle: widget.pageTitle,
          )
        : service.summarizeStream(
            provider: selected.provider,
            model: selected.model,
            apiKey: apiKey.trim(),
            text: clamped.text,
            pageTitle: widget.pageTitle,
            pageUrl: widget.pageUrl,
          );

    _subscription = stream.listen(
      (delta) {
        if (!mounted) return;
        _result.write(delta);
        _markDirty();
      },
      onError: (Object error) {
        if (!mounted) return;
        _flushTimer?.cancel();
        _flushTimer = null;
        _dirty = false;
        setState(() {
          _streaming = false;
          _error = _isTranslate
              ? S.current.ai_translationFailed
              : '网页总结失败，请稍后重试';
        });
        debugPrint('[WebPageAi] 处理失败: $error');
      },
      onDone: () {
        if (!mounted) return;
        _flushTimer?.cancel();
        _flushTimer = null;
        _dirty = false;
        setState(() {
          _streaming = false;
          // 流正常结束却没有正文：推理模型预算耗尽、内容策略拦截或空 SSE。
          if (_result.isEmpty) {
            _error = _isTranslate
                ? S.current.ai_translationFailed
                : '网页总结没有返回内容，请重试';
          }
        });
      },
    );
  }

  void _stop() {
    _subscription?.cancel();
    _subscription = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _dirty = false;
    setState(() {
      _streaming = false;
      if (_result.isEmpty) {
        _error = _isTranslate ? S.current.ai_translationStopped : '已停止生成';
      }
    });
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _result.toString()));
    if (mounted) ToastService.showSuccess(S.current.common_copiedToClipboard);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final target = ref.watch(aiTranslationTargetLanguageProvider);
    final selected = ref.watch(aiTranslationSelectedModelProvider);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              _isTranslate
                  ? Symbols.translate_rounded
                  : Symbols.summarize_rounded,
              size: 20,
            ),
            const SizedBox(width: 8),
            Text(_title, style: theme.textTheme.titleMedium),
            const SizedBox(width: 8),
            if (selected != null)
              Expanded(
                child: Text(
                  selected.model.id,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              const Spacer(),
            if (_streaming)
              TextButton(onPressed: _stop, child: const Text('停止'))
            else ...[
              IconButton(
                tooltip: '重新生成',
                onPressed: _start,
                icon: const Icon(Symbols.refresh_rounded),
              ),
              IconButton(
                tooltip: '复制结果',
                onPressed: _result.isEmpty ? null : _copy,
                icon: const Icon(Symbols.content_copy_rounded),
              ),
            ],
          ],
        ),
        if (_isTranslate)
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '目标语言：${aiTranslationLanguageLabel(target)}（可在 AI 设置里修改）',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        if (_truncated) ...[
          const SizedBox(height: 6),
          Text(
            webPageAiTruncatedHint(WebPageAiService.maxPageChars),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.tertiary,
            ),
          ),
        ],
        const SizedBox(height: 8),
        const Divider(height: 1),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: _buildResult(theme),
          ),
        ),
      ],
    );
  }

  Widget _buildResult(ThemeData theme) {
    if (_error != null && _result.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _start,
            icon: const Icon(Symbols.refresh_rounded, size: 18),
            label: const Text('重试'),
          ),
        ],
      );
    }
    if (_result.isEmpty) {
      return Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Text(
            _isTranslate ? '正在翻译网页正文…' : '正在总结网页正文…',
            style: theme.textTheme.bodyMedium,
          ),
        ],
      );
    }
    return SelectableText(
      _result.toString(),
      style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
    );
  }
}
