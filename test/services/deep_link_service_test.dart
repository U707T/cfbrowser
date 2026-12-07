import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cfbrowser/services/deep_link_service.dart';
import 'package:cfbrowser/pages/webview_page.dart';

class _RecordingNavigatorObserver extends NavigatorObserver {
  final pushedRoutes = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushedRoutes.add(route);
    super.didPush(route, previousRoute);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DeepLinkService service;
  var forumPreparations = 0;

  setUp(() {
    forumPreparations = 0;
    service = DeepLinkService.forTesting(
      prepareForumNetwork: () async {
        forumPreparations++;
      },
    );
  });

  tearDown(() {
    service.dispose();
  });

  test('canHandleUri 只接受受支持的 scheme 和 host', () {
    expect(service.canHandleUri(Uri.parse('https://linux.do/t/123')), isTrue);
    expect(
      service.canHandleUri(Uri.parse('https://www.linux.do/t/123')),
      isTrue,
    );
    expect(
      service.canHandleUri(Uri.parse('https://meta.linux.do/latest')),
      isTrue,
    );
    expect(service.canHandleUri(Uri.parse('fluxdo://topic/123')), isTrue);
    expect(
      service.canHandleUri(Uri.parse('discourse://auth_redirect?payload=x')),
      isTrue,
    );
    expect(
      service.canHandleUri(Uri.parse('https://example.com/t/123')),
      isTrue,
    );
    expect(service.canHandleUri(Uri.parse('ftp://linux.do/t/123')), isFalse);
  });

  test('linkFromLaunchArgs 从 Linux 冷启动参数里取第一个可处理的链接', () {
    expect(DeepLinkService.linkFromLaunchArgs(const []), isNull);
    expect(
      DeepLinkService.linkFromLaunchArgs(const [
        '--verbose',
        'https://example.com/t/1',
        'discourse://auth_redirect?payload=abc',
        'fluxdo://topic/2',
      ]),
      Uri.parse('https://example.com/t/1'),
    );
    expect(
      DeepLinkService.linkFromLaunchArgs(const ['fluxdo://topic/2']),
      Uri.parse('fluxdo://topic/2'),
    );
    // 其他 discourse:// 链接不接管
    expect(
      DeepLinkService.linkFromLaunchArgs(const ['discourse://other']),
      isNull,
    );
  });

  testWidgets('第三方话题路径打开普通网页，不误入论坛详情', (tester) async {
    BuildContext? capturedContext;
    final observer = _RecordingNavigatorObserver();

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final context = capturedContext!;
    service.updateContext(context);
    service.handleUri(Uri.parse('https://example.com/t/123'));
    final route = observer.pushedRoutes.last as MaterialPageRoute;
    final page = route.builder(context);
    expect(page, isA<WebViewPage>());
    expect((page as WebViewPage).url, 'https://example.com/t/123');
    expect(forumPreparations, 0);
    Navigator.of(context).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('handleUri 支持 fluxdo 话题链接', (tester) async {
    BuildContext? capturedContext;
    final observer = _RecordingNavigatorObserver();

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final context = capturedContext!;
    observer.pushedRoutes.clear();
    service.updateContext(context);
    service.handleUri(Uri.parse('fluxdo://topic/123/5'));

    expect(observer.pushedRoutes, hasLength(1));
    expect(forumPreparations, 1);
    expect(Navigator.of(context).canPop(), isTrue);

    Navigator.of(context).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('handleUri 支持 fluxdo 用户链接', (tester) async {
    BuildContext? capturedContext;
    final observer = _RecordingNavigatorObserver();

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final context = capturedContext!;
    observer.pushedRoutes.clear();
    service.updateContext(context);
    service.handleUri(Uri.parse('fluxdo://user/alice'));

    expect(observer.pushedRoutes, hasLength(1));
    expect(forumPreparations, 1);
    expect(Navigator.of(context).canPop(), isTrue);

    Navigator.of(context).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('handleUri 对 fluxdo scheme 大小写不敏感', (tester) async {
    BuildContext? capturedContext;
    final observer = _RecordingNavigatorObserver();

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final context = capturedContext!;
    observer.pushedRoutes.clear();
    service.updateContext(context);
    service.handleUri(Uri.parse('fluxdo://Topic/123'));

    expect(observer.pushedRoutes, hasLength(1));
    expect(forumPreparations, 1);
    expect(Navigator.of(context).canPop(), isTrue);

    Navigator.of(context).pop();
    await tester.pumpAndSettle();
  });
}
