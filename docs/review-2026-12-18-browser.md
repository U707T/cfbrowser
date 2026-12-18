# 1.6.4 浏览器基础体验修复

日期：2026-12-18。基线：`af34e428`（1.6.3 之后的 DoH 设置修补）。目标版本：1.6.4。

上一轮对浏览器功能做过一次分诊式复核，确认基础骨架可用，但文件上传、网站权限、部分菜单/起始页逻辑存在明显短板。本轮处理这些可在当前工具链内验证的项目；真正需要重构或平台原生能力的部分在文末单列，不把「发版」等同于「所有缺口都已解决」。

## 一、本轮修复

### 1. 网页文件上传

- 新增 `BrowserFileChooser`，把网页的 `onShowFileChooser` 接到现有 `file_picker`；Android 返回 `file:` URI，Linux 返回本地路径，取消时明确以 `handledByClient` 通知 WebView。
- 支持 `<input multiple>`；accept 全是同一种 image/video/audio 时收窄系统选择器类型，其余场景保持任意文件，交给网页自行校验。
- Android 的 WebView 设置显式打开 `useOnShowFileChooser`。Windows 使用的 vendored 插件目前没有该回调，保留引擎默认行为，不在本轮宣称桌面端已验证。

### 2. 网站设备权限

- 摄像头/麦克风/定位请求不再直接拒绝：先弹 App 内站点确认对话框，列出请求的宿主与资源；允许后再在 Android 申请系统运行时权限。
- 授权决定（允许或拒绝）只在本次 `WebViewPage` 会话内按 origin + 资源类型缓存，不跨标签、不持久化；不会默认记住「始终允许」。
- Android 清单补定位权限；`permission_handler` 固定在 12.0.3：13.x 的 Android 插件要求 compileSdk 37，而项目 Flutter 模板是 compileSdk 36；12.0.3 是支持当前 SDK 的最新稳定线。
- MIDI 等暂未接入的受限资源仍明确拒绝并提示。

### 3. 菜单与起始页

- 首页菜单把重复的「书签与历史」入口替换为「浏览历史」，直接进网页历史页；网页菜单移除重复的「历史记录」入口。书签、历史、下载各保留一个直接入口。
- 网页内新标签页不再展示普通用户难理解的「加速范围」主机清单，补上快捷访问与最近访问（无痕/不记历史标签不读取普通浏览历史），和首页的主要入口保持一致。
- 网页内点地址栏的输入对话框改为 `BrowserAddressDialog`：输入时显示本地历史候选，可直接点选；手输回车/前往仍照常。

### 4. 小逻辑修正

- 历史页没有匹配记录时不再显示「还没有浏览记录」，改为独立的「没有匹配的浏览记录」空态。
- 固定标签只在「关闭其它」时保留；「全部关闭」按字面关闭所有标签。同步修正了标签服务的注释并加回归断言。

## 二、仍未解决（本轮不宣称完成）

- **切标签重建 WebView**：未提交表单、媒体进度、SPA 内部状态仍会丢。有上限的后台标签保活需要拆 `webview_page.dart`，风险和工作量都超过这轮补丁范围。
- **Android/Linux 无痕**：仍只保证不记历史/标签，共享 Cookie 和站点存储，界面已如实称为「不记历史标签页」。
- **下载边界**：`blob:`、`data:`、页面会话 POST 下载仍未接入；本轮没有改下载器。
- **站点权限管理**：只做本次页面会话的确认与 Android 系统授权，没有持久站点权限列表或撤销页；定位在桌面插件上的行为未做真机验收。
- **Windows 文件上传**：依赖 vendored WebView2 插件的支持，本轮未补原生层。

## 三、本地验证

- 定向 `flutter analyze --no-pub`：所有本轮触碰的源码与测试文件无问题。
- 根目录全量分析最初被独立的 `devtools_extension` 包（不参与主应用依赖解析）阻断；`analysis_options.yaml` 将其排除，与 CI 只分析 `lib test` 的口径一致。随后 `dart run tool/project_tasks.dart release:prepare --skip-test` 退出码 0，565 条均为既有 info/warning，error 为 0。
- 新增用例：
  - `test/services/browser_file_chooser_test.dart`：平台路径格式、取消语义、accept 映射、资源权限映射。
  - `test/widgets/browser_address_dialog_test.dart`：历史候选、点选提交、手输提交。
  - `test/services/browser_tabs_service_test.dart`：固定标签在「关闭其它」与「全部关闭」下的语义。
- 浏览器相关 16 个测试文件：**105 通过、1 跳过、0 失败**。
- `dart run tool/gen_l10n.dart --check` 通过；其余发版验收（CI、tag、Release、附件）在发版后补记。

测试进程没有 Android 真机、WebView2/WebKit 桌面壳和完整 `doh_proxy.dll`；权限系统弹窗、真实文件选择器与真实网页上传只完成了 Dart 侧逻辑和组件测试，需要真机/桌面端继续验收。

## 四、1.6.4 发版验收

- 版本提交：`324ed6595fe4458c703b25c49802ce42d1e61fa0`（`chore: bump version to 1.6.4`），`pubspec.yaml` 为 `1.6.4+2026121816`；附注标签 `v1.6.4` 解引用后指向同一提交，`origin/main` 与标签均已推送。
- `main` 推送 CI [50261934566](https://github.com/U707T/cfbrowser/actions/runs/50261934566)：`analyze-and-test` 与 `build-android` 均成功。
- `v1.6.4` 标签 CI [50261943261](https://github.com/U707T/cfbrowser/actions/runs/50261943261)：`analyze-and-test`（含 Check release version、Analyze、Targeted tests）与 `build-android`（含签名校验、上传、Create release）均成功，整体结论 `success`，运行提交为上述版本提交。
- [GitHub Release v1.6.4](https://github.com/U707T/cfbrowser/releases/tag/v1.6.4) 已发布（`publishedAt: 2026-12-18T09:21:11Z`），非草稿、非预发布；两张附件均为 `uploaded`：
  - `cfbrowser-arm64-v8a.apk`：53,198,998 字节，SHA-256 `b5d8c1b5a4fa2bc98231cb7b62e169caa2f6b3e827eb24c9d1c51fc1f1c8804d`。
  - `cfbrowser-arm64-v8a.apk.sha256`：90 字节；下载后核对文本与 APK 的 SHA-256 一致。
- 以上是本地检查与 CI 构建/发布验收，不等同于真机验收；文件选择、权限弹窗与站内授权仍需在 Android 真机继续验证。
