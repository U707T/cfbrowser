/// 回归：浏览器页在下层时，系统返回手势必须交给上层路由，不能顺手把下层
/// 网页也后退掉。
///
/// 背景：`BrowserPredictiveBack` 挂在 `WidgetsBinding` 上，从 `initState`
/// 活到 `dispose`，本页被压到下层时仍在导航栈里。1.3.1 的 `_canSwipeBack`
/// 只判「有没有历史」，于是上层弹出和下层的网页后退会同时发生。
library;

import 'package:cfbrowser/services/browser/browser_predictive_back.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _gestureMap(double progress) => <String, Object?>{
  'touchOffset': <Object?>[0.0, 400.0],
  'progress': progress,
  'swipeEdge': 0,
};

Future<void> _sendBackGesture(String method, [Object? args]) async {
  final data = const StandardMethodCodec().encodeMethodCall(
    MethodCall(method, args),
  );
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage('flutter/backgesture', data, (_) {});
}

/// 走完一次完整的预测返回手势：start → update → commit。
Future<void> _swipeBack(WidgetTester tester) async {
  await _sendBackGesture('startBackGesture', _gestureMap(0.2));
  await tester.pump();
  await _sendBackGesture('updateBackGestureProgress', _gestureMap(0.6));
  await tester.pump();
  await _sendBackGesture('commitBackGesture');
  await tester.pumpAndSettle();
}

/// 一个「浏览器页」：用 [shouldClaimBackGesture] 与真实代码同源的判定，
/// 只要本页是当前路由且有历史就认领。
///
/// 必须带上 `PopScope(canPop: false)`，与真实 `WebViewPage` 一致 ——
/// 正是这道拦截让框架自己的预测返回探测器不认领（`popGestureEnabled`
/// 为 false），才需要本类接管。少了它，测试里框架探测器会抢先认领并
/// 直接 pop 掉路由，与真机条件不符。
class _FakeBrowserPage extends StatefulWidget {
  const _FakeBrowserPage({required this.onWebBack});

  final VoidCallback onWebBack;

  @override
  State<_FakeBrowserPage> createState() => _FakeBrowserPageState();
}

class _FakeBrowserPageState extends State<_FakeBrowserPage> {
  late final BrowserPredictiveBack _handler;

  @override
  void initState() {
    super.initState();
    _handler = BrowserPredictiveBack(
      isEnabled: () {
        if (!mounted) return false;
        final route = ModalRoute.of(context);
        return shouldClaimBackGesture(
          isCurrentRoute: route == null || route.isCurrent,
          hasHistory: true, // 网页还有后退历史
          renderGone: false,
          isPopup: false,
          hasController: true,
        );
      },
      onBack: widget.onWebBack,
    );
    // attach() 只在 Android 生效，测试里直接按协议挂 observer。
    WidgetsBinding.instance.addObserver(_handler);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_handler);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 与真实 WebViewPage 相同的闸门：返回键先退网页，到首层才交给路由。
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.onWebBack();
      },
      child: const Scaffold(body: Text('浏览器页')),
    );
  }
}

void main() {
  testWidgets('上层页面压着时，右滑只弹上层，下层网页不后退', (tester) async {
    int webBacks = 0;
    final navKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        home: _FakeBrowserPage(onWebBack: () => webBacks++),
      ),
    );
    await tester.pumpAndSettle();

    navKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('书签页')),
      ),
    );
    await tester.pumpAndSettle();

    await _swipeBack(tester);

    // 上层路由被弹出是框架自己的行为。
    expect(find.text('书签页'), findsNothing, reason: '上层页面应当被手势关掉');
    // 关键断言：下层浏览器页不应同时后退。
    expect(webBacks, 0, reason: '上层压着时下层网页不能跟着后退');
    expect(find.text('浏览器页'), findsOneWidget);
  });

  testWidgets('上层是弹层时，右滑不触碰下层网页', (tester) async {
    int webBacks = 0;
    final navKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        home: _FakeBrowserPage(onWebBack: () => webBacks++),
      ),
    );
    await tester.pumpAndSettle();

    navKey.currentState!.push(
      ModalBottomSheetRoute<void>(
        isScrollControlled: false,
        builder: (_) => const SizedBox(height: 200, child: Text('标签面板')),
      ),
    );
    await tester.pumpAndSettle();

    await _swipeBack(tester);

    expect(webBacks, 0, reason: '面板开着时下层网页不能后退');
  });

  testWidgets('本页在前台且有历史时，右滑照常后退网页', (tester) async {
    int webBacks = 0;
    final navKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        home: const Scaffold(body: Text('首页')),
      ),
    );
    await tester.pumpAndSettle();

    navKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => _FakeBrowserPage(onWebBack: () => webBacks++),
      ),
    );
    await tester.pumpAndSettle();

    await _swipeBack(tester);

    expect(webBacks, 1, reason: '前台有历史时手势必须真的后退网页');
    // 网页后退不应把浏览器页本身弹掉。
    expect(find.text('浏览器页'), findsOneWidget);
  });
}
