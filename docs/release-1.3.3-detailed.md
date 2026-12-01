# cfbrowser 1.3.3：手势返回的分层修复与网关断网恢复

基线 `1.3.2`（`cafcecbb`）。这一版两件事：修一个 1.3.1 遗留的手势缺陷，
把网关子模块跟到上游的断网恢复修复。论坛专用改动一律不移植。

## 1. 手势返回：上层压着时不再连带后退下层网页

### 现象

在浏览器页里打开书签页 / 历史页 / 标签面板 / 页内查找后，右滑一次：

- 上层被关掉；
- **同时**下层网页又退了一页；
- 页面叠页面时更明显：一次右滑等于退两步，中间那页被跳过；
- 页面叠弹层时，面板还开着，网页已经在后台偷偷后退了。

### 根因

`BrowserPredictiveBack` 是挂在 `WidgetsBinding` 上的全局 observer，
生命周期从 `WebViewPage.initState` 到 `dispose`，**比「本页在前台」长得多**：
本页被压到下层时仍留在导航栈里（`maintainState`），observer 照样活着。

1.3.1 的 `_canSwipeBack()` 只判「有没有网页历史」：

```dart
// 修复前
bool _canSwipeBack() {
  if (_isPopup) return false;
  if (webViewRenderGone) return false;
  if (_controller == null) return false;
  return (_canGoBack || (_tabs.byId(_tabId)?.canGoBack ?? false));
}
```

于是下层浏览器页也会认领这次手势。而框架自己的预测返回探测器
（`_PredictiveBackGestureDetectorState._isEnabled`）以上层路由为对象、同样
认领 —— `WidgetsBinding` 会把**所有**返回 true 的 observer 都加入认领列表
（不是只认第一个），两个动作都执行。

### 修复

判定抽成纯函数 `shouldClaimBackGesture()`，把「本页是否在前台」算进去：

| 条件 | 含义 |
|---|---|
| `isCurrentRoute` | `ModalRoute.of(context)!.isCurrent`，上层压着页面或弹层时为 false |
| `hasHistory` | 网页或标签还有可回退历史 |
| `renderGone` | WebView 渲染进程已被回收 |
| `isPopup` | `window.open` 开出的弹窗页 |
| `hasController` | WebView 控制器是否就绪 |

`_canSwipeBack()` 只是把这个函数接到真实状态上。与框架同一口径：不在前台就不
认领，把这次手势交回框架处理那一层。

抽成纯函数是为了让「本页在前台」这条最容易漏的条件有回归测试兜住 ——
它不依赖 WebView、平台通道或真机，可以在单测里直接覆盖。

### 测试

- `test/services/browser_predictive_back_test.dart`：门控单元用例，覆盖
  「上层压着时即使有历史也不认领」等组合。
- `test/services/browser_predictive_back_layering_test.dart`：**新增**。用真实的
  `flutter/backgesture` 通道跑完整 start → update → commit，覆盖三种情形：
  1. 上层是页面：右滑只弹上层，下层网页不后退；
  2. 上层是弹层：右滑不触碰下层网页；
  3. 本页在前台且有历史：手势照常后退网页。

测试里的假浏览器页带 `PopScope(canPop: false)`，与真实 `WebViewPage` 一致 ——
正是这道拦截让框架探测器不认领，才需要本类接管。少了它，测试里框架探测器会
抢先认领并直接 pop 掉路由，与真机条件不符（第一版测试就是这样写错、把「前台
正常后退」用例写成失败的）。

**验证有效性**：临时去掉 `if (!isCurrentRoute) return false;` 这一行，4 条用例
全部失败；恢复后 119 项定向测试全通过。这说明测试确实守住了这条缺陷，而不是
恰好通过。

## 2. 网关子模块：`f584d0e` → `e85040f`

上游 `fluxdo_doh` 的 `cfluxdo` 分支上有两条断网恢复修复，本版一并跟上。

| 提交 | 解决什么 |
|---|---|
| `0731497` | 后台被系统断网不再把赢家踢掉；断掉的上游连接 8 s 内发现 |
| `e85040f` | 断网那轮优选失败后 10 s 重试，不占自动重赛预算 |

### 具体改动

- **不把「本机挡下的失败」记到赢家头上**：整趟建连一个都没连上、且失败的全是
  连接被拒 / 没有路由 / 不许联网时，不记首选地址连败。原来是两次长轮询失败就
  解除钉住，回前台还要重新竞速十几秒。
- **上游连接加 `TCP_USER_TIMEOUT` 8 s**：发出的数据一直没人确认，内核自己断开。
  新增依赖 `socket2`（tokio 已经带着它，`all` 只是放出这些 setsockopt）。
- **h2 保活收紧**：20 + 10 s → 12 + 6 s。Wi‑Fi 切流量、VPN 换出口后，路径悄悄
  断掉时在途请求从白等 20～30 s 降到约 9 s。
- **断网判定与快速重试**：一轮探测全是「TCP 一连就失败」（不是超时、也没到握手）
  记为断网，10 s 后重试且不占每小时 4 次的自动重赛预算；要赢家的请求顺手发车并
  等这一轮结果，网络一回来第一个请求就用得上赢家。

### 边界与验证

- **没有 FFI 字段变化**，Dart 侧不需要改；构建特性仍是 `ech`。
- 新增的 `linux.do` 引用全部落在 `#[cfg(test)]` 之后的测试代码里（`ech.rs`
  的 `#[cfg(test)]` 在 1377 行，新增引用在 1689 行之后），**生产路径没有论坛
  硬编码**；加速范围仍由 `BrowserScopeService` 运行时配置。
- **本机没有 Rust / NDK**，未编译原生库。`:app` 的 Android 构建与断网回归
  交给 CI 与真机：Wi‑Fi/移动网络切换后在途请求是否 ~9 s 内失败、前后台恢复后
  首个请求是否直接用上赢家、范围外站点是否仍走隧道直通。

## 3. 改动文件

- `lib/pages/webview_page.dart`：`_canSwipeBack()` 改走 `shouldClaimBackGesture()`。
- `lib/services/browser/browser_predictive_back.dart`：新增 `shouldClaimBackGesture()`；
  `isEnabled` 文档写明必须把「本页是否在前台」算进去。
- `test/services/browser_predictive_back_test.dart`：新增门控用例组。
- `test/services/browser_predictive_back_layering_test.dart`：**新增**，真实手势通道回归。
- `core/doh_proxy`：子模块 `f584d0e` → `e85040f`。
- `docs/missing-features.md`、`docs/cfbrowser.md`、`CHANGELOG.md`、`pubspec.yaml`。

## 4. 本轮验证

- `flutter analyze --no-pub`（4 个改动文件）：No issues found。
- `flutter test --no-pub`（CI 定向列表 + 新增分层回归，共 119 项）：全部通过。
- 去掉修复后 4 条用例失败、恢复后通过，确认测试有效。
- **未做**：Android 原生库编译、真机手势与断网回归、CI 实跑。
