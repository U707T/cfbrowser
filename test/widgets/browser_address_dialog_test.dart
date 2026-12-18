import 'package:cfbrowser/l10n/s.dart';
import 'package:cfbrowser/models/web_history_item.dart';
import 'package:cfbrowser/widgets/browser/browser_address_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('网页内地址输入支持历史候选并提交候选或手输内容', (tester) async {
    String? submitted;
    final history = [
      WebHistoryItem(
        url: 'https://github.com/example/repo',
        title: 'GitHub Repo',
        visitedAt: DateTime(2026, 12, 18),
      ),
      WebHistoryItem(
        url: 'https://docs.example.com/guide',
        title: 'Example Docs',
        visitedAt: DateTime(2026, 12, 17),
      ),
    ];
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocaleUtils.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => BrowserAddressDialog(
                    initialUrl: 'https://example.com',
                    history: history,
                    onSubmit: (value) => submitted = value,
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('输入或编辑网址'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'github');
    await tester.pump();
    expect(find.text('GitHub Repo'), findsOneWidget);
    expect(find.text('Example Docs'), findsNothing);

    await tester.tap(find.text('GitHub Repo'));
    await tester.pumpAndSettle();
    expect(submitted, 'https://github.com/example/repo');

    submitted = null;
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'example.org/path');
    await tester.tap(find.widgetWithText(FilledButton, '前往'));
    await tester.pumpAndSettle();
    expect(submitted, 'example.org/path');
  });
}
