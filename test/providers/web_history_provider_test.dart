import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cfbrowser/providers/web_history_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('整表 JSON 损坏：先把原始串备份，再当空表（🔵2）', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const corrupt = '[{"url": "https://linux.do"';
    await prefs.setString('web_history_items', corrupt);

    final notifier = WebHistoryNotifier(prefs);
    await Future<void>.delayed(Duration.zero);

    expect(notifier.state, isEmpty);
    final backupKey = prefs
        .getKeys()
        .where((key) => key.startsWith('web_history_items_corrupt_'))
        .single;
    expect(prefs.getString(backupKey), corrupt);
  });

  test('正常历史照常加载', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'web_history_items',
      '[{"url":"https://linux.do/t/1","title":"话题","visitedAt":"2026-12-01T08:00:00.000"}]',
    );

    final notifier = WebHistoryNotifier(prefs);
    expect(notifier.state.single.url, 'https://linux.do/t/1');
    expect(notifier.state.single.title, '话题');
  });
}
