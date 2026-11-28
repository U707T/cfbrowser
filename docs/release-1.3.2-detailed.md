# cfbrowser 1.3.2：BFCache 与滚动位置恢复

基线 `1.3.1`（`bc00c220`）。这一版只做两件事，都围绕「回到上一页 / 上一次」：
Android 打开系统 WebView 的后退/前进缓存，标签保存并恢复滚动位置。

## 1. Android BFCache

### 为什么之前没有

Android WebView 的 BFCache 默认关闭，必须由 App 主动 opt-in。项目用的
`flutter_inappwebview 6.2.0-beta.3` 没有暴露这个设置，`InAppWebViewSettings`
里也没有对应字段（`isInspectable` 只对 iOS/macOS 生效）。

### 做法

| 位置 | 改动 |
|---|---|
| `android/.../MainActivity.kt` | 新增 `com.fluxdo/webview_tuning` 通道；`enableBackForwardCache` 用已有的 `findWebViews` 遍历视图树，对每个 WebView 调 `WebSettingsCompat.setBackForwardCacheEnabled(settings, true)`。先查 `WebViewFeature.BACK_FORWARD_CACHE`，不支持返回 -1；单个实例异常只记日志，不影响其它实例 |
| `lib/services/browser/browser_webview_tuning.dart` | **新增**。Dart 侧封装：只在 Android 调用；进程内记住「不支持」；返回本次实际更新的 WebView 数量，供日志与排查 |
| `lib/pages/webview_page.dart` | 每个页面实例请求两次：`onWebViewCreated` 的下一帧一次，`onLoadStop` 一次。切标签的转场里平台视图可能晚于创建回调挂载，加载完成那次是兜底 |
| `lib/services/webview_settings.dart` | 新增 `pageshow` 探针脚本（document-start，仅主框架）与回传 handler，命中时写 `webview_bfcache` / `pageshow_persisted` debug 日志 |

### 边界

- 只在 Android 生效；Windows（WebView2）/ Linux（WPE）不走这个通道。
- 站点声明 `Cache-Control: no-store`、监听 `unload`、或 WebView 版本不支持
  `BACK_FORWARD_CACHE` 时不会命中，退回原来的整页加载，功能不受影响。
- 探针只在真的从缓存恢复时回传；没有这条日志不能反推「BFCache 一定没开」，
  也可能是页面本身不可缓存。要区分得在真机上用 `chrome://inspect` 或对比源站请求数。
- 打开 BFCache 后，后退时 `onLoadStop` 不再触发，标签历史仍由
  `onUpdateVisitedHistory` 更新。本轮在这条路径上补了两件事：查询标题（否则标签页会
  沿用下一页的标题），以及离开失败页时清掉错误提示（否则错误页会盖住已恢复的页面）。

## 2. 滚动位置恢复

### 数据流

1. `WebViewSettings` 注入 document-start 脚本，监听 `scroll`，500ms 节流后把
   `window.scrollY` 与当前 URL 通过 `cfbrowserScroll` 回传。
2. `WebViewPage` 只更新内存字段，不写盘；URL 与当前文档不一致的迟到上报直接丢弃。
3. 切标签（`_switchToTab`，先保存再 `pushReplacement`）、关页 / 路由退出
   （`dispose`）、进后台（`WidgetsBindingObserver`）时写回
   `BrowserTabsService.updateScroll`。
4. `BrowserTab.scrollY` 随标签 JSON 持久化；`reopenLastClosed` 恢复关闭时的位置。
5. 页面创建时把 `tab.scrollY` 记为待恢复值；`onLoadStop` 确认最终 URL 与它同文档后，
   `window.scrollTo(0, y)`；700ms 后如果页面还没上报过滚动（通常是内容太短），再补一次。

### 归零规则

- 新导航（`onLoadStart` 且不是待恢复的那次）：当前偏移归零。
- URL 变化（`recordNavigation` 判定 `urlChanged`）：标签里的偏移归零，避免把上一页的
  位置套到新文档上。
- 后退/前进（`stepBack` / `stepForward`、以及 `onUpdateVisitedHistory` 命中的历史遍历）：
  清掉标签里的偏移，位置交给 WebView / BFCache 自己恢复。
- 坏数据（负数、NaN、无穷大、字符串、超大值）在模型和 service 两层都会被丢弃或截断。

### 边界

- 只处理窗口级滚动（`window.scrollY`）；页面把内容放在内部滚动容器里时可能对不齐。
- 页面高度在 700ms 后仍在变化（懒加载长列表）时，恢复位置可能偏上；不做持续探测，
  避免和用户滚动抢控制权。
- 最后 0.5s 的滚动可能因为节流没来得及写回；对「读到哪」这个精度够用。

## 3. 改动文件

- `lib/models/browser_tab.dart`：`scrollY` 字段、JSON 往返、坏数据清理。
- `lib/services/browser/browser_tabs_service.dart`：`updateScroll`、归零规则、
  `create(scrollY:)`、重开标签带回位置。
- `lib/services/browser/browser_webview_tuning.dart`：**新增**，原生通道封装。
- `lib/services/webview_settings.dart`：滚动上报 / BFCache 探针脚本与 handler。
- `lib/pages/webview_page.dart`：脚本注入、滚动上报接收、保存/恢复时机、BFCache 请求。
- `android/app/src/main/kotlin/com/github/lingyan000/fluxdo/MainActivity.kt`：通道与
  `WebSettingsCompat` 调用。
- `test/models/browser_tab_test.dart`：**新增**，JSON 往返与坏数据。
- `test/services/browser_tabs_service_test.dart`：滚动持久化、归零、重开恢复。

## 4. 本轮验证

- `flutter analyze --no-pub`：本轮改动的 6 个 Dart 文件与 2 个测试文件无 error / warning
  （全仓仍有上游遗留的 info 级 lint）。
- `flutter test --no-pub test/models/browser_tab_test.dart test/services/browser_tabs_service_test.dart`：
  20 个用例通过。
- `flutter test --no-pub`（CI 的定向列表 + 新增模型测试）：109 个用例通过。
- Android `:app:compileDebugKotlin` 本地无法完成：`:rhttp` 插件在构建期跑
  `cargo metadata`，本沙箱 Rust 1.75 解析不了它 2024 edition 的依赖
  （见 `AI通用说明.md` §8.3），与本次 Kotlin 改动无关。Kotlin 代码由 CI 的
  `build-android` 编译验证；本沙箱也没有 Rust Android target，不能本地出 APK。
- 没有 Android 真机 / 模拟器，以下只能等真机复核：
  1. 同一标签 A→B→返回，源站是否收到第二次文档请求；日志里是否出现 `pageshow_persisted`。
  2. 切标签 / 重开标签 / 杀进程重进后，位置是否回到原处；图片多的页面偏多少。
  3. 页面内部滚动容器（如把正文放在 `overflow:auto` 的站点）是否对不齐。

## 5. 回滚

两项都是独立增量：

- 关 BFCache：删掉 `MainActivity` 里的通道注册与 `enableBackForwardCacheForAllWebViews`，
  Dart 侧调用会落到 `MissingPluginException` 并静默停用；也可以保留原生、只把
  `BrowserWebViewTuning._unsupported` 初始值设为 true。
- 关滚动恢复：`WebViewSettings.browserUserScripts` 去掉 `_scrollReporterScript`，
  页面不再收到上报，保存值恒为 0，行为回到 1.3.1。
