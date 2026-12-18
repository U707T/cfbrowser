import 'package:cfbrowser/l10n/s.dart';
import 'package:cfbrowser/pages/network_settings_page/widgets/doh_server_dialog.dart';
import 'package:cfbrowser/services/network/doh/network_settings_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget localizedApp({required Widget home}) {
    return TranslationProvider(
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocaleUtils.supportedLocales,
        home: home,
      ),
    );
  }

  testWidgets('添加 DoH 服务器：必填、HTTPS、域名、重复与 Bootstrap IP 都在表单内提示', (
    tester,
  ) async {
    DohServer? result;
    await tester.pumpWidget(
      localizedApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDialog<DohServer>(
                  context: context,
                  builder: (_) => const DohServerDialog(
                    existingUrls: ['https://dns.example.com/dns-query'],
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(3));

    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pump();
    expect(find.text('请填写此项'), findsNWidgets(2));
    expect(result, isNull);

    await tester.enterText(fields.at(0), '自建 DNS');
    await tester.enterText(fields.at(1), 'http://dns.example.com/dns-query');
    await tester.pump();
    expect(find.text('地址必须以 https:// 开头'), findsOneWidget);

    await tester.enterText(
      fields.at(1),
      'https://DNS.EXAMPLE.COM:443/dns-query/',
    );
    await tester.pump();
    expect(find.text('该 DoH 地址已在列表中'), findsOneWidget);

    await tester.enterText(fields.at(1), 'https://dns.other.example/dns-query');
    await tester.enterText(fields.at(2), '1.1.1.1, not-an-ip');
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pump();
    expect(find.text('Bootstrap IP 格式不正确：not-an-ip'), findsOneWidget);
    expect(result, isNull);

    await tester.enterText(fields.at(2), '1.1.1.1, 2606:4700:4700::1111');
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.name, '自建 DNS');
    expect(result!.url, 'https://dns.other.example/dns-query');
    expect(result!.bootstrapIps, ['1.1.1.1', '2606:4700:4700::1111']);
    expect(result!.isCustom, isTrue);
  });

  testWidgets('服务端 IP：非法输入原地拦截，合法 IPv6 可保存，清除返回空串', (tester) async {
    String? result = 'untouched';
    await tester.pumpWidget(
      localizedApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDialog<String>(
                  context: context,
                  builder: (_) => const DohServerIpDialog(currentIp: '1.1.1.1'),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    final field = find.byType(TextFormField);
    await tester.enterText(field, 'dns.example.com');
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pump();
    expect(find.text('请输入有效的 IPv4 或 IPv6 地址'), findsOneWidget);
    expect(result, 'untouched');

    await tester.enterText(field, '2606:4700:4700::1111');
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pumpAndSettle();
    expect(result, '2606:4700:4700::1111');

    result = 'untouched';
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '清除'));
    await tester.pumpAndSettle();
    expect(result, '');
  });
}
