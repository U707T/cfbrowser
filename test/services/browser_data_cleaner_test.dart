import 'package:cfbrowser/services/browser/browser_data_cleaner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('三类数据各自调用对应清理入口', () async {
    final calls = <String>[];
    final cleaner = BrowserDataCleaner(
      clearCache: () async => calls.add('cache'),
      clearCookies: () async => calls.add('cookies'),
      clearSiteStorage: () async => calls.add('storage'),
    );

    expect(await cleaner.clearCache(), BrowserDataClearResult.cleared);
    expect(await cleaner.clearCookies(), BrowserDataClearResult.cleared);
    expect(await cleaner.clearSiteStorage(), BrowserDataClearResult.cleared);
    expect(calls, ['cache', 'cookies', 'storage']);
  });

  test('平台未实现时返回 unsupported，不当作失败', () async {
    final cleaner = BrowserDataCleaner(
      clearSiteStorage: () async =>
          throw UnimplementedError('deleteAllData is not implemented'),
    );

    expect(
      await cleaner.clearSiteStorage(),
      BrowserDataClearResult.unsupported,
    );
  });

  test('其它异常继续上抛，交给调用方提示', () async {
    final cleaner = BrowserDataCleaner(
      clearCache: () async => throw StateError('磁盘只读'),
    );

    expect(cleaner.clearCache, throwsA(isA<StateError>()));
  });
}
