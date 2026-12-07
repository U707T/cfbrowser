import 'package:cfbrowser/services/browser/browser_tabs_service.dart';
import 'package:cfbrowser/widgets/browser/browser_tabs_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('首页标签面板可以打开当前标签，窄屏操作栏不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final service = BrowserTabsService.instance..resetForTest();
    addTearDown(service.resetForTest);
    await service.initialize(await SharedPreferences.getInstance());
    final closed = service.create(url: 'https://closed.example.com');
    service.close(closed.id);
    final active = service.create(url: 'https://example.com', title: '当前页面');
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showBrowserTabsSheet(
                context,
                onSelect: (tab) => selected = tab.id,
              ),
              child: const Text('标签'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('标签'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('当前页面'));
    await tester.pumpAndSettle();
    expect(selected, active.id);
  });
}
