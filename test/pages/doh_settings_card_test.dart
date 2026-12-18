import 'package:cfbrowser/l10n/s.dart';
import 'package:cfbrowser/pages/network_settings_page/widgets/doh_settings_card.dart';
import 'package:cfbrowser/services/network/doh/network_settings_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    await LocaleSettings.setLocale(AppLocale.en);
  });

  tearDownAll(() async {
    await LocaleSettings.setLocale(AppLocale.zh);
  });

  testWidgets('DoH 关闭时仍能进入高级设置，英文窄屏的待命状态不溢出', (tester) async {
    final service = NetworkSettingsService.instance;
    final original = service.notifier.value;
    addTearDown(() => service.notifier.value = original);
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      TranslationProvider(
        child: Builder(
          builder: (context) => MaterialApp(
            locale: TranslationProvider.of(context).flutterLocale,
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocaleUtils.supportedLocales,
            home: const Scaffold(
              body: SingleChildScrollView(child: DohSettingsCard()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('More Settings'), findsOneWidget);

    service.notifier.value = original.copyWith(dohEnabled: true);
    await tester.pump(const Duration(milliseconds: 250));

    expect(tester.takeException(), isNull);
    expect(find.text('Start now'), findsOneWidget);
    expect(find.text('More Settings'), findsOneWidget);
  });
}
