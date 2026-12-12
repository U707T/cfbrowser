# Changelog

所有版本的变更记录。beta / rc 版本在 stable 发版时会折叠并入对应 stable 版本。

## [1.6.3] - 2026-12-12

- Windows 安装脚本改为按实际产物 `cfbrowser.exe` 打包：开始菜单/桌面快捷方式、卸载图标、装完启动与覆盖安装的 `taskkill` 不再指向不存在的 `fluxdo.exe`；`fluxdo_url_scheme.reg` 的 scheme 处理程序从 `C:\Program Files\cfluxdo\cfluxdo.exe` 修正到 `{autopf}\FluxDO\cfbrowser.exe`。
- CI 的预发布判定补全：原来只认 `-rc` / `-beta`，`alpha` 与自定义 preid 的 tag 会被发成正式 Release 并被 GitHub 标为 Latest；现在按 tag 里的 `-` 语义判断，与 `tool/release.dart` 的 preid 集合一致。
- 发版不再被发行说明硬门禁挡住：`highlights/<tag>.md` 缺失时降级为警告，Release 正文回退为 GitHub 自动生成的全量 commit 明细，与 `release.dart`「缺亮点不挡发版」的口径统一。
- 修复断点续传产出损坏文件：服务端忽略 `Range` 回 200 时，整份内容不再被追加到已下载字节之后（旧逻辑按 `start + Content-Length` 记账，让结尾校验恒成立，错位文件被当成下载完成）；现在只接受 206 且 `Content-Range` 起点一致的响应，否则截断重下，总长度按实际写入计算，重下时同样要求拿到 200 或从 0 开始的分段，半截响应直接判失败。
- Linux 侧 WebView 回调补上存活护栏：`BaseCallbackResult` 增加 `aliveGuard`，`InAppWebView` 析构首行置位，14 处回调创建点全部接上，关掉内置网页后迟到的 Dart 回执不再写进已释放对象（段错误崩溃，本机无 Linux 工具链未编译验证）。

## [1.6.2] - 2026-12-11

- 修复网页内域名跳转：Android 不再把每个主框架导航「先拦下再用 GET 重发」，跨域 POST 回跳（SSO / 授权 / 支付）不再变成空 GET；拦截回调也不再等本地网关启动（最长 15 秒），点链接不再长期无反应。
- 跨域重定向后的主文档失败不再被错误归属判断吞掉：会出错误页、可重试，失败地址不再被当成一次正常访问写进历史。
- `target=_blank` / `window.open` 在没有用户手势或 WebView 尚未就绪时不再静默丢弃：有地址就在当前标签打开并提示，没有地址时明确提示已拦截。
- WebView 还没创建完时（新标签首帧、错误页重试、切标签转场）点书签或快捷入口不再没反应，地址会被记下并在创建完成后加载。
- 明文 `http://` 站点不再经过本地网关：网关只实现 https 语义转发，http 进网关必然握手失败；现在 WebView 代理只作用于 https。
- 用户自己加进加速范围的域名不再被钉住 Cloudflare 出口（非 CF 站点会因此解析/握手失败打不开），仍照常解密与 ECH；设置页说明已同步。
- 网关重启期间不再让 WebView 指着已关闭的端口（先撤代理再停、端口为空时清理），重启时连续跳转不会整页 `ERR_PROXY_CONNECTION_FAILED`。
- 标签历史：非 http(s) 文档（about:blank / blob）会同步当前地址；跨域跳转后不再沿用上一页标题；后退/前进的落地标记会过期，不会把后续普通导航误判成历史遍历。
- 网关改写 https 请求时 `Host` 带上非默认端口，自定义端口的目标不再被打到 443。

## [1.6.1] - 2026-12-10

- 修复续传起点判定：本地临时文件长度与记录不一致时改为从头下载，不再把 206 的片段写到文件开头。
- 暂停得太早（0 字节）的下载改为重新下载，不再点了没反应。
- 标签面板的拖拽改为行尾把手，列表恢复上下滑动，长按仍是标签菜单；搜索时不显示把手。
- 暂停中的下载支持长按「继续下载 / 移除记录」，移除会一并清理临时文件。
- 清除数据页改用提前取好的 ProviderContainer，避免页面销毁后再用 context。

## [1.6.0] - 2026-12-10

- 新增「清除浏览数据」：可分别清理网页缓存、Cookie（含 linux.do 登录态）、网站存储与浏览历史；首页菜单和网页菜单都能进入。
- 标签管理增强：标签搜索、固定标签（始终在前、关闭其它时保留）、拖拽排序、关闭其它标签。
- 下载增强：系统通知显示进度与完成提醒；支持暂停/继续，续传用 Range 追加写入，App 重启后仍可继续。
- 新增网页翻译与网页总结，复用已有的 AI 模型配置与目标语言设置，不额外接第三方服务；面板支持流式输出、停止、重试与复制。
- 清理暂停下载时一并删除临时文件；启动清扫会放过暂停中的下载，避免续传文件被误删。
- 下载记录模型新增暂停状态、临时文件路径与已下载字节数，旧记录可正常读取。

## [1.5.1] - 2026-12-09

- 同一地址在历史里出现多次时，后退/前进按实际方向记录，返回按钮状态不再错乱。
- 网页 `window.open` 弹窗不再写入标签存储和「最近关闭」，OAuth/支付回调关闭后不会被恢复。
- 用户已自行滚动过的页面不再被阅读位置恢复拉回旧偏移。
- 一键加速确认框打开期间不能重复执行；停用最后一个自定义域名时提示范围已恢复默认。
- 后台保活持续失败同一阶段只提示/记录一次，不再每轮后台都弹提示。
- 下载取消只对进行中的任务生效；删除文件前核对修改时间，避免误删复用路径的新文件。
- 分段下载的预期回退（文件过小/不支持 Range/缺少验证器）不再触发 10 分钟全局冷却。
- 离线快照直接流式写 zip 降低内存峰值，并统一声明 UTF-8，非 UTF-8 页面不再乱码。
- 设置备份排除加速服务令牌与设备绑定状态；进程模式启动失败提示不再带出命令行和上游凭据。
- CI 定向测试补充后台保活与启动失败脱敏用例。

## [1.5.0] - 2026-12-07

- 网页长按链接支持前台/后台标签、复制和下载，弹窗继承隐私状态；修复冷恢复后的连续后退、标签切换与阅读位置保存。
- 地址输入支持查询参数、IPv6、本机和私网；数字开头的公网域名仍默认 HTTPS。新增网页历史搜索、下载入口和 Android 通用网页打开方式。
- Android/Linux 明确使用“不记历史”模式，不再启用会清空全局 Cookie 的 Android 无痕开关；下载前说明文件与记录的保留范围。
- 收紧网页证书错误处理；离线快照移除活动内容、改写图片并限制自动联网。
- 清除下载记录保留文件，删除文件需明确确认；修复下载预留写盘失败与残留清理误删。
- 标签、快捷入口、收藏、历史和下载记录逐条恢复，损坏原文保留有界备份；备份导入失败尝试回滚，排除设备路径和旧凭据缓存。
- 保留未同步的长期草稿；Notion 覆盖同步完成后才归档旧页面，失败时保留旧内容。
- CI 恢复阻断式静态检查与定向测试，校对版本标签和发行说明。完整使用边界见 `highlights/v1.5.0.md`。

## [1.4.0] - 2026-12-06

### ⚡ 当前站点一键加速

- 网页菜单新增「加速当前站点/停止加速当前站点」：不用再退出网页 → 加速范围页
  → 手输域名。切换后自动保存范围并重启网关；同一时间只重启一次、350ms 去抖，
  连点不会反复打断在途请求。
- 新增域名会扩大设备 CA 的解密面，操作前有二次确认；移除范围条目时若会连带
  停用其它子域也会先说明。桌面进程模式明确提示「不会下发」。
- 加速范围保存时会列出被忽略的非法输入（「已忽略 N 项：…」），粘贴
  `*.example.com/path` 或写错时当场可知。

### 🧭 网关状态与起停反馈

- 首页状态行与网络设置卡区分「待命 / 启动中 / 停止中 / 运行中 / 启动失败」，
  启动中显示已用秒数；启动失败可在首页直接重试，不再只有「没跑起来」。
- 「重启网关」按钮显示停止/启动阶段，并用真实结果反馈成功或失败。
- 加速页面加载前启动网关时，页面顶部显示「正在启动本地加速网关（已 Ns）」，
  不再空白干等；网页错误页在范围内站点打不开时直接显示一行失败原因。

### 📥 下载与离线留存

- 下载失败项显示具体原因（超时 / HTTP 状态码 / 磁盘空间等），重试后清空；
  上次进程被中断的记录也会标明「上次下载被中断」。
- 启动期清理掉上次中断的下载残留时，下载页给一条可关闭的「已清理 N 个残留」
  提示；没有残留不打扰。
- 网页菜单新增「保存离线快照」：把当前页面另存为 zip（HTML + 已抓取图片），
  记录进入下载列表可随时打开。快照为静态内容，动态交互不可用；无痕标签不提供。

### 🌐 浏览器页

- 地址栏补全按「主机名前缀 > URL 包含 > 标题包含」排序，首页滚动或输入框失焦
  时自动收起；浏览历史/下载记录整表 JSON 损坏时先备份现场再当空表。
- 后台保活失败（如 Android 12+ 前台服务被拒）不再静默：写入结构化日志
  （应用日志页可按 lifecycle 筛选），回前台时提示一次。

### 🔧 网络修复（Wave A）

- 加速范围真正下发给 Rust 网关（`mitm_hosts`/覆盖域名），新增域名会实际
  MITM/ECH；「重启代理」改为真正 stop + start 并返回结果。
- VPN 让路的「恢复」不再被并发「压制」丢弃；FFI 队列加超时与 isolate
  自愈，不再永久转圈。
- 阅读位置补滚不再被自己的滚动上报挡掉；网页请求摄像头/麦克风/定位时明确
  提示「当前版本不支持网页内授权，已拒绝」。

## [1.3.5] - 2026-12-03

### 🔎 首页网址自动补全

- 首页搜索/地址栏输入至少 2 个字符时，根据本地浏览历史中的网址和页面标题提供最多 6 条建议；点选即可打开历史页面。
- 联想只读取设备本地历史，不调用远程服务；不足 2 个字符或提交地址后收起建议。

## [1.3.4] - 2026-12-03

### 🌐 网关：加速范围/设备证书保存后真的会重启

- **现象**：已经在运行时改「加速范围」或切「设备独有证书」，界面提示
  「已保存，网关已重启」，实际网关没重启 —— 新域名既不 MITM 也不钉出口，
  直到手动重启 App。
- **根因**：`start()` 用一张手写的 `sameConfig` 表判断要不要重启，表里没有
  `extraCoveredHosts`（1.2.0 新增）与 CA；而 `restartProxy()` 只重放启动参数、
  不先 `stop()`，所以用户显式点重启也救不回来。
- **修复**：把全部启动期参数拍成 `DohProxyStartConfig` 快照（含加速范围、
  预连接主机、CA 的 SHA-256 —— 只比较哈希不比较私钥明文、分享测量、UA、
  指纹缓存路径、customNodes 等），`start()` 只做快照比较；`restartProxy()`
  改为 `stop()` + `start()`。新增 `doh_proxy_start_config_test.dart`
  （范围/CA/预连接/customNodes/UA 变化各自触发重启）。

### 🔐 Android：先关掉「设备独有证书」开关（安全边界）

- Android 的 WebView 信任锚只有 system/user/随包 CA，App 没有把设备 CA 装进
  系统信任库的通道；打开该开关后，下次冷启动范围内 HTTPS 会全部证书错误，
  开关文案却写着「更安全」。
- 现在 Android 隐藏该开关并强制 `usePerDevice=false`（旧偏好不会再生效）；
  桌面平台行为不变。等做出「导出 ca.crt → 安装 → 回读校验」流程再开放。
  **这是修上面重启判定的前置项**：修好重启后该开关会立即生效，所以必须先关。

### 📥 下载：进程被杀后不再留下「永远下载中」和假文件

- 启动期对账：持久化里 `downloading` 记录统一改成「失败、进度归零」；
  扫下载目录删本 App 的 `.part` 与内容为 `fluxdo-reservation-*` 的占位文件
  （按内容判断，不碰用户文件）。
- `removeById` 找不到记录时直接返回（旧代码用 `orElse: state.first` 兜底，
  连点重试会删掉列表第一条的已完成文件）；记录 id 改为「微秒 + 自增序号」。
- 单条损坏的下载记录只跳过它自己，不再让整份下载历史变空。

### 🗂️ 数据：清理与坏库自愈不再越界

- `*.trash` 清理只认本 App 的命名白名单（`<legacyCacheKey>.<millis>.trash`）：
  桌面端 temp 是用户共享的 `%TEMP%` / `/tmp`，不再把别的程序的目录算进
  「其它数据」或删掉。
- Hive box 打开失败时把文件改名成 `*.corrupt-<millis>` 保留现场，不再直接
  删库（`local_drafts`、`export_history` 不可重建）。

### 🧭 浏览器页：叠加页面不再双活

- 从书签/历史/我的浏览器再打开网页时，被盖住的 `WebViewPage` 之前仍保持
  60s 会话对账定时器、滚动上报与整页 `setState`。现在用 `RouteAware` 在
  `didPushNext` 停定时器、跳过非当前路由的 `setState`，`didPopNext` 恢复。

### 🖥️ 桌面端：回前台恢复链不再被第一个异常截断

- `flutter_foreground_task` 只有 Android/iOS 实现，Windows/Linux 上
  `enable()/disable()` 的 `MissingPluginException` 会截断 `resumeFromBackground`
  （`_t` 对账、退出后台轮询、网络保活全部不执行）。现在非 Android 直接早返回，
  且 `_enabled` 只在服务真正启动后才置位。

### 🔔 失败可见

- 网关启动失败不再只在网络设置页可见：`leaveStandby()` 返回真实结果，网页
  错误页追加「本地加速网关启动失败」入口，首页状态行区分
  「待命 / 运行中 / 启动失败」。
- 备份导入改为「整表预校验后再写」：任一 key 类型不符时不写入任何键；
  按钮文案从「导入并重启」改成「导入数据」（只写 prefs，需冷启动生效）。

## [1.3.3] - 2026-12-01

### ↩️ 修复：上层页面开着时，右滑会连带把下层网页后退

- **现象**：在浏览器页里打开书签页、历史页、标签面板或页内查找后，右滑一次会
  **同时**把上层关掉、又把下层网页退一页 —— 一次手势走了两步；面板还开着时
  网页已经在后台偷偷后退。
- **根因**：`BrowserPredictiveBack` 挂在 `WidgetsBinding` 上，生命周期从
  `initState` 到 `dispose`，比「本页在前台」长得多。`_canSwipeBack()` 只判
  「有没有网页历史」，没判本页是不是当前路由，于是被压到下层时仍会认领手势；
  框架自己的预测返回探测器又同时认领了上层，两边都执行。
- **修复**：判定抽成纯函数 `shouldClaimBackGesture()`，把「本页是否在前台」
  （`ModalRoute.isCurrent`）算进去，与框架
  `_PredictiveBackGestureDetectorState._isEnabled` 同一口径。上层有页面或弹层
  压着时不认领，把这次手势交回框架处理那一层。
- **测试**：新增 `test/services/browser_predictive_back_layering_test.dart`
  （页面叠页面、页面叠弹层、前台正常后退三种情形）与门控单元用例。已验证
  去掉该判定后这 4 条用例全部失败，修复后 119 项定向测试全通过。

### 🌐 跟进上游网关：断网恢复两处修复

子模块 `core/doh_proxy` `f584d0e` → **`e85040f`**（上游 `cfluxdo` 分支）：

- **后台断网不再把赢家踢掉**：整趟建连一个都没连上、且失败的全是被本机挡下的
  （连接被拒 / 没有路由 / 不许联网）时，不记到首选地址头上，避免两次长轮询
  失败就解除钉住、回到前台还要重新竞速十几秒。
- **断掉的上游连接更快发现**：上游连接加 `TCP_USER_TIMEOUT` 8 s，h2 保活从
  20 + 10 s 收紧到 12 + 6 s —— Wi-Fi 切流量、VPN 换出口后，在途请求从等
  20～30 s 降到约 9 s。
- **断网那轮优选很快重试**：一轮探测全是「TCP 一连就失败」记为断网，10 s 后
  重试且不占自动重赛预算；要赢家的请求顺手发车并等这一轮结果，网络一回来
  第一个请求就用得上赢家。

FFI 字段与构建特性（`ech`）均无变化，Dart 侧不需要跟着改；`linux.do` 只出现在
上游的测试用例里，生产代码没有新增论坛硬编码。本仓的加速范围仍由
`BrowserScopeService` 运行时配置。

### 🛠 说明

- 上游论坛专用改动（LD士多、CDK、多账号、VS Code 风格、验证页自动点勾选框等）
  本轮**不移植**：本仓是浏览器，这些能力没有对应入口。
- 网关两处修复需要重编 Android 原生库才能在真机生效，本地无 Rust/NDK，
  `core/doh_proxy` 的编译与断网、切网、前后台回归留给 CI 与真机。

## [1.3.2] - 2026-11-29

### 🚀 后退少一次整页重载：Android 打开 BFCache

- Android WebView 默认关闭后退/前进缓存。新增原生通道 `com.fluxdo/webview_tuning`，
  用 `WebSettingsCompat.setBackForwardCacheEnabled` 给视图树里的 WebView 打开 BFCache；
  `WebViewFeature.BACK_FORWARD_CACHE` 不支持时静默跳过，行为与 1.3.1 一致。
- 浏览器页注入 `pageshow` 探针：页面真的从缓存恢复时写一条 debug 日志
  （`webview_bfcache` / `pageshow_persisted`），打开开发者模式后可在日志里核对，
  而不是只看「感觉快了」。
- 页面自己声明 `Cache-Control: no-store`、监听 `unload`，或 WebView 版本过旧时仍然会
  重新加载；桌面端不经过这条通道。

### 📌 切标签、重启后回到读到哪里

- 标签新增 `scrollY`：document-start 脚本按 500ms 节流上报 `window.scrollY`，
  切标签、关页、进后台时写回 `BrowserTabsService`，跟标签一起持久化。
- 重新打开标签、切回标签或冷启动恢复时，加载完成后滚回原位置；图片晚到把文档撑高时
  补滚一次，用户已经自己滚动则不再抢。新导航会把位置归零，后退/前进仍由 WebView
  自己恢复。
- 「重新打开关闭的标签」也会带回关闭时的位置。

### 🛠 说明

- 滚动恢复是尽力而为：页面用内部滚动容器、或加载后高度持续变化时可能对不齐。
- BFCache 命中率与真实滚动手感需要 Android 真机复核；本轮验证范围见
  [docs/release-1.3.2-detailed.md](docs/release-1.3.2-detailed.md)。

## [1.3.1] - 2026-11-27

### ↩️ 修复：网页里的手势返回没有反应

- **现象**：网页有后退历史时，右滑返回既不走网页后退，也不退出页面。
- **根因**：`WebViewPage` 用 `PopScope(canPop: false)` 拦住系统返回，以便「返回键先退网页」。
  这会让路由的 `popGestureEnabled` 与 `popDisposition` 一起变成不可 pop，框架据此
  不给该路由挂预测返回探测器；而 `FullscreenSwipeBackTransitionsBuilder` 也以
  `popGestureEnabled` 为闸门，并且命中 WebView 平台视图时本来就主动弃权。两条认领
  路径同时失效。
- **修复**：新增 `lib/services/browser/browser_predictive_back.dart`，浏览器页按
  `PredictiveBackOverlayHandler` 的同一套 observer 协议自行认领系统返回手势：
  有网页历史或标签历史时右滑即后退，提交时走与返回键相同的 `_handleBackNavigation`；
  无历史时返回 false 交回框架，保留系统原有的整页退出动画。
- **防呆**：认领与提交共用同一个 `_canSwipeBack()` 判定，避免「认领了却什么都不做」；
  手势活跃期重发 start 视为同一手势；锁屏/进后台自己收尾，避免
  `userGestureInProgress` 卡住导致手势永久失效。

### 🛡 加固：前进/后退的异常处理

- `_goBack` / `_goForward` / `_handleBackNavigation` 的 `canGoBack()` 等平台查询加
  try/catch：WebView 渲染进程被系统回收后，按返回不再抛未处理异常，统一回落到
  标签级历史。

### 📝 文档

- 新增 `docs/missing-features.md`：逐项列出仍缺的浏览体验、平台兼容、网络层与工程
  验证事项，并给出优先级建议。

## [1.3.0] - 2026-11-26

> 逐文件细节、验证记录与仍未实现的部分见 [docs/release-1.3.0-detailed.md](docs/release-1.3.0-detailed.md)。

### ⭐ 书签：可搜索、可导入导出

- 新增 `lib/pages/bookmark_list_page.dart`：标题 / 网址搜索，左滑改名、分享、删除；
  改名只更新标题，保留收藏时间与顺序。
- 新增 `lib/services/browser/bookmark_transfer.dart`：Netscape 书签 HTML 与 JSON 备份
  的导入导出。HTML 兼容 Chrome / Edge / Firefox / Safari；导入时丢弃 `javascript:`、
  `chrome://` 等非网页链接并按 URL 去重，可选「合并」或「替换」，单次上限 5000 条。
- `WebBookmarkNotifier` 新增 `importBookmarks` / `replaceAll`，仍是顺序写入、写成功才
  更新界面；已有网址不会被导入覆盖（保留用户改过的标题）。
- 首页与页面菜单里的「书签」直达书签页，历史单独保留为「历史记录」。

### 🔍 地址栏搜索引擎可切换

- 新增 `lib/services/browser/browser_search_engine.dart`：Bing（默认）/ 百度 / Google /
  DuckDuckGo / 搜狗，选择写进 `browser_search_engine_v1`，冷启动恢复。
- 首页与页内地址输入统一走 `BrowserUrl.normalize(template: ...)`；输入网址仍然直开，
  只有搜索词才套模板。

### 🌐 网页加载失败页

- `WebViewPage` 接入 `onReceivedError`，只处理主框架失败：显示站点、原因，并提供
  「重试」与「返回上一页」；子资源失败不会把整页换成错误页。
- 新导航开始时清除错误态，避免旧失败回调残留。

### 🗂 误关标签恢复

- `BrowserTabsService` 增加内存关闭栈（最多 20 个，不含无痕与空白标签），
  `reopenLastClosed()` 恢复地址、标题、桌面版设置与 URL 历史；当前空标签会被复用。
- 首页菜单、页面菜单、标签面板都提供入口，数量实时显示。

### 🛠 其他修复

- 应用内检查更新只查本项目发布，旧缓存 / ETag 隔离，只接受本产品 arm64 资产；
  取不到有效 SHA-256 时不启动应用内安装。
- 分段下载只接受强 ETag，缺失或弱 ETag 回退单连接；每个分段响应的 ETag 必须与探测
  一致，避免文件途中被替换后拼出混合内容。
- 冷启动先恢复加速范围再启动网关；Windows 等代理决策完成后再创建 WebView2 环境。
- 首页快捷访问不再提前请求各站 favicon。
- 结构化 API 错误解析移植上游修复，`error` 为对象时不再强转失败。

## [1.2.2] - 2026-11-13

### 🔑 固定签名：以后更新不用再卸载重装

- 以前每次 CI 都用 runner 现生成的 debug keystore 签名，四个版本的证书指纹各不相同
  （v1.1.6 `90a5cc8c` / v1.1.7 `6537a63b` / v1.2.0 `87a21031` / v1.2.1 `e2fa3beb`），
  所以只能卸载重装。
- 现在固定一把发布密钥（RSA 4096，有效期至 2126），写进 GitHub secrets；workflow
  先解出 `android/key.properties`，再在打包后校验两个 APK 的证书指纹，回落到 debug
  签名直接失败。
- ⚠️ 装过 v1.2.1 及更早版本的用户需要**卸载一次**再装本版，之后即可正常覆盖升级。

### 📦 只出 arm64 一个包

- 不再构建与发布 `armeabi-v7a`：CI 少编一遍 Rust 与 Flutter，出包快一倍；
  32 位 ARM 的机器已基本退出使用，装不上时可用上一版 1.2.1 的 armv7 包。

### ⚡ CI 提速

- Rust 的 `core/doh_proxy/target` 与 cargo registry 加缓存（BoringSSL + rama 全量重编
  是 arm64 那 17 分钟的大头），两个 ABI 共用同一份 target。
- pub 缓存与 Gradle 依赖加缓存（`flutter-action` 的 cache 只管 SDK）。
  冷缓存首次仍会慢，之后应显著下降。

## [1.2.1] - 2026-11-13

### 🐛 首次使用：DoH 不再「正在启动」卡住，也不用再拨一次证书开关

- 新装（或还没访问过加速站点）时网关处于「待命」：`_standby = true`，只有访问加速站点
  或调用 `restartProxy()` 才会启动。设置页把「待命」并进了 `showLoading`，于是界面一直
  显示「正在启动…」，看起来像卡住；用户只能靠拨动「设备独有证书」这类会触发重启的开关
  间接触发，才会真正开始代理。
- 现在：
  - 待命单独显示为「待命：首次访问加速站点时启动」，旁边给「立即启动」按钮；
  - **打开「网络设置」页即结束待命并启动网关**（VPN 让路接管期间除外）；
  - 「正在启动」只在真的在启动（`isApplying` / `pendingStart`）时出现。
- 待命本身保留：它是浏览器优先的冷启动优化，访问加速站点时仍会自动启动，不需要手动。

## [1.2.0] - 2026-11-13

### 🎭 加速核心：按本机 WebView 的指纹握手（上游 1.3.0 → 1.3.3）

- `core/doh_proxy` 从 `c18d48d` 升级到 **`f584d0e`**，安卓原生库多编 `browser-tls`
  特性（BoringSSL，bindgen 没设 `LIBCLANG_PATH` 时用 NDK 自带的 libclang）。
- **浏览器指纹**：网关的上游握手按本机 WebView 的 ClientHello 复刻，HTTP/2 设置、
  伪头顺序、优先级照 Chromium；Dart 的请求头顺序、`Accept-Encoding`、priority 也照
  WebView 的 fetch 形状。安卓默认开，可在「网络与优选 → 连接加速详情」关掉。
  指纹模板落盘在 `net/fingerprint_template.json`，WebView 升级后自动重采。
- **h2 MITM 安卓默认开**：内置网页的站内请求按请求转发到上游，和原生请求共用连接池、
  同一个指纹；不再走「原样字节拷贝」的 h1 转发。
- **后台 WebView 主动采样请求头顺序**（`FetchOrderProbeService`）：核心报告有待采组合时，
  隐藏 WebView 打开 `/__cfluxdo_probe__/`（由本地核心应答，不出本机），采到真实头顺序与
  高熵 Client Hints；只在安卓网关模式 + h2 MITM + 浏览器指纹都开着时跑。
- 原生请求补上与 WebView 逐字一致的 Client Hints 低熵三件套（`ed252f34`）。
- 修掉上游 1.3.0 之后的三个加速核心缺陷：浏览器指纹握手失败时不再采纳 BoringSSL 的
  占位钥匙（安卓整站 502，`8ebfa393`）；桌面端 rustls 的 h2 不再照 Chromium 发
  （过盾后仍被 CF 拦，`918a0e96`）；安卓静态链接 C++ 运行库，不再依赖
  `libc++_shared.so`（`2e28749`）。
- 覆盖域名（`extra_covered_hosts`）改按**子域后缀匹配**（`f584d0e`），「加速范围」里
  写 `example.com` 就连带 `www.` / `cdn.` 一起钉住出口；本仓的 `coveredHosts` 随之
  简化，不再维护一份会过期的子域清单。

### 🛡️ VPN 下也能用（上游 1.3.1 / 1.3.2）

- **加速让路后安卓仍起本机网关**（`1b372568`）：加速关着、没有上游代理、浏览器指纹与
  网关开关都开着时，网关只负责按浏览器指纹发请求——系统 DNS（开着 VPN 就是 VPN 的）、
  不做 ECH 和优选、不 MITM。CF 认握手不认 `cf_clearance` 的站点（实测 IDC Flare）不会
  再在浏览器授权登录后报「登录令牌兑换失败」。
- **VPN 让路时内置网页也经本机网关中转**（`e5073ca0`）：WebView 的握手、h2 前言、头顺序
  与原生请求同一套指纹，采样照常；之前设过的 WebView 代理在只为指纹起的网关下会撤掉。
- **让路期间论坛一直连不上时自动恢复加速**（`90c3b07c`）：把论坛请求在连接层的结果报给
  VPN 服务——拿到任何 HTTP 响应算通，网关 502 / 连接错误 / 超时 / 握手证书失败算不通；
  1 分钟内连续 3 次、持续满 2 秒就恢复，并记下「本次 VPN 期间已恢复」。

### 📌 自定义节点（上游 `49c18941`）

- 「网络与优选 → 自定义节点」：自己填 Cloudflare IP / 优选域名，最多若干条；
  有能连上的就优先于池里的候选，列表里逐条显示状态（在用 / 待校验 / 未解析 /
  不是 CF 网段 / 握手失败等），可重新测试或删除。

### 🐛 浏览器修复（本仓）

- **返回手势不再截断标签历史**：系统返回/预测式返回走 `_goBack()`，会记下这次遍历的
  目标 URL；以前 `_handleBackNavigation` 直接 `controller.goBack()`，标签历史把后退当成
  一次新导航，前进栈被清掉，切标签重建 WebView 后前进按钮就没了。
- **代理启动异常不再变成未处理的异步错误**：`_applyProxyState` 兜住异常、标记启动失败并
  撤掉 WebView 代理，避免防抖回调里抛出的错误没人接。
- 渲染进程退出后，底栏刷新按钮也会重建 WebView（`2ab8f953` 只修了顶栏）。
- 快捷访问恢复时截到 `maxLinks`，旧数据不会撑破 UI。

### 🙅 本轮没有跟的上游改动

- `8ebb340f` 删掉 rhttp（「高性能」引擎）：动到本仓的引擎选择 UI 与 18 个文件，
  留待单独一轮做，避免和指纹核心混在一起。
- `856d055e` IP 协议三态「自动」（本仓仍是 IPv4 / IPv6 两态布尔值，核心两种都认）。
- 双站（IDC Flare）、微应用广场、VS Code 主题、多账号、字体/表情等与浏览器定位无关的特性。

## [1.1.7] - 2026-11-10

### ⚡ 加速：默认带上静态资源域，范围里的域名真正钉住出口

- 默认加速范围加入 `ldstatic.com`（`cdn`/`cdn3` 图片表情、`ping` 消息总线、
  `linuxdo-uploads.s3` 直传）。高墙地区它的明文 SNI 同样被重置，漏掉就是
  「站内图片全 502」（上游 `23e0c32b` 的实测结论）。
- `extra_covered_hosts` 之前只下发 atlas/cfhub，用户加进「加速范围」的域名
  只被解密、不钉出口，出口 IP 每次连接都在变，更容易被人机验证盯上。现在
  范围里的域名连同 `www.`、以及 ldstatic 的真实主机一起交给 Rust 当覆盖域名。
- 设置页文案改成两套匹配语义：`mitm_hosts` 子域后缀匹配、`extra_covered_hosts`
  精确匹配；加了契约测试（范围里每个域都必须在覆盖域名里）。

### 🧭 首页：DoH / 优选入口放到右上角

- AppBar 闪电按钮直达「网络与优选」（本地优选、重新优选、DoH 服务器、
  高级网络设置）；更多菜单同名入口；首页加速状态条整行可点。

### 🌐 浏览器

- 支持 `window.open` / `target=_blank` 多窗口：只开 `supportMultipleWindows`，
  不开 `javaScriptCanOpenWindowsAutomatically`，只认用户手势；弹窗页隐藏
  标签按钮/菜单，`window.close()` 关掉自己那页，标签随关闭回收并把活动标签还给上一页。
- 桌面端 `onDownloadStarting` 返回显式取消，不再同时触发 WebView2 默认下载（两份文件）。
- 快捷访问 favicon 改走 `CachedImage`（原来 `Image.network` 绕开网关/ECH 且不缓存）。
- Linux 预览版：无痕只做到不写历史（WPE 没有 incognito），文案写明并隐藏入口。

### 🛡️ 稳定性与安全（上游同步）

- WebView 渲染进程退出不再连带杀 App（`a4426605` + `2ab8f953`）：显示占位与
  「重新加载」，浏览器/登录页/CF 验证/适配器/预载全部认领 `onRenderProcessGone`。
- 重定向按 RFC 跟随（`865d7244`）：跨源去掉授权、CSRF、User-Api-Key、Origin/Referer，
  303 与 301/302 的 POST 转 GET，保留取消令牌与超时。
- 现取 CSRF 后按新会话重载 Cookie（`ca4e6318`）；内置 Dio 5.11.1 响应流补丁
  （`7643b512`），取消真正传到适配器。
- 预测返回手势计数泄漏导致「全局点击失效」（`02f89f8f` + `9028b1c4`）。
- 迁移后需要重新登录时给出提示（原挂着的地方 PreheatGate 已不在首页链路）。

### 💬 论坛

- MessageBus 订阅与话题列表状态对齐官方（`c1be3e3c`，新增 `/latest` 时效探针）。
- 非默认排序下不再误弹「有新话题」（`14fc9a24`）。
- 段落预热不再冻结子包兜底 handler（`5bb5da30`）：预热过的段落里图片/emoji
  走网关、链接与 @ 恢复。
- 图片下载调度与缓存（`4f304a9c`）：头像不排在正文大图后，取消与非 200 立即放连接。
- 聊天非图片附件可点击下载（`94987804`）；采纳答案不再按对象解析（`a8087825`）；
  链接内图片可点开（`0e808196`）；Linux Flatpak 外链走 XDG 门户（`86d0e730`）。

### 🙋 登录

- 首页菜单新增「登录 linux.do」，不必先进论坛找入口。

## [1.1.6] - 2026-11-10

### 🎨 图标：按定稿参照图重做（球体更饱满、轨道有前后关系、轨道点压线）

- 参数直接量自定稿参照图：球 R223（按定稿比例重算）、轨道中心线 **374×136**、线宽 **16**、
  倾角 **-22°**，标记 bbox 宽度 = 可见区的 **70%**（1.1.5 是 50%）。
- 轨道分前后两段：后半圈画在球体之下（被球挡住）、前半圈补在球体之上，环/球比例保持 1.71× ——
  这样环在球左下方是压在前面的、右上被球截断，不会再像整圈半透明那样贴在球面上。
- 轨道点圆心压到轨道中心线（旧版偏在内圈约 10 单位，看起来是浮着的）；半径 26 → **20**，
  不透明度 0.95。
- 球底投影重做：旧版椭圆渐变整个落在球体内部（实测球外 alpha 全 0，等于没有），
  现改为圆 + 径向渐变 + 纵向压扁的独立柔影，边界自然淡出。
- `MARK_RATIO` 0.50 → **0.70**，`FG_SCALE` 0.455 → **0.6669**、`LEGACY_SCALE` 0.681 → **1.0**；
  自适应前景（日/夜）、单色、旧版 mipmap（日/夜）、Windows `.ico` 与设置页预览一起重出。

## [1.1.5] - 2026-11-02

### 🎨 图标：标记从 41% 放大到 50%

- 真机反馈图标偏小：球体是**实心块**，41% 只适合线框图形；这次把标记
  （球 + 轨道 + 轨道点 + 高光）整体放大到可见区的 **50%**。
- 实测口径：标记 bbox 宽度 ÷ 传统图标边长 **49.8%**、÷ 自适应可见区（72dp）**50.1%**
  （旧版 40.4% / 41.0%）。
- `LEGACY_SCALE` 0.551 → **0.681**，`FG_SCALE` 0.373 → **0.455**；
  自适应前景（日/夜）、单色、旧版 mipmap（日/夜）、Windows `.ico`、
  Linux/Flatpak 与设置页预览一起重出。

## [1.1.4] - 2026-11-02

### 🐛 修复

- 标签页 URL 历史：再次打开历史里出现过的地址（例如从 B 点链接回到 A）时，
  不再把指针直接跳回旧项、让前进按钮指向 WebView 已经截断掉的页面。
  `recordNavigation` 新增 `historyTraversal`，只有后退/前进才移动指针；
  标记与相邻项对不上时退化成普通导航。
- WebView 回调：页面关闭 / 控制器已销毁的窗口期内，`onLoadStop` 与
  `onUpdateVisitedHistory` 读取标题、历史状态会抛平台异常，现在改为记录日志后丢弃，
  不再冒未处理异常；`injectCSSCode` 同样不再阻塞导航回调。

### 📝 文档

- 新增 [`docs/bfcache-design.md`](docs/bfcache-design.md)：往返缓存（BFCache）规划。
  现状取证 → 三层设计（标签保活池 / Android 原生 BFCache / 冷恢复）→ 文件级改动清单 →
  P0–P3 分阶段落地与真机复核步骤。

## [1.1.3] - 2026-11-02

### 🎨 图标：球体标记收进 41%

- **比例**：「球 + 轨道 + 轨道点 + 高光」整体缩到 **41%**（实测 xxxhdpi 自适应 41.0% / 传统 40.6%，
  旧版自适应可见区 86%、旧版 PNG 满幅 100%），渐变底板铺满整块画布。
- **两层拆分**：`svg()` 里给主图加了独立 group；`mark_svg()` 可单独栅格化量 bbox，
  所以 `LEGACY_SCALE` / `FG_SCALE` 是**按实测反解**出来的，不是拍脑袋的系数。
- Android 渐变背景、前景（日/夜）、单色、旧版 mipmap、Windows `.ico`、设置页预览一起重出。

## [1.1.2] - 2026-10-30

### 🌟 新功能

- 浏览器首页新增 Via 风格快捷访问：站点图标 + 名称，支持自定义网址、长按编辑/删除，最多 12 个
- 快捷访问与标签页/历史一样持久化，空列表不会在重启后被默认项重新灌回

### 🎨 图标

- 启动器图标重做为 Claude 美学「Warm Orb」：暖纸/深墨渐变底 + 球体 + 轨道
- 经典：陶土球体 + 墨/奶油轨道；现代：墨色或奶油球体 + 陶土轨道
- 同步更新 Android 渐变自适应背景、前景（日/夜）、单色、旧版 mipmap、Windows `.ico`、Linux/Flatpak 与设置页预览

## [1.1.1] - 2026-10-30

### 🎨 图标

- 重新设计启动器图标：浏览器窗口 + 地球（经典）/ 闪电（现代），替换原来的 FluxDO 色带与 LINUX DO 气泡
- 同步更新 Android 自适应图标（日/夜/单色）、旧版 mipmap、Windows `.ico`、Linux/Flatpak 预览图和设置页预览
- 图标源文件与生成脚本：`tool/launcher_icon/`、`tool/generate_launcher_icons.py`

### 🐛 修复

- 下载并发收敛到 1–3 路，增加 45 秒无进展 watchdog 与 10 分钟冷却回退；大文件下到中途卡住/闪退时不再拖死整个 App
- 冷启动直接进入浏览器首页，不再被 linux.do 登录页/预加载页挡在前面
- 论坛、书签、下载、加速范围、设置统一收进首页右上角菜单；linux.do 预加载改为进入论坛/站内时再启动，平时代理待命

## [1.1.0] - 2026-10-30

浏览器能力补齐 + 包体瘦身。

### 🌟 新功能

- 多标签页：标签列表、新建/无痕标签、关闭、跨重启恢复；每个标签保留 URL 级历史，
  切回标签后仍可后退/前进
- 页内查找：调用 WebView 原生 find 接口，支持上一个/下一个与匹配计数
- 桌面版网站：按标签覆盖桌面 UA + 宽视口，可随时切回移动版
- 无痕标签页：独立 WebView 会话，不写浏览历史、不灌入站点登录态、不参与持久化
- 浏览器工具栏：底部后退/前进/停止/刷新/主页/分享；菜单增加新建标签、查找、
  桌面版、书签与历史、分享
- 地址栏支持搜索词（默认 Bing），自动补全 scheme；新标签页展示书签与加速范围快捷入口
- **下载加速**：支持 Range 的服务器走分段并发下载（初始 4 连接，按吞吐/错误自适应 2–6 连接），
  分段失败自动重试并回退单连接；小文件、不支持 Range、服务端返回 200 时无感回退

### ⚡ 包体

- 原生 `.so` 改为压缩打包（`useLegacyPackaging`）：仅这一步 arm64 APK 105 MB → 约 61 MB
- MiSans 由全量 20.1 MB 裁成 GB2312 + UI 字符子集（4.6 MB），生僻字回落系统字体
- 实测 arm64 APK **50.0 MB**（v1.0.0 为 105 MB，-52%）；armv7 48.9 MB（原 97.4 MB）

### 🔧 变更

- 标签页状态由 `BrowserTabsService` 统一管理并写入 SharedPreferences
- 无痕标签跳过 `WebViewUse` cookie 重灌与 `CookieStoreObserver` 回写，避免污染正常会话

## [1.0.0] - 2026-10-29

首个 cfbrowser 版本：把 cfluxdo 的「Cloudflare 边缘直连」网络层提升为浏览器主干。

### 🌟 新功能

- 首页换成浏览器：地址栏 + 加速范围快捷入口 + 出口 IP 状态 + 最近访问，论坛改为标题栏入口
- 加速范围可配置（默认 `linux.do`）：范围内的域名走本地网关做 MITM + ECH，
  范围外一律 CONNECT 隧道直通、端到端校验
- 新增「加速范围」设置页：编辑域名范围、固定出口 IP，保存后自动重启网关

### 🔧 变更

- 项目重命名：包名 `fluxdo` → `cfbrowser`，applicationId → `com.github.molchuan.cfbrowser`，
  桌面端二进制/窗口标题/`.desktop` 同步改名
- `preconnectHosts` 跟随加速范围，不再写死 `linux.do`
- MITM 范围下发去掉平台判断，移动端与桌面端语义一致

### 🐛 修复

- 无


## [0.2.28] - 2026-09-04


### 🌟 新功能

- 表情包市场:分类浏览 + 搜索,修分组详情路径 (#392) ([#392](https://github.com/lingyan000/fluxdo/pull/392)) by @stevessr

- 按分类的最小字数(warden) + 字数不足悬浮提示 by @Lingyan000

- 站点插件框架 + 回复扣积分(discourse-reply-cost) by @Lingyan000

- 私信成员管理:成员/群组面板 + 邀请 + 退出踢人 + 归档收件箱 (#391) ([#391](https://github.com/lingyan000/fluxdo/pull/391)) by @stevessr

- 下载管理:新增「保存到文件 / 另存为」出口 by @Lingyan000

- 导出历史长按菜单 + 临时文件自清理,删死文案 by @Lingyan000

- 图片保存收口:桌面改另存为,补图片菜单保存项 by @Lingyan000

- 导出文章:去向重排 + 保存到公共目录 by @Lingyan000

- 「显示过滤提示」开关:话题列表隐藏数量可关闭 + 设置项长说明自然换行 (#350) ([#350](https://github.com/lingyan000/fluxdo/pull/350)) by @Ooxygen7


### 🐛 修复

- 表情包市场面板改可拖拽外壳,修键盘顶出标题栏 by @Lingyan000

- 修 macOS 语音输入法/剪贴板管理器的 Cmd+V 粘贴失效 by @Lingyan000

- 诊断报告改导出文件,底栏分享补匿名偏好 by @Lingyan000

- 修 iOS 保存落点:撤销 Documents 暴露,改走另存为 by @Lingyan000

- 修复下载文件名路径穿越 (#387) by @KIDA-MNESIA

- 修复下载目标路径竞态 by @Lingyan000

- 修复下载文件名路径穿越 by @KIDA-MNESIA

- 修 Base64 CESU-8 文本误判与乱码 (#386) ([#386](https://github.com/lingyan000/fluxdo/pull/386)) by @soaringmz

- 优先复用图片查看器入口缩略图 by @Lingyan000

- 优化弱网查看大图：保留缩略图并显示环形进度 by @Lingyan000

- 浮起菜单接管系统返回:先关菜单而非 pop 页面 by @Lingyan000

- 修复 cf_clearance 同步判定改用「在位值粘性」,墓碑机制整体撤除 by @Lingyan000

- 修分享图片变无后缀文件/哈希名:缓存文件名对齐 Telegram 带扩展名(md5.url-ext),出 App 边界复制可读命名临时文件(接口/cooked 原名 → URL 末段 → 时间戳),保存相册同口径 by @Lingyan000

- 修 cover 源飞行「两端完整、中间帧被裁」 by @Lingyan000


### ⚡ 性能

- ️ 表情面板去掉全市场元信息拉取,订阅时就把 name/icon 落本地 by @Lingyan000

- ️ iOS 另存为改走原生导出面板,去掉全量读入内存 by @Lingyan000


### ♻️ 重构

- 分享/保存语义对齐:备份只落盘,删除双语义遗留函数 by @Lingyan000


### 📝 文档

- Docs: 添加 v0.2.28 版本亮点 by @Lingyan000


### 🔧 其他

- ⬆️ fluxdo_render: 修 Paragraph 缓存 UAF 崩溃 by @Lingyan000

- 🔍 崩溃/ANR 现场带上当前页面与导航轨迹 by @Lingyan000

- 🔍 ANR 全线程栈取证 + 开启 NDK 符号上传 by @Lingyan000

- 💄 私信成员胶囊:统一单行 + 点击出用户卡片 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.27...v0.2.28

## [0.2.27] - 2026-08-21


### 🌟 新功能

- 搜索卡片长按预览:一镜到底 + 排版对齐话题预览 by @Lingyan000

- 密文嗅探增强:Base32 + 内容探测建议 + enc 块语言信号 + 折行/分隔形态 by @Lingyan000

- 话题卡长按预览一镜到底:壳从卡片连续变形,内容嵌壳随飞 by @Lingyan000

- 加解密工具箱:划词解密 + 编辑器加密 + 算法选择器 by @Lingyan000

- 图片长按浮起菜单:对齐 X/iOS 系统上下文菜单动效 by @Lingyan000

- 底部弹框支持预测式返回:慢划边缘跟手下滑 by @Lingyan000

- 「切兼容模式」询问增加第二条出路:关闭自动过盾 by @Lingyan000

- Spoiler 揭开涟漪动画 + 移除二次点击回遮(fluxdo_render:Telegram startRipple 同款圆形裁剪扩散 + 遮罩淡出) by @Lingyan000

- 放大态返回让 Hero 承载缩放:删掉「先归位再起飞」两段动作 by @Lingyan000

- 悬浮胶囊底栏:选中态改满槽极淡底,几何锁比例 by @Lingyan000

- 树形视图话题内跳转:统一分发到 context 定位,对齐 Discourse nested 路由重定向 by @Lingyan000

- 话题目录(TOC)面板:对齐 DiscoTOC 的目录树与锚点跳转 by @Lingyan000

- 恢复层落地:单一重放引擎 + 限流/瞬态两个策略,退役 dio_smart_retry by @Lingyan000

- 网络健康快照:五处状态源聚合为单一只读视图 + 日志导出 by @Lingyan000

- 主题系统扩展:中性/纯黑独立开关 + 自定义背景透明模式 + 调色板主题色彩 by @Lingyan000

- 查看器预测返回缩放松弛:跟手渐进归位替代瞬时跳变 by @Lingyan000

- 话题内支持只看任意用户:用户卡片/头像菜单过滤入口 + 卡片按钮排版优化 by @Lingyan000

- 更新系统支持自定义 GitHub 反代前缀 by @Lingyan000


### 🐛 修复

- 修公平运存检测不到:补 KILL 特征串+回执改发本次 callback by @Lingyan000

- 修 HyperOS 小窗空白只剩底栏:钳制虚报的 captionBar 顶 padding by @Lingyan000

- 飞行体贴源端按源端展示方式算,不再被放大态覆盖 by @Lingyan000

- 放大后返回:飞行中取景框张回完整图,不再落地才突变 by @Lingyan000

- 聊天图片返回尾帧停在裁切态:补 heroSourceFit 告知查看器 by @Lingyan000

- 加解密嗅探鲁棒性:摩斯 Unicode 变体识别 + URL 编码嗅探 by @Lingyan000

- 修聊天跳转消息:原地定位替代整页替换,首次点击不再卡住 by @Lingyan000

- 修富文本无法开启:行内 spoiler 整段写回被 cook 块规则吞成 div(fluxdo_render:命中形态段落行尾补双空格保行内 span) by @Lingyan000

- 补轮播放大态返回的飞行起点:大图不再瞬间变小 by @Lingyan000

- 修代码块内部分选中复制被强包 ```lang(fluxdo_render:选区覆盖完整块才带语言,部分选中复制为纯文本) by @Lingyan000

- 修轮播图返回:尾帧铺满槽位、且图被裁切 by @Lingyan000

- 修复投票/政策操作后滚出滚回状态丢失 by @Lingyan000

- 修复 cf_clearance 被旧值覆盖导致的 CF 验证循环:被拒值墓碑 + 防旧盖新守卫 by @Lingyan000

- 修复 CF 验证通过后 ScreenTrack 无法恢复阅读时长上报 by @Lingyan000

- 修 CF 失败计数口径:按验证轮次而非并发请求个数 by @Lingyan000

- 修 Hero 飞行被 pop 打断时源端锁死不可见的黑闪 by @Lingyan000

- 修 Hero 飞行未完成时关闭图片查看器的黑闪 by @Lingyan000

- 表格图片 cell 崩溃+缩略图(fluxdo_render:行弃 IntrinsicHeight 竖线通高绘制 + 列宽补采 <img width>) by @Lingyan000

- 消除返回重播:commit 自己收尾,不触发框架的二次 reverse by @Lingyan000

- 修进度条概率跳顶/跳底:弹簧过冲期冻结 eyeline 上报,整流刷新落地重锚视口 by @Lingyan000

- 修树形视图帖子不展示解决方案标识:树节点补齐水印章与三轨状态同步 by @Lingyan000

- 恢复层不再重放 FormData/Stream 请求体;清理死参数与冗余重试 by @Lingyan000

- 连划黑底根因:手势期冻结分支剥掉了背景填充,露出 Navigator 黑底 by @Lingyan000

- 修自定义底栏重新登录后跳到第二个 tab:当前页改按稳定 id 跟踪 by @Lingyan000

- 连划黑底:OnBackInvokedCallback 常驻注册(原生终点闸门) by @Lingyan000

- 修退出登录卡「正在退出…」真凶:mounted 失效导致 loading 关不掉 by @Lingyan000

- 修退出登录卡「正在退出…」:异常路径下 loading 永不关闭 by @Lingyan000

- 修退出登录一直 loading:自愈误接手登出 401 触发 sweep 重放 by @Lingyan000

- CF 验证两处放弃时机修正:无 UI 环境不再挂死,拒绝记忆改带时效 by @Lingyan000

- 资料页横屏头部溢出叠印:高度受限时精简头部(隐简介卡/活跃胶囊),骨架屏同步 by @Lingyan000

- 修拦截器链两处时序错误:自愈注册顺序 + 429/5xx 丢 response by @Lingyan000

- 修长帖内容字体大小设置不生效:chunk 渲染漏传 baseTextStyle(含 contentFontScale),回退成了默认字号 by @Lingyan000

- 修 div[align]/center 容器内列表/表格不居中(fluxdo_render:对齐下放覆盖 list/table + cell align) by @Lingyan000

- 附件下载图标垂直居中 by @Lingyan000

- 连划黑边 logcat 定案:双击退出模式静默认领被 popDisposition 拒绝 by @Lingyan000

- 修 CF 挑战型 429 无法自愈:判定去 server 头前置闸 + CSRF 刷新失败冷却 by @Lingyan000

- 查看器缩放松弛补完:commit 后骑退场动画收拢,消灭松手 snap by @Lingyan000

- 修 iOS 概率启动泛紫:校准层图块避开 GPU 不可用窗口期 by @Lingyan000

- 嵌套 Navigator 弹层 ESC 隐形:先关弹框不再误关平行视界层 by @Lingyan000

- 连划黑底最后一环:手势进行中禁撤 OnBackInvokedCallback 注册 by @Lingyan000

- 表情包加载失败可诊断:结构化日志落盘 + 界面查看详情入口 by @Lingyan000

- 全屏侧滑返回让位平台视图:WebView 区域落点不参赛 by @Lingyan000

- 预测返回两残余症状定案:陈旧 cancel 毒计数 + 根路由退场窗口无人认领 by @Lingyan000

- 连划黑边与锁屏后预测返回失效的共同上游:引擎回调注册态失守 by @Lingyan000


### ⚡ 性能

- 主贴 cooked 改走 posts#by_number 单帖接口:只回一帖 JSON,比 TopicView(20 楼 chunk)轻量得多 by @Lingyan000


### ♻️ 重构

- 六处图片源端全部迁到 HeroImage 统一件 by @Lingyan000

- 源端展示方式收成单一描述:ViewerSourceStyle by @Lingyan000

- 放大态返回的飞行起点收口成共享函数,补齐漏掉的四处 by @Lingyan000

- 余下 6 处底部弹框迁到统一入口,一并拿到预测返回 by @Lingyan000

- 返回转场统一为 Cupertino 单分支:消灭同页面两种退出动画 by @Lingyan000

- CSRF 刷新迁主链,自建迷你 Dio 退役 by @Lingyan000

- 会话自愈与引擎降级迁入恢复层,两个旧拦截器退役 by @Lingyan000

- 请求语义读取侧收口到 FluxRequestSpec by @Lingyan000

- 渲染校准层 v2 形态:超周期去周期化 + 饱和避让 + 提取器自适应限幅 by @Lingyan000


### 📝 文档

- 起草 v0.2.27 版本亮点 by @Lingyan000

- 记录 CF 盾不迁恢复层的定案与边界(评估后放弃 M5-b) by @Lingyan000


### ✅ 测试

- 补网络层三条跨层契约测试:限流重试/静默原始错误/OTP 兑换豁免 by @Lingyan000


### 🎨 样式

- 功能设置页重新分类 + 设置搜索定位修复 by @Lingyan000


### 🔧 其他

- 🔥 移除渲染校准层 by @Lingyan000

- 💄 预览细节打磨:圆角随位同步定形 + loading 换骨架屏 by @Lingyan000

- 💄 预览弹窗改版:轻量排版 + 长按意图预加载正文 by @Lingyan000

- 💬 补「关闭自动验证」链接的引导语文案 by @Lingyan000

- ⏪ 撤销连划黑底的全部无效修复,保留锁屏与 Hero 相关成果 by @Lingyan000

- 🔍 预测返回黑底染色探针:分层判定黑区归属(默认关闭) by @Lingyan000

- 🧹 清理误诊期的冗余改动与错误因果注释 by @Lingyan000

- 🧹 清理请求 extra 死键,并让 requestTag 诊断口真正可用 by @Lingyan000

- 💄 搜索胶囊 Hero 飞行体插值化:消除起飞/落地两端跳变 by @Lingyan000

- ⬆️ fluxdo_render:编辑器软换行吞 mark + 投影原子性失配修复 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.26...v0.2.27

## [0.2.26] - 2026-08-07


### 🌟 新功能

- 话题/帖子指定功能(discourse-assign):数据层+弹窗+三管线系统帖识别+siteSettings 门控 (#363) ([#363](https://github.com/lingyan000/fluxdo/pull/363)) by @homo11451419

- 话题标记为未读:二级菜单双语义(回退一层/清空进度)+上报侧 abandon+双头游标显式回退 by @Lingyan000

- 平行视界大修:胶片带层间动画+同树投影+ESC 路由级兜底+资料页宽版排版 by @Lingyan000

- 投票饼图对齐网页版 + 问答评论输入桌面/移动分流 by @Lingyan000

- 问答话题(post-voting)全套:创建/赞成反对/专属排版/评论 by @Lingyan000

- 投票构建器:创建/编辑全表单化 + 编辑器预览卡 + 饼图结果 by @Lingyan000

- 树形视图三连:通知 context 定位视图+失败自动回落平铺+正文划词引用 by @Lingyan000

- Hero 路由接入预测返回跟手飞行:认领手势与预览解耦 by @Lingyan000

- 增强 Android 预测式返回支持 (#370) by @yorkyang2333

- Chat 移动端打磨:长按气泡壳/键盘面板协作/内边距收紧 + 已读上报官方化 by @Lingyan000

- Chat DM 全量落地:频道/消息流/表情包直发/删除展开/置顶/收藏/用户卡片 by @Lingyan000

- Hashtag 药丸宿主接线:分类真图标 + 平行视界导航 by @Lingyan000

- 话题列表未读实时同步:双向单调合并追踪状态 (#366) ([#366](https://github.com/lingyan000/fluxdo/pull/366)) by @homo11451419

- 跨设备扫码登录:key+OTP 协议 + 平台自适应弹层 (#358) ([#358](https://github.com/lingyan000/fluxdo/pull/358)) by @stevessr

- 帖子纪念日/生日图标 + Premium 头衔渐变 + 徽章 tooltip 修复 (#356) ([#356](https://github.com/lingyan000/fluxdo/pull/356)) by @homo11451419

- 编辑器即时渲染模式:composerLiveRender 设置 + fluxdo_render ir 内核 by @Lingyan000

- 校准提取器小截图增强:方差加权投票 + 全块共识复核 by @Lingyan000

- 平行视界统一化:空态铺底/ESC 体系/草稿页独立双栏 by @Lingyan000

- 播放器移动端手势补全 + M3E 形态 + 交互修复 by @Lingyan000

- 渲染管线校准层:全屏/分享图合成一致性 by @Lingyan000

- 播放器重做:六端统一自绘控制层 + media_kit 桌面后端 by @Lingyan000

- 图片查看器开合转场:裁切插值飞行体 + 动图退役帧修复 by @Lingyan000

- 页面弹窗新增全屏打开按钮 by @Lingyan000

- 富文本编辑器体验与稳定性修复批次 (#355) ([#355](https://github.com/lingyan000/fluxdo/pull/355)) by @homo11451419

- 通知落点重构:大屏页面弹窗 + 通知翻页/列表,点击零延迟 by @Lingyan000

- 全屏侧滑返回开关:页面任意位置右滑返回上一页,默认关闭 by @Lingyan000

- 平行视界与追觅功能 (#340) by @homo11451419

- 话题详情底部推荐话题(相关/建议),阅读设置可关 by @Lingyan000


### 🐛 修复

- 通知链路四修:弹窗二跳全屏化/查看器 Hero 退化/移动端面板保留/横屏 Rail 让位 by @Lingyan000

- Details 折叠块在楼层上方展开时标题被顶出视口:锚定哨兵补齐三处 by @Lingyan000

- 连划返回黑边:转场期静默认领 + windowBackground 主题化 by @Lingyan000

- 正文轮播图桌面端鼠标/触控板无法拖拽翻页 by @Lingyan000

- 图片查看器放大后返回闪烁:退场瞬间缩放归位 by @Lingyan000

- 移动端通知徽章不显示:计数 provider 改「实时更新前跟随服务端」 by @Lingyan000

- Commit 收尾窗口锁屏毒化手势计数:代打 cancel 收紧到活跃 phase by @Lingyan000

- 饼图判定改以 API poll.chart_type 为主源 by @Lingyan000

- 内联图标行内上飘修复:字形 span 改回 WidgetSpan 行中线对齐 by @Lingyan000

- 个人页头像预测返回不飞:源端 Hero 补 transitionOnUserGestures by @Lingyan000

- 后台/锁屏打断预测返回手势后永久失效:代打 cancel 归零手势态 by @Lingyan000

- 播放器音量/亮度 HUD:100% 文本折行修复 by @Lingyan000

- 预测返回 commit 收尾动画被吞:静态背景判定改用 phase 而非 isCurrent by @Lingyan000

- 聊天输入框表情后光标错位:WidgetSpan 等长补位(U+2060 零宽填充,boost 输入条同款) by @Lingyan000

- 修复预测返回交互回归 by @Lingyan000

- 面板容器闪白底(panelBgColor 默认纯白,深色主题跟 scaffold 底色)+返回键拦截失效(面板态提为页面状态驱动 canPop) by @Lingyan000

- 长按副本矩形外扩气泡壳内边距(短消息竖排/长消息菜单叠压根修)+菜单钉屏下缘 by @Lingyan000

- 聊天列表下拉刷新失灵:TabBarView 内列表 depth=1,补 notificationPredicate by @Lingyan000

- 举报标题补显 + 底栏上限自适应 + 编辑器附件上传(白名单动态派生) (#367) ([#367](https://github.com/lingyan000/fluxdo/pull/367)) by @homo11451419

- 修复 Windows render-signet 大色块:图块笔刷禁用拉伸 by @Lingyan000

- 修复创建帖子编辑区顶底跳跃:光标跟随锚定正文输入框 (#337) by @Lingyan000

- Win+V 贴图/插链接失效:可逆修饰键路径改用宽松版判定 by @Lingyan000

- IOS 校准层回退内联:原生 CALayer 路径下线止血 by @Lingyan000

- 修复 macOS 启动时未恢复窗口状态 + 隐藏启动消除闪跳 (#343) ([#343](https://github.com/lingyan000/fluxdo/pull/343)) by @Yuv96

- 登录收尾刷新与元素生死解耦:修复扫码登录后无登录态需重启 by @Lingyan000

- Preloaded 链路补强:解析失败不再静默 + 当前用户渐进 emit by @Lingyan000

- 提取器共识复核补 ratio 下限:堵错误缩放档混叠假阳性 by @Lingyan000

- 规避桌面端原生崩溃:CF WebView 定位/后台缓存清理/cookie 同步节流 ([#364](https://github.com/lingyan000/fluxdo/pull/364)) by @homo11451419

- 帧监控 revision 通知避开 build 阶段:persistentCallbacks 推迟帧后合并 by @Lingyan000

- 修 Android 偶现启动白屏:内联校准层改「消饱和+单极性」 by @Lingyan000

- 播放器移动端交互修正:双击全区播停 + 紧凑单行条 + 防闪现 by @Lingyan000

- 修话题列表透明 gif 头像双影:动图首帧就绪后收起静态打底层 by @Lingyan000

- 修 Windows 校准层编译错:ABI 枚举缺命名空间限定 by @Lingyan000

- 修复第一页未加载时话题详情页 AppBar 不变色 by @Lingyan000

- 划词引用反查修复:meta 遮罩去噪 + 全选快路径 + 引用头对齐官方 (#352) ([#352](https://github.com/lingyan000/fluxdo/pull/352)) by @homo11451419

- 双栏初次加载后点 boost 触发假跳转+帖子高亮 by @Lingyan000

- 性能与桌面交互修复 (#341) by @homo11451419

- 锚定哨兵盲区:视口停在推荐区等单盒 sliver 时新帖落地无补偿 by @Lingyan000

- 在底部看帖时收到新回复,列表闪跳到最后一帖 by @Lingyan000

- 内容与媒体功能 (#339) ([#339](https://github.com/lingyan000/fluxdo/pull/339)) by @homo11451419

- 话题内跳转帖子触底回弹:落点改 jumpTo,不留 animateTo 动画窗口 by @Lingyan000

- Windows 网络与 WebView 稳定性 (#338) ([#338](https://github.com/lingyan000/fluxdo/pull/338)) by @homo11451419

- 「我的」页下拉刷新同屏双 loading by @Lingyan000

- 分类/标签话题列表从详情返回后滚动位置跳回第一页底部 by @Lingyan000

- M3E 下拉刷新圆片阴影被 SizeTransition 裁剪截断 by @Lingyan000


### ⚡ 性能

- ️ 话题卡排版空闲预热:滚入帧零排版 + 头像/emoji 预解码 + 字形预烤 by @Lingyan000

- 首次进入外观设置页掉帧 by @Lingyan000


### ♻️ 重构

- 书签同步重构:全局同步控制器+首次流式同步+增删写穿闭环 by @Lingyan000

- 渲染校准层下沉窗口级合成:修桌面 WebView 交互与全屏混合开销 by @Lingyan000


### 📝 文档

- V0.2.26 版本亮点 by @Lingyan000


### 🔧 其他

- 💄 长按菜单重做:位置跟随就地展开+消息卡充实+双卡菜单+频道页拆分归目录 by @Lingyan000

- 💄 聊天移动端体验打磨:长按菜单收进屏内+输入条悬浮内容透穿+键盘/表情面板交互修正 by @Lingyan000

- 💄 附件入口移到输入框右侧([表情][输入框][附件][发送]),图标换回形针 + 注释中性化 by @Lingyan000

- 💄 移动端聊天打磨:长按按压反馈/弹出动画蓄势/底部沉浸/输入条图标语义 by @Lingyan000

- 🔒️ User API Key 用完即焚:登录收口即撤销 + 展示端轮询感知扫码成功 by @Lingyan000

- ⬆️ 更新 flutter 到 3.44.8 by @Lingyan000

- ⬆️ fluxdo_render:裸链接改文字同步改写 href by @Lingyan000

- ⬆️ fluxdo_render:IME 纯上屏路径补规则命中后的 reconcile by @Lingyan000

- ⬆️ fluxdo_render:移动端 IME 整窗清空落地,输入法「清空」键生效 by @Lingyan000

- ⬆️ fluxdo_render:Win+V 修法换抖动阈值判据 by @Lingyan000

- 🔧 忽略内嵌 webview 插件 example 的 ephemeral 生成物与 Windows lock,并停止跟踪机器相关 symlink by @Lingyan000

- ⬆️ macOS Podfile.lock:补播放器重做新增原生 pod(media_kit_video/screen_brightness/volume_controller) by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.25...v0.2.26

## [0.2.25] - 2026-07-24


### 🌟 新功能

- M3eNavigationBar 暂时关闭 by @Lingyan000

- 稍后阅读浮层重做:整屏模糊遮罩+横向卡片列表 by @Lingyan000

- 自研 M3E 组件库 m3e_ui:动效/组件全家桶 + 全局开关 by @Lingyan000

- 图片查看器:双击/缩放弹簧动画 + 打开转场升级 by @Lingyan000

- 私信列表支持新建私信(可搜索收件人) (#345) ([#345](https://github.com/lingyan000/fluxdo/pull/345)) by @homo11451419

- : 进度悬浮条支持「返回」动作 ([#323](https://github.com/lingyan000/fluxdo/pull/323)) by @dashu33

- 表情面板退格键全覆盖:主编辑器接入 + 公共删除工具 + 移动端限定 by @Lingyan000

- Boost 表情面板:底部安全区 + 悬浮退格键 by @Lingyan000

- 数据管理页重做:缓存分类多选清理 + 备份反白名单 v2 by @Lingyan000

- 接入金标联盟公平运行内存机制:TRIM 广播转标准 memoryPressure by @Lingyan000


### 🐛 修复

- 适配 preloaded 数据新版承载形态:script/json 标签 + 旧属性形态兼容 by @Lingyan000

- 待审回复撤回重编不再丢回复目标:送审时会话级补记 + 冷场景降级提示 by @Lingyan000

- 修复 Windows MSVC UTF-8 源码编码构建失败 by @Lingyan000

- Win+V 粘贴图片无反应:补原生剪贴板兜底 (#346) ([#346](https://github.com/lingyan000/fluxdo/pull/346)) by @homo11451419

- 修 dec 归因盲区:raster 大帧独立附解码名单 by @Lingyan000

- 修复富 composer 表情面板打开后返回键失效 by @Lingyan000

- 下载并发分通道:贴纸独立 3 槽,治贴纸风暴饿死正文图 by @Lingyan000

- 查看器 AVIF fallback 补 original bucket by @Lingyan000

- 数据管理:图片缓存统计/清理纳入迁移 .trash 待删目录 by @Lingyan000

- Boost 弹幕全链路收口:provider 单一数据源 + 长帖弹幕层 by @Lingyan000

- 大代码块进视口滚动卡顿:高亮熔断对齐网页端 + span 扁平化合并 by @Lingyan000


### ⚡ 性能

- ️ 下载视野优先级:首帧 paint 提级 + 滚出沉底 + 查看器插队 by @Lingyan000

- ️ AVIF 零拷贝帧桥:直连 FFI 免 protobuf 三拷贝 + 帧级降采样 + 滚动首帧放行 by @Lingyan000

- ️ 面板加载提速:emoji 独立 12 槽通道 + 贴纸预取全流水线 + 解码 3 worker by @Lingyan000

- ️ 图片缓存全量 blob 收编 + 正文图契约取用(srcset/主色/原图直链) by @Lingyan000

- ️ 小图缓存重构:blob 直寻址 + emojis.json SWR 快照 + 迁移防卡顿 by @Lingyan000

- ️ 图片管线三笔修复 + 解码归因探针 by @Lingyan000

- ️ 子包指针:emoji 占位岛(emoji 段落进直绘,见 fluxdo_render ccf857b) by @Lingyan000

- ️ 滚动停止后段落预热:首见段落也变缓存命中 by @Lingyan000

- ️ 接入正文段落直绘布局缓存:tlay:miss span 上报 + 子包指针 by @Lingyan000

- ️ 性能三件套:解码闸门离屏摘除 + 帧调度归因 + 图片引用作用域 by @Lingyan000


### ♻️ 重构

- 图片查看器重构:手势状态外提+持久层栈+关闭转场统一 by @Lingyan000


### 📝 文档

- 起草 v0.2.25 版本亮点 by @Lingyan000


### 🔧 其他

- 🌟 桌面端表情面板改为悬浮弹层 by @Lingyan000

- 🌟 图片直链改为内置查看器打开,不再走"离站确认"弹窗 (#347) ([#347](https://github.com/lingyan000/fluxdo/pull/347)) by @homo11451419

- 💄 数据管理页打磨:统计色板/占比标注/彩条分段圆角/按钮通栏 by @Lingyan000

- 🔧 macOS 自签证书签名:消除钥匙串反复弹窗 + CI 接入 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.24...v0.2.25

## [0.2.24] - 2026-07-17


### 🌟 新功能

- 话题卡片自定义样式:字段精简/头像布局/动态头像 + 设置页实时预览 by @Lingyan000

- 增加 CF 会话级临时兼容恢复 by @Lingyan000

- 桌面端撰写快捷键完善(对齐 Discourse composer) by @Lingyan000

- 待审核内容支持:主题页待审块 + 待审列表页 + 撤回/重编辑 by @Lingyan000

- ComposerSwitchFade:双模切换淡入壳(无并存直切+新编辑器淡入) by @Lingyan000

- Onebox 工具条:选中卡片浮出[复制|移除预览|访问](官方 onebox-toolbar 对齐) by @Lingyan000

- 行内 onebox 链接可编辑(子包)+ 加载预览接 onebox 种子链 by @Lingyan000

- 链接体验对齐官方 composer:光标进链浮工具条 + 编辑对话框升级 by @Lingyan000


### 🐛 修复

- 自绘卡动图头像:双 URL 分层(静帧秒出 + overlay 原位播放) by @Lingyan000

- 修复 CF 会话内持续 403(重启也无解):回收无效恢复机器 + cf_clearance 单向流 by @Lingyan000

- 修复静默 CF 验证循环与会话网络恢复 by @Lingyan000

- 恢复 WebView 分区 cookie(CHIPS):移除进程级禁用 by @Lingyan000

- 修复首页侧栏无法通过返回键关闭 by @Lingyan000

- 修复 boost 删除误报失败且无法重新 boost by @Lingyan000

- 补提 onebox 标记的 bundle 改动(seedOnebox 注入 data-fluxdo-onebox-url) by @Lingyan000

- 双模切换与 macOS 快捷键系列修复(合并笔) by @Lingyan000

- 链接工具条水平锚定链接(此前居中屏幕);tooltip 加等待窗防叠字 by @Lingyan000

- 切换后旧文字无法删除第三刀:flush 原子赋值(选区不再 -1 首帧发平台) by @Lingyan000

- 富→源切换 IME 交接补完:unfocus 放开连接后延迟交棒回聚焦 by @Lingyan000

- 动画 SVG 画面空白时隐藏播放角标:快照 alpha 抽样判定 by @Lingyan000

- 撤销签名 COEP 准入闸门:归因依据是 CF 盾页响应头,真实页面无 COEP by @Lingyan000

- 手写签名 SVG 空白修复:CSS d:path() 帧值解包 + 首帧采样改周期中点 by @Lingyan000

- 自绘卡已读态不即时更新:排版缓存内容变即换实例 by @Lingyan000

- 富→源切换后无法输入/删除修复 + collapsed 长按粘贴(子包) by @Lingyan000

- 用户签名默认关闭:对齐网页 opt-in 语义 by @Lingyan000


### ⚡ 性能

- ️ 关闭触摸重采样(-38ms 延迟主导项) + 监控精细化五件套 by @Lingyan000

- ️ 优化详情页掉帧并统一敏感存储 by @Lingyan000

- ️ 相对时间全局单心跳:每实例 Timer 归零 + 自绘卡时间自刷 by @Lingyan000

- ️ 详情页解析预热滚动让路:原子长任务不再挤占滚动帧 by @Lingyan000


### 📝 文档

- 起草 v0.2.24 版本亮点 by @Lingyan000


### 🔧 其他

- 🔇 cf_clearance 双变体日志降噪:良性形态五道核验后降级 by @Lingyan000

- ⬆️ doh_proxy: CF 验证域名走隧道直连 by @Lingyan000

- ⬆️ fluxdo_render:代码块横向溢出内容可拖选(内部滚动器边缘自动滚) by @Lingyan000

- ⬆️ fluxdo_render:选区对齐 SDK(全选/ProcessText/原生放大镜/失焦清选区) by @Lingyan000

- ⬆️ fluxdo_render:岛加段把手 + onIslandSelected by @Lingyan000

- 💄 富文本 hint 占位随编辑区边距同步到 20(光标压字错位) by @Lingyan000

- 💄 编辑区水平边距统一 20:富文本(12)/源码(16)对齐 header 标题(20) by @Lingyan000

- ⬆️ fluxdo_render:onebox 展开物不固化 [quote](毁帖修复)+ magnifier 新签名适配 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.23...v0.2.24

## [0.2.23] - 2026-07-14


### 🌟 新功能

- 发布日志双层化:stable 用人工亮点正文 + 折叠 commit 明细,附 v0.2.23 亮点 by @Lingyan000

- 源码模式升级悬浮虚拟指针:幽灵光标二维漂移+命中吸附(与富文本同交互) by @Lingyan000

- 滑钮可发现性:首次按下浮内联提示(前几次,持久计数永久收声) by @Lingyan000

- Callout 插入/壳全属性编辑 + 斜杠菜单补全 by @Lingyan000

- 手势光标升级虚拟指针:富文本按住滑钮二维漂移驱动光标 by @Lingyan000

- 手势光标:工具栏滑钮驱动光标移动/扩选(移动端) by @Lingyan000

- 富 composer 插入菜单接「我的模板」:与 MD 模式同一选择器,内容经 cook 富内容化 by @Lingyan000

- Composer 插入入口补全:MD 模式插入块菜单 + 富文本插入菜单链接项 by @Lingyan000

- Composer 媒体全家桶:富粘贴 + 音视频上传 + 语音消息 + 超 4MB 压缩 by @Lingyan000

- Segments 重算计时归因:定位分页落地帧的 33ms 无构建记录嫌疑 by @Lingyan000

- 图片首绘归因:raster 大帧清单区分 img+(新首绘)/img≈(缓存重挂) by @Lingyan000

- 帖内构成归因:header/footer 细粒度埋点,点名单帖固定成本大头 by @Lingyan000

- 签名体系对齐网页+动画 SVG 管线:user_signature 语义/服务端开关门禁/full_svg_flutter 首帧快照点击播放 by @Lingyan000

- 首页收放体系四改:耦合收尾+起手迟滞+消隐纱+chip飞标题一镜到底 by @Lingyan000

- 渐变顶栏模糊质感定稿:IGN 盘旋转 + 轻 blur 收口,雾面干净 by @Lingyan000

- 折叠态标题前缀报当前分类(信息迁移) + 工具栏弹性化防窄栏溢出 by @Lingyan000

- 首页统一弹簧运动系统 + 侧栏分类⇄标签双页签(服务端标签组/搜索/组导航) by @Lingyan000

- Composer 顶栏渐变模糊:单 pass 变力 shader,消散连续、内容透出 by @Lingyan000

- 首页整块右滑跟手拖出侧栏(手势语义纠偏+受控抽屉) by @Lingyan000

- 创建页 AppBar 按钮区重排:功能直出不折叠 + 草稿指示瞬态化 by @Lingyan000

- Composer 顶栏渐变模糊:模糊+遮罩自上而下消散到透明 by @Lingyan000

- Composer UI 重设计:透出式顶栏 + 底部元数据属性条 by @Lingyan000

- 手机端 composer 重构:分类上收 AppBar + 标题/标签入滚动流 by @Lingyan000

- 侧栏全局手势 + 收放语义分治 + 搜索胶囊/空白三症终修 by @Lingyan000

- 分类侧栏跟手滑动 + 搜索胶囊大字体档撑破修复 by @Lingyan000

- RichComposer 手机端三缺口:安全区 + 编辑区点击铺满 + 键盘⇄表情等高切换 by @Lingyan000

- 首页头部/分类导航整体重构:overlay 收缩 + 胶囊一镜到底 + 分类侧栏 by @Lingyan000

- 编辑话题页接入富文本模式(三宿主页齐了) by @Lingyan000

- 源码⇄富文本双向切换 + 工具栏气质优化 by @Lingyan000

- 编辑器移动端 M2(S6/S7):浮层键盘安全区 + 触控目标 + 键盘占位 by @Lingyan000

- 网格内图工具条(宿主侧)+ 查看器打开时浮层隐藏 by @Lingyan000

- 图片交互 1:1 复刻官方 composer(宿主侧):浮层工具条 + alt 输入条 + 查看器 by @Lingyan000

- 掉帧诊断增强:platform views 计数、CPU「其它」线程名明细、STALL 现场抓取、回跳近帧构建归因 by @Lingyan000

- Rich composer 接线代码块岛内编辑:onCodeBlockEdited → updateIslandNode 直换 by @Lingyan000

- 编辑预览图片缩放控件(100/75/50):源码预览 + 富文本岛,官方正则改 raw by @Lingyan000

- WebM/Opus 语音重封装 CAF:苹果系可播浏览器录音贴 by @Lingyan000

- 性能监控升级:全局悬浮面板 + JANK 排队拆分 + 线程 CPU 自动采样 by @Lingyan000

- Mermaid 图表块重做:legacy UI 回归 + kroki 双源出图 + 矢量查看页 by @Lingyan000

- 斜杠菜单:段首 / 唤起块插入(类 Notion 输入体验之二) by @Lingyan000

- 浏览器授权登录:User API Key 授权 + OTP 换 _t by @Lingyan000

- 日期时间可编辑:属性对话框(官方 local-dates-create modal 精简版) by @Lingyan000

- 富文本 composer:表格原位编辑/壳标题编辑接线,删对话框式表格编辑器 by @Lingyan000

- 表格结构化编辑 + 行内剧透入口 + 红屏修复 by @Lingyan000

- 富文本 composer:岛双击源码编辑 + 源码模式切换按钮 by @Lingyan000

- 富文本 composer(实验性):M3 宿主接入 + 编辑帖子 + 插入面板 by @Lingyan000

- 帧内构建归因:JANK 大帧 detail 列出本帧在建什么(release 可用) by @Lingyan000

- 搜索卡片对齐话题卡片新版布局 + 搜索列表骨架屏 by @Lingyan000


### 🐛 修复

- 源码模式滑钮光标不可见根因修复:readOnly 态 TextField 不渲染光标 by @Lingyan000

- 滑钮手势按下即独占:左滑预览等外层同向手势抢不走 by @Lingyan000

- 手势光标三修:去 Tooltip 长按冲突 + 滑钮 44x36 足尺 + MD 步进滚动跟随 by @Lingyan000

- 卡片按压灰底残留修复 + 书签列表滚动三刀 by @Lingyan000

- 随包 ffmpeg 降级为可选组件:离线打包环境(Flatpak 沙箱禁网)不挡构建 by @Lingyan000

- 解码闸门:排队期间 codec 被 dispose 的竞态防护 + 队列级取消 by @Lingyan000

- 视频全屏 dispose 崩溃修复:只读缓存+GlobalKey收养+keepAlive钉住 by @Lingyan000

- Linux 补 quickjs_engine 头缺失的 FLUTTER_PLUGIN_EXPORT 宏定义:Flatpak 编译 unknown type name by @Lingyan000

- Windows 桥接 quickjs_engine 插件注册符号错位:pluginClass 生成名→实际导出的 CApi 名 by @Lingyan000

- 渐变顶栏收口 blur 补 TileMode.clamp:去掉暗色下顶边一条未模糊线 by @Lingyan000

- 渐变顶栏两修:初始态不遮标题 + 属性条字数贴最右 by @Lingyan000

- 表情面板切键盘不弹:关闭分支同样显式 TextInput.show by @Lingyan000

- 修复 CF 验证子资源错误误报 by @Lingyan000

- 手机端三修:点击区真铺满 + 面板切回弹键盘 + 斜杠菜单状态栏安全距离 by @Lingyan000

- Common_ui:级联子菜单高度过估致面板飘离锚点 by @Lingyan000

- 修 Android Chrome 授权登录浏览器一闪跳回:改用 Custom Tabs by @Lingyan000

- Alt 输入体验对齐官方:展开变高(3 行)+ 展开即聚焦全选 by @Lingyan000

- 图片浮层红屏:_FloatingPanel 补 Material 祖先 by @Lingyan000

- 富文本表情包插不进:sticker markdown 带 ,30% 后缀,手写正则不匹配静默丢 by @Lingyan000

- Grid 瓦片不出缩放胶囊:FittedBox 无约束上下文浮层会缩放变形 by @Lingyan000

- 短链解析负缓存:lookup-urls 确认不存在的 upload 短链会话内不再重试 by @Lingyan000

- 帖内视频/音频播放修复:short-url 路径解析 + 改名上传媒体兼容 by @Lingyan000

- 斜杠菜单初始位置滞后一帧:光标矩形变化时重建活跃浮层 by @Lingyan000

- 插入菜单锚定「+」按钮 + 密度收敛 by @Lingyan000

- 斜杠菜单三修:光标锚定 + 上下键/回车导航 + hint 叠列表圆点 by @Lingyan000

- 真机红屏主犯:对话框 controller pop 后立即 dispose by @Lingyan000

- 插入块无反应:cook 挂起无降级 + 插入链路诊断日志 by @Lingyan000

- Bootstrap 治理:404 永动机(退避+换弹药)+ 成功态改「进程×登录会话」级 by @Lingyan000

- 图片滑动关闭停帧:滑动中冻结 loading→completed 树切换 + 载体重绑 by @Lingyan000

- 图片治理:占位挂 frameBuilder(AVIF/动图无占位根因)+ 比例记忆治回跳残余 by @Lingyan000

- 视频帖治理:滚动不连续(比例记忆+滚动冻结展开)+ 初始化失败降级卡 by @Lingyan000

- 滚动锚定哨兵改武装式:arm 在 state 落地帧才修正,修"回复给"展开/收起位置漂移 by @Lingyan000


### ⚡ 性能

- ️ 视频压缩上 HEVC:同码率画质 +30~50%,失败自动回退 H264 by @Lingyan000

- ️ 视频压缩提质三刀:预算折扣 0.74→0.92 + 分辨率按码率动态(短视频 720p)+ 桌面 x264 veryfast by @Lingyan000

- ️ 话题卡全线自绘:单渲染对象 + 排版全局缓存,挂载帧纯绘制 by @Lingyan000

- ️ 头像解码尺寸约束:治多头像同帧上屏的 raster 尖峰 by @Lingyan000

- ️ 书签卡分类表列表层直传:去掉每卡 categoryMapProvider 订阅 by @Lingyan000

- ️ message bus 滚动期延迟投递:治"帧开工晚"型掉帧 by @Lingyan000

- ️ 去掉 /latest 消息的双重处理 by @Lingyan000

- ️ 卡片减负第二批:catTags 去 Opacity 层 + 色带图标字形化 + 字形 span 公共化 by @Lingyan000

- ️ 卡片挂载帧减负:统计项单段落化 + 已读退灰去 Opacity 层 by @Lingyan000

- ️ 书签长列表结构病对症:三趟 O(N) 记忆化 + 卡片签名缓存 by @Lingyan000

- ️ 标题状态图标字形化:清掉标题段落上最后 6 个 WidgetSpan 占位 by @Lingyan000

- ️ 详情页重建减负四刀 + 头像主题失效修复 by @Lingyan000

- ️ 优化首页话题列表滚动性能 by @Lingyan000

- ️ CJK 字形图集预热:把 Impeller 图集扩容/搬家赶出滚动帧 by @Lingyan000

- ️ 动画 SVG 播放/首帧四连修:首帧剪层 + 低频时钟 + 自持播放器 + 签名 COEP 准入 by @Lingyan000

- ️ 接入 native_animated_image 0.3.4:webp/GIF 首帧上传纳入全局解码闸门 by @Lingyan000

- ️ 全局图片解码并发闸门:限解码即限 Impeller 纹理上传,治图密话题 raster 尖峰 by @Lingyan000

- ️ 首页快滚专项:头像 SVG 探测记忆 + 列表卡去 keepalive 包装 + 偏好 select 化 by @Lingyan000

- ️ 话题卡片 Card 壳换轻装:砍每卡一套 AnimatedPhysicalModel 隐式动画基建 by @Lingyan000

- ️ 图片操作卡顿两刀:缩放切档零重解码 + 瓦片解码 cap 屏宽 by @Lingyan000

- 话题页整页 rebuild 解耦:detail watch 下沉到 AppBar/body/AI 页 Consumer 边界,落地帧页面骨架短路 by @Lingyan000

- 高负载滚动掉帧专项:图片首绘分帧、动图滚动冻结、翻页渐进物化+解析预热、msgbus 大包隔离、cf WebView 滚动挂起 by @Lingyan000

- ️ emoji 动图 RepaintBoundary 改无条件:堵住动 WebP/AVIF 漏网导致的整帖每帧重绘 by @Lingyan000

- ️ 列表滚动优化(闲鱼方案落地):比例监听收口 + 跳转进入渐进物化 by @Lingyan000

- ️ 弹幕 Ticker 生命周期:可见才跑、放完即停,消每帧 setState 空转 by @Lingyan000

- ️ 进入掉帧治理:转场期先骨架 + 首屏渐进物化,物化成本挪出动画窗口 by @Lingyan000

- ️ 内容滚动首建治理:随分块阈值下调扩容长帖解析缓存(64→128) by @Lingyan000

- ️ 转场治理:FadeForwards saveLayer 换 Cupertino,Android 预测返回拷贝改造保留 by @Lingyan000


### ♻️ 重构

- 撤宿主 grid 浮层(动作已内聚进子包 EditorImageGrid),只留查看器接线 by @Lingyan000


### 📦 依赖更新

- Flatpak:静态 ffmpeg 经 file source 装入 /app/bin(媒体压缩 CLI) by @Lingyan000


### 🔧 其他

- ⬆️ fluxdo_render:div/center 容器拆壳修复(对齐 div 包图丢图只剩 meta 文字)+ 测试基建 Windows 兼容 by @Lingyan000

- 🔥 源码模式手势光标下线:TextField 命中吸附不可靠(悬浮到位不落真光标),只保留富文本侧 by @Lingyan000

- ⬆️ fluxdo_render:虚拟指针无光标用例语义更新 by @Lingyan000

- 💄 手势光标单控件化 + 随时可用 by @Lingyan000

- 💄 手势光标恢复移动端限定(桌面验收完毕,物理键盘无需滑钮) by @Lingyan000

- 🔥 字形图集预热退场:未经 A/B 终审的机制不留在生产里 by @Lingyan000

- 💄 手势光标图标修正:滑钮=I 光标、选择开关=text_select 图标,说明文案同步 by @Lingyan000

- ⬆️ fluxdo_render:mention 去 WidgetSpan(纯 TextSpan + painter 药丸) by @Lingyan000

- ⬆️ fluxdo_render:移动端选区二期(collapsed 光标拖柄 + 手柄边缘自动滚) by @Lingyan000

- ⬆️ fluxdo_render:行内代码灰底 painter 条件挂载(无行内代码的文本块省一个 CustomPaint) by @Lingyan000

- ⬆️ fluxdo_render:图片体系 1:1 复刻官方 + 编辑器移动端一期 + emoji 修复 by @Lingyan000

- 💄 浮层规格拉平:插入菜单/标题弹层接统一容器样式 by @Lingyan000

- 💄 斜杠/mention 浮层 Notion 化 by @Lingyan000

- ⬆️ fluxdo_render:表格块选择柄被裁(根 Stack Clip.none) by @Lingyan000

- ⬆️ fluxdo_render:表格圆角回归 + hover 柄淡显体系 by @Lingyan000

- ⬆️ fluxdo_render:表格行列操作 Notion 化 + cell 编辑态强化 by @Lingyan000

- ⬆️ fluxdo_render:表格块级选择柄(整选/删除入口) by @Lingyan000

- ⬆️ fluxdo_render:修表格 cell 双光标(自管区让路 + hasPrimaryFocus) by @Lingyan000

- 💄 修双 spinner 叠影:富 composer 挂载门禁占位改留空 by @Lingyan000

- ⬆️ fluxdo_render:修表格 cell 编辑按键被编辑器拦截 by @Lingyan000

- ⬆️ fluxdo_render:修粘贴丢容器壳 + 壳重排红屏(M5-B 回归) by @Lingyan000

- ⬆️ fluxdo_render:M5 容器块可进入编辑 + 行内 spoiler/link mark by @Lingyan000

- 💄 富文本 composer UI 止血:单一底部工具栏,与纯文本编辑器同构 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.22...v0.2.23

## [0.2.22] - 2026-07-07


### 🌟 新功能

- 话题列表 keyed reconcile + 锚定哨兵,修顶部动态插入的错位/跳变 by @Lingyan000

- 滚动锚定哨兵:空闲期上方帖子高度变化同帧修正,对齐浏览器 scroll anchoring by @Lingyan000

- 诊断导出带应用版本指纹,防旧包日志误判新修复无效 by @Lingyan000

- 预览补齐 unicode emoji 转换 + onebox 异步展开 by @Lingyan000

- 编辑器预览 1:1 cook:app 内跑 Discourse 官方 markdown-it 管线 by @Lingyan000

- 性能监控补 WebView/线程阻塞归因:WEBVIEW 事件流 + STALL 双探针 by @Lingyan000

- 话题卡片改为标题置顶布局:头像跨两行,分类固定行首 by @Lingyan000

- 话题卡片改版:Gmail 式三行布局 by @Lingyan000

- 长按头像径向菜单 + 复制用户名 by @Lingyan000

- 添加本地实现的用户黑名单功能 (#307) ([#307](https://github.com/lingyan000/fluxdo/pull/307)) by @Ooxygen7

- 优化 Boost 点击预览交互 (#299) ([#299](https://github.com/lingyan000/fluxdo/pull/299)) by @miniworldcnmm

- 用户个人页新增 Boost/投票/已解决列表 + 修 tab 回弹抖动 by @Lingyan000

- 更新渲染引擎:spoiler 动画连续不重播 + pipeline 预热消首帧卡顿 by @Lingyan000

- 分享成图接入 screenshotMode:表格全渲染 + mermaid 立即出图 by @Lingyan000


### 🐛 修复

- Fingerprint 端点正则不再写死压缩函数名 by @Lingyan000

- 滚动中冻结 msgbus 帖子更新,修"滚动时被拉一下"的布局跳变 by @Lingyan000

- AVIF 帖内图全尺寸纹理上传漏洞 + raster 大帧 ImageCache 归因快照 by @Lingyan000

- 修图片解码上限对 webp 完全失效:改 decode-time ResizeImage + 高度双向 cap by @Lingyan000

- 修 CF 盾频发:CHIPS 双 cf_clearance 变体 + 边界同步选优振荡 by @Lingyan000

- 贴底改用 viewport anchor:底部空白排除在滚动范围外 + 修回顶停半路 by @Lingyan000

- Fingerprint 端点正则不再写死压缩函数名 by @Lingyan000

- 修复桌面端用户卡片更多菜单不显示:菜单推到兄弟 Navigator 时 InheritedTheme.capture 祖先断言失败 by @Lingyan000

- 修复话题详情页进度条初始定位时数字爬升 by @Lingyan000

- 修复 Hive box 损坏崩溃,图片缓存索引改用 sqlite 后端 by @Lingyan000


### ⚡ 性能

- ️ msgbus 积压攒批+坍缩,修长时间挂后台回前台的几秒卡顿 by @Lingyan000

- ️ 启用 HCPP:修 iframe 在屏时整页滚动降级卡顿 by @Lingyan000

- ️ iframe 帖子滚动卡顿:WebView 平台视图 KeepAlive 保活,修 chunk 虚拟化反复销毁重建 by @Lingyan000

- ️ Android cookie IPC 全面撤离平台主线程:raw_cookie 通道下沉 HandlerThread by @Lingyan000

- ️ CfRefresh 平台线程减负:stale 重建改原地重载 + 轮询降频 + health 免同步 by @Lingyan000

- ️ 滚动/更新掉帧治理 + 性能诊断设施 by @Lingyan000

- ️ 补回全局解析缓存层 + 滚动停止后空闲预热 chunk by @Lingyan000

- ️ 修图片引发的滚动卡顿:内容图/轮播/emoji/视频封面按显示尺寸解码 + RepaintBoundary 隔离动画重绘 + 挂载即预取 by @Lingyan000

- ️ 帖子初始定位改 center 锚点构造性定位:首帧即目标顶对齐 by @Lingyan000

- ️ 更新渲染引擎:表格列宽测量缓存 + 行内代码灰底矩形缓存 by @Lingyan000

- ️ 分页 spinner 改 ValueNotifier 驱动:loadMore/loadPrevious 起止不再发射 AsyncLoading 整页 rebuild by @Lingyan000

- ️ 拆除帖子列表外层系统 SelectionArea:正文选区统一走自研,未登录降级仅复制 by @Lingyan000

- ️ 更新渲染引擎:spoiler shader 降耗,修大区域/滚动掉帧 by @Lingyan000

- ️ 更新渲染引擎:InlineSpanText flatten 缓存 + 块级 widget 树记忆化,rebuild 不再全量重排版 by @Lingyan000

- ️ 长帖 chunk 懒解析:进入 cacheExtent 才 parse,画廊推迟到首次点图构建 by @Lingyan000

- ️ _buildRenderSegments 按 posts/gaps 身份记忆化,高频 rebuild 不再重付 O(N) 建表成本 by @Lingyan000

- ️ 已读上报不再触发整页 rebuild:session watch 改 listen,updateSeen 推迟到 idle by @Lingyan000

- ️ typingUsers 监听下沉到打字指示器,presence 消息不再整列表重建 by @Lingyan000

- ️ 更新渲染引擎:spoiler 遮罩改 GPU shader 粒子,修多实例同屏卡顿 by @Lingyan000

- ️ 修复图片缓存索引迁移后初次加载慢,v7 清空旧缓存目录 by @Lingyan000

- ️ 优化启动预加载解析 by @Lingyan000


### 🔧 其他

- Revert "⚡️ iframe 帖子滚动卡顿:WebView 平台视图 KeepAlive 保活,修 chunk 虚拟化反复销毁重建" by @Lingyan000

- 💄 LoadingSpinner 撑满可见尺寸:去掉 38/48 容器留白,按动画全程最大回转半径精确防溢出 by @Lingyan000

- 💄 分段卡片下沉 common_ui,补齐 ai_model_manager 覆盖 by @Lingyan000

- 💄 LoadingSpinner 1:1 复刻 M3E LoadingIndicator:7 形状循环 morph + 650ms 弹簧节奏 + 4666ms 全局旋转 by @Lingyan000

- 💄 外观页 UI 优化:主题色卡大屏定宽、应用图标改 keyline 设计稿风格卡片 by @Lingyan000

- ⬆️ 更新渲染引擎:修复两手柄重合时拖拽死亡、放大镜残留 by @Lingyan000

- 💄 设置/个人页全面切换 M3 Expressive 分段卡片风格 by @Lingyan000

- 💚 修复 Flatpak 离线构建:sqlite3 hook 改用 vendored amalgamation 源码编译 by @Lingyan000

- 🔧 移除 .gitmodules 中的 fetchRecurseSubmodules 配置 by @Lingyan000

- ⬆️ 更新渲染引擎:修复行内代码灰底溢出到相邻文字 by @Lingyan000

- ⬆️ 更新渲染引擎:修复移动端选区滚动误清、手柄反选、放大镜焦点 by @Lingyan000

- 🔧 修复子模块依赖配置 by @Lingyan000

- ⬆️ fluxdo_render → 90e8f48:长串软换行(修行内代码/长串溢出) by @Lingyan000

- ⬆️ fluxdo_render → cce35c9:移动端选区震动/拖柄toolbar/向回选修复 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.21...v0.2.22

## [0.2.21] - 2026-06-23


### 🌟 新功能

- 接入 fluxdo_render 自研渲染引擎,完整下线 fwfh by @Lingyan000

- 支持信任要求空状态进度展示 by @Lingyan000

- 全局图标统一为 Material Symbols Rounded + 支持自绘 by @Lingyan000

- 加载更多统一使用自定义 LoadingSpinner by @Lingyan000

- 支持查看 DNS 缓存记录 by @Lingyan000

- 支持 Premium 回复最小长度 by @Lingyan000

- 统一底部弹框为 AppSheetScaffold(贴边/卡片双形态) by @Lingyan000


### 🐛 修复

- 修复渲染 benchmark 引用已删 legacy + 清理 iframe dead code by @Lingyan000

- 修复元宇宙余额卡片 loading 态与数据态高度不一致 by @Lingyan000

- 修复 Windows 最小化后窗口无法还原 (#302) by @Lingyan000

- 修复网络适配器与 Cookie 同步稳定性 by @Lingyan000

- 修复用户卡片更多菜单层级 by @Lingyan000

- 修复 CF 静默验证页布局异常 by @Lingyan000


### ⚡ 性能

- 合并 HTML 解析路径,长帖渲染走 isolate 预热 by @Lingyan000

- 隔离自驱动重绘 + 头像 SVG 探测短路 by @Lingyan000

- 优化后台 WebView 资源占用 by @Lingyan000


### ✅ 测试

- 修复测试超时和断言失败 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.20...v0.2.21

## [0.2.20] - 2026-06-19


### 🌟 新功能

- 改进移动端表情长按面板体验 by @Lingyan000

- 弹出菜单顶部快捷按钮条 + 子面板展开动画 by @Lingyan000

- 帖子编辑历史 + 修复 callout 跨标签贪婪正则 by @Lingyan000

- 优化 CF 信任刷新与 Cookie 同步 by @Lingyan000

- 表情选择器改造为手势驱动的连贯交互 by @Lingyan000

- 长按进度条菜单加入衍生 / 收回动画 by @Lingyan000

- 支持轻量 WebView 会话 cookie bootstrap by @Lingyan000


### 🐛 修复

- 识别 CHIPS 分区 cf_clearance，终结 sweep 空转 by @Lingyan000

- 修复页面刷新后通知徽章回退到初值 by @Lingyan000

- 修复通知图标 build 阶段 setState 报错 by @Lingyan000

- 修复 mac 进度指示器卡死 + 表情选择器 tap 误触发动画 by @Lingyan000

- 修复启动页动画卡顿 by @Lingyan000

- 修复话题详情 listener 触发 inactive ancestor lookup by @Lingyan000

- 修复 Cloudflare 验证完成后的 404 闪烁 by @Lingyan000

- 修复登录态 probe 的 _t 回退逻辑 by @Lingyan000


### ⚡ 性能

- CDK/LDC 余额改为进入页面才请求，不在冷启动预取 by @Lingyan000


### ♻️ 重构

- WebView session bootstrap CF 失败接入 BrowserTrustCoordinator by @Lingyan000

- 网络引擎设置重做为预设单选 + VPN 开关意图/生效分离 by @Lingyan000


### 🎨 样式

- 收尾表情选择器手势细节 by @Lingyan000


### 🔧 其他

- 🔒 优化浏览器信任与 Cookie 同步 by @Lingyan000

- ⬆️ lock 更新 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.19...v0.2.20

## [0.2.19] - 2026-06-16


### 🐛 修复

- 修复 LDC 余额趋势符号显示 by @Lingyan000

- 修复实时 Boost 权限误判 by @Lingyan000

- Harden WebView session cookie sync by @Lingyan000

- Fix: 修复 Windows 登录验证和加载卡住 by @Lingyan000

- Fix: 兼容伪装成 PNG 的 SVG 头像 by @Lingyan000


### ♻️ 重构

- 抽象分页加载状态 by @Lingyan000


### 🔧 其他

- :bug: fix: 收敛 Discourse 登录态与上报逻辑 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.18...v0.2.19

## [0.2.18] - 2026-06-13


### 🌟 新功能

- 登录页调整 by @Lingyan000

- 增加本地草稿兜底缓存 by @Lingyan000

- 优化启动页 UI 并统一氛围页角落按钮 by @Lingyan000

- 点击通知跳转后不再主动关闭通知面板 by @Lingyan000

- 统一登录文案为 LINUX.DO by @Lingyan000

- 调整主题预览弹窗自适应高度 by @Lingyan000

- 支持话题摘要流式更新 by @Lingyan000

- Cdk 卡片跳转地址更改 by @Lingyan000

- 头像点击改弹用户卡片:基于话题私信/关注/静音忽略 by @Lingyan000

- 统一错误页 UI:补网络设置入口 + 收敛 9 个页面到 ErrorView by @Lingyan000

- MessageBus 对齐官方 v4 协议：消除 iOS 100ms 重连风暴 by @Lingyan000

- CF 验证期间冻结业务请求：模拟网页 CF 403 直接停滞 by @Lingyan000

- 编辑器工具栏极简化：网格工具面板 + 可自定义外显工具 by @Lingyan000

- Boost 弹幕化 + 阅读设置开关 by @Lingyan000

- 移除「连通性检查」,「测试模型」按钮挪到 AppBar by @Lingyan000

- 支持 Boost 举报功能 (#279) ([#279](https://github.com/lingyan000/fluxdo/pull/279)) by @miniworldcnmm

- 登录 dialog CSRF 403 自动重过 CF 验证 by @Lingyan000


### 🐛 修复

- 修复私信草稿 key 恢复和收件人同步 by @Lingyan000

- 用户卡片背景图露边:背景图移入 child 与渐变蒙版同层,避免 border 内缩导致边缘未被遮罩覆盖 by @Lingyan000

- Cookie 读写加固:显式删除被新鲜度仲裁拦截 + 并发写竞态 + 每响应全量写盘 by @Lingyan000

- Cf_clearance 新旧变体打架致 cdk 反复 403:jar 版本化防旧盖新 + native 精确删 by @Lingyan000

- 关键词过滤场景下话题列表死循环 loadMore 导致下拉刷新卡 loading by @Lingyan000

- Profile 页下拉刷新 LDC/CDK 卡片无 spinner 也不刷数据 by @Lingyan000

- LDC 今日收益偶发 +0:score 与 LDC 数据解耦,展示层组合 by @Lingyan000

- 多图发帖偶发永久裂图:lookup-urls 失败不再缓存 null + 批量合并加 429 重试 by @Lingyan000

- 草稿偶发 409:对齐 Discourse 前端的 sequence 三板斧 by @Lingyan000

- 复制日志炸 TransactionTooLargeException:>1MB 回退分享 by @Lingyan000

- CF 速率限制 challenge 返 429:拦截器只看 403 漏判 by @Lingyan000

- 修登录后 ProfilePage 卡 loading：refresher 改用 ProviderContainer by @Lingyan000

- 修 rhttp 写死 30s timeout 截断长请求：违反 HttpClientAdapter 契约 by @Lingyan000

- 修 macOS CF 验证死循环：补齐 WKWebView 半截 UA by @Lingyan000

- 修 AI 对话表格 1px 溢出：totalWidth 算错列间分隔线 by @Lingyan000

- 修 footer 操作栏溢出：表情叠叠乐 + 弹幕开关挪到 header by @Lingyan000

- 修 Anthropic 多个真实失败 + baseUrl 自动补 /v1 + 诊断增强 by @Lingyan000

- 修预见式返回手势进行中锁屏致 UI 卡死 by @Lingyan000


### ⚡ 性能

- DoH 提速:接入 h2 MITM 开关 + 升级 doh_proxy 子模块 by @Lingyan000

- 表情面板滚动卡顿:缓存 panel/页面实例阻断 rebuild 级联 by @Lingyan000

- AVIF 解码:缩略图单帧解码 + 并发 1→4 恢复预热 + 预览流式逐帧 by @Lingyan000

- 图片加载地基:缓存索引 JSON→Hive + 失败 evict 自动重试 + 下载全局限流 by @Lingyan000


### ♻️ 重构

- 日志系统重构:统一入口 + 缓冲落盘轮换 + 日志页重做 by @Lingyan000


### 🔧 其他

- Keep node tools for crashlytics upload by @Lingyan000

- Fix release workflow failures by @Lingyan000

- 👷 TG 发布失败不再静默：CI 报错可重跑 + 回收半截消息，并美化消息模板 by @Lingyan000

- 👷 Android 构建前清理 runner 预装组件,避免磁盘写满导致构建失败 by @Lingyan000

- 👷 macOS CI 改 M1 交叉编 x86_64 + 全 Rust job 加缓存 by @Lingyan000

- 💄 网络并发设置文案太硬核:改大白话 + 档位预设 + 一键重置 by @Lingyan000

- 👷 CI 出 Android 包时分离并上传 Dart symbols 到 Crashlytics by @Lingyan000

- ⬆️ 升若干依赖 + 项目级关 SwiftPM 修 gal macOS 11.0 报错 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.17...v0.2.18

## [0.2.17] - 2026-06-10


### 🌟 新功能

- Hcaptcha create endpoint 可配置 + fallback 列表 by @Lingyan000

- Hcaptcha create endpoint 可配置 + fallback 列表 by @Lingyan000


### 🐛 修复

- ApiKey 改明文存储 + 诊断走应用日志,根治「未收到 AI 回复」 by @Lingyan000

- 修 Android nukeAllVariants 因无 Looper 线程致空操作 by @Lingyan000

- 升 native_animated_image 0.3.1: 修不透明动画 WebP 解码 crash by @Lingyan000

- 修请求调度器按 dio 实例独立窗口, 导致服务端 429 by @Lingyan000

- 修请求调度器按 dio 实例独立窗口, 导致服务端 429 by @Lingyan000

- Release notes 从上个 stable 起算 + Pages 图标路径动态化 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.16...v0.2.17

## [0.2.16] - 2026-06-09


### 🌟 新功能

- 俺也一样: OP 帖底部 ME TOO 表态按钮 (discourse-solved shared_issue) by @Lingyan000

- Notion 同步: 帖子/话题 -> Notion Database (close [#230](https://github.com/lingyan000/fluxdo/issues/230)) by @Lingyan000

- 导出历史: 帖子导出/同步统一可追溯 (PR1/2 → #227) by @Lingyan000

- Native 应用登录页: WebView 内 JS 全流程登录 by @Lingyan000

- 多解决方案支持: 列表化 banner + 兼容 discourse-solved 新分支 by @Lingyan000

- 老 WKWebView 兼容层: core-js polyfill 子工程 + JS 错误回传 by @Lingyan000

- Cookie 引擎 v0.4.0 闭环: 全量同步 + 跨平台 observer + Win/Linux 接通 by @Lingyan000

- 进度悬浮条手势：按压时间反馈 + 长按菜单设置页 by @Lingyan000

- 进度悬浮条手势：左右上滑 + 长按半圆菜单 by @Lingyan000

- CF 盾自动验证开关 by @Lingyan000

- APK 更新支持后台下载 + 通知栏进度 by @Lingyan000

- Release 日志改造：接入 git-cliff + TG 通知重构 by @Lingyan000

- Cookie 引擎 v0.4.0 (#276) ([#276](https://github.com/lingyan000/fluxdo/pull/276)) by @Lingyan000

- : 更新桌面端 App Icon ([#272](https://github.com/lingyan000/fluxdo/pull/272)) by @Silhouette-my

- 字体粗细调整 by @Lingyan000

- CF 验证样式优化 by @Lingyan000

- Flutter 更新到 3.44.0 by @Lingyan000

- 刷新率设置支持 by @Lingyan000

- 优化 CF 盾处理与验证体验 (#266) ([#266](https://github.com/lingyan000/fluxdo/pull/266)) by @Lingyan000

- 添加话题关键词过滤功能，允许用户根据标题关键词筛选话题 (#268) ([#268](https://github.com/lingyan000/fluxdo/pull/268)) by @SuperJeason

- 跨平台我的书签工作区与统一书签编辑体验（clean） (#262) ([#262](https://github.com/lingyan000/fluxdo/pull/262)) by @liucong2013

- AI 提供商排序置顶与模型收藏排序，新增发帖 AI 审核，修复网页端草稿编辑问题 (#261) ([#261](https://github.com/lingyan000/fluxdo/pull/261)) by @miniworldcnmm

- 优化桌面布局与侧边栏导航分组 (#249) ([#249](https://github.com/lingyan000/fluxdo/pull/249)) by @liucong2013

- AI 助手功能优化 by @Lingyan000


### 🐛 修复

- 修 AI 测试模型弹框标题撞状态栏 by @Lingyan000

- 修 _t 被错存为 domain cookie 挂到子域名 by @Lingyan000

- 修 cdk/ldc OAuth callback "CSRF 验证失败" by @Lingyan000

- Cdk/ldc OAuth 链路拟人化, 缓解 429 by @Lingyan000

- 修 iOS 切换应用图标无法切回主图标 by @Lingyan000

- 修 iOS 真机 AI「未收到 AI 回复」+ 跟随网络 Claude 第二次起必挂 by @Lingyan000

- 修日志文件含非法 utf-8 字节时日志页面崩溃打不开 by @Lingyan000

- 修双栏布局下正在输入指示器居中显示 by @Lingyan000

- 修 cdk/ldc OAuth user-info 双发 + 链路无间隔触发 429 by @Lingyan000

- 修 Priming 与 cf_challenge 竞态导致 CF 第一次验证关闭 by @Lingyan000

- 修 CF 验证循环 bug + sameSite 字段全链路保留 by @Lingyan000

- 修复 release notes stable 漏合 beta + TG 双消息缺少关联 by @Lingyan000

- 修复 Priming 同步失败: 去掉 fast path + 加 verify by @Lingyan000

- 修复查看图片隐藏状态栏之后不再显示的问题 by @Lingyan000

- Flutter 升级兼容性修复 by @Lingyan000

- 修复 AI 功能跟随应用网络配置失效的问题 by @Lingyan000

- LDC 功能错误提示优化 by @Lingyan000

- Fix post-login loading handoff (#258) ([#258](https://github.com/lingyan000/fluxdo/pull/258)) by @liucong2013

- 修复 rhttp 引擎开关退出重进自动关闭问题 (#254) ([#254](https://github.com/lingyan000/fluxdo/pull/254)) by @miniworldcnmm


### 🔧 其他

- Revert ":rocket: AVIF 走 Skia 内置 codec 优先 — 跟浏览器同档 path" by @Lingyan000

- :rocket: AVIF 走 Skia 内置 codec 优先 — 跟浏览器同档 path by @Lingyan000

- :zap: Android AVIF 卡 + 关闭面板还卡 — generation cancel + AVIF 并发 1 by @Lingyan000

- :zap: sticker / AVIF 完整方案 (2/2): 后续微优化(解码并发/UI/网络) by @Lingyan000

- :sparkles: sticker / AVIF 完整方案 (1/2): native 集成 + 架构重构 + 主要修复 by @Lingyan000

- 🔥 移除 hCaptcha 无障碍 Cookie 功能 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.15...v0.2.16

## [0.2.15] - 2026-05-09


### 🌟 新功能

- 为「新话题」筛选新增二级子过滤下拉，对齐 Linux.do 网页版行为。 (#243) ([#243](https://github.com/lingyan000/fluxdo/pull/243)) by @miniworldcnmm

- Boost 切换到帖子回复 (#238) ([#238](https://github.com/lingyan000/fluxdo/pull/238)) by @miniworldcnmm

- 新增剪贴板话题链接识别服务 (#237) ([#237](https://github.com/lingyan000/fluxdo/pull/237)) by @miniworldcnmm

- 取消主动指纹上报 by @Lingyan000

- Cookie 同步到 webview 逻辑优化 by @Lingyan000

- 用户签名显示支持，close [#234](https://github.com/lingyan000/fluxdo/issues/234) by @Lingyan000

- 图片查看器体验优化 by @Lingyan000

- 树形视图体验优化 by @Lingyan000

- 编辑器支持插入 Callout，close [#95](https://github.com/lingyan000/fluxdo/issues/95) by @Lingyan000

- AI 模型快捷词支持导出导入 by @Lingyan000

- AI 助手模型调用 prompt 缓存支持 by @Lingyan000

- 优化 AI 助手关闭连接逻辑 by @Lingyan000

- AI 助手支持选择思考深度 by @Lingyan000

- 模型配置界面优化 by @Lingyan000

- AI 助手提示词界面优化，生图模式优化 by @Lingyan000

- AI 助手优化 by @Lingyan000

- 发布脚本优化 by @Lingyan000

- 国际化功能优化，项目工程优化 by @Lingyan000

- 快捷键功能优化 by @Lingyan000


### 🐛 修复

- 修复回复话题和 messageBus 的竞态问题，fix [#233](https://github.com/lingyan000/fluxdo/issues/233) by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.13...v0.2.15

## [0.2.13] - 2026-04-24


### 🌟 新功能

- 默认树形视图支持，树形视图功能优化 by @Lingyan000

- 话题详情更多菜单中支持更多的功能 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.12...v0.2.13

## [0.2.12] - 2026-04-22


### 🌟 新功能

- 树形视图界面优化 by @Lingyan000


### 🐛 修复

- 树形视图 404 修复 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.11...v0.2.12

## [0.2.11] - 2026-04-20


### 🌟 新功能

- 帖子 details 性能优化 by @Lingyan000

- 帖子 policy 内容支持 by @Lingyan000

- 贴内时间内容支持，close [#202](https://github.com/lingyan000/fluxdo/issues/202) by @Lingyan000

- 顶栏自定义布局支持 by @Lingyan000

- 添加底栏设置 by @Lingyan000


### 🐛 修复

- Android PassKey 修复 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.10...v0.2.11

## [0.2.10] - 2026-04-20


### 🐛 修复

- 修复 macOS 下 per-device CA 未启用导致 WKWebView 证书验证失败 (#228) ([#228](https://github.com/lingyan000/fluxdo/pull/228)) by @AmosBloomfield




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.9...v0.2.10

## [0.2.9] - 2026-04-18


### 🌟 新功能

- 对话框模糊性能优化 by @Lingyan000

- PassKey 支持 by @Lingyan000

- 内置浏览器网址输入弹框优化 by @Lingyan000

- 请求添加 Discourse-Present 头 by @Lingyan000

- 内置浏览器性能优化 by @Lingyan000

- 添加指纹上报 by @Lingyan000

- 优化 DOH 保活检测 by @Lingyan000

- 优化通知列表更新逻辑 by @Lingyan000

- 新增侧栏分类快捷入口与 Windows WebView 兜底逻辑 (#217) ([#217](https://github.com/lingyan000/fluxdo/pull/217)) by @liucong2013


### 🐛 修复

- 修复一些无感知异常 by @Lingyan000


### ♻️ 重构

- 代码优化 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.8...v0.2.9

## [0.2.8] - 2026-04-13


### 🌟 新功能

- 修复 Windows 无法分享的问题，close [#200](https://github.com/lingyan000/fluxdo/issues/200) by @Lingyan000

- 修复 windows 无法上传图片，close [#212](https://github.com/lingyan000/fluxdo/issues/212) by @Lingyan000

- 网络检查性能优化，ref #205 by @Lingyan000

- 通知、私信功能优化，并添加私信列表，close [#216](https://github.com/lingyan000/fluxdo/issues/216) by @Lingyan000

- 保守登出复检机制 by @Lingyan000

- WebView 适配器缓存问题修复 by @Lingyan000

- 日志记录优化 by @Lingyan000


### 🐛 修复

- 修复 Windows 无法关闭的问题 by @Lingyan000

- 修复某些场景无法加载更多帖子的问题 by @Lingyan000

- 修复帖子内容更新后无法发送 boost by @Lingyan000

- 修复 cookieJar 同步到 webview 的异常 by @Lingyan000


### ♻️ 重构

- 取消提交多语言的 merged by @Lingyan000

- 多语言能力模块化设计 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.7...v0.2.8

## [0.2.7] - 2026-04-12


### 🌟 新功能

- 自检优化 by @Lingyan000

- 优化 boost 显示 by @Lingyan000

- 解决应用内清除 Cookie 的隐患 by @Lingyan000

- 移除 Android CDP 同步 Cookie by @Lingyan000

- 一些功能优化 by @Lingyan000

- 样式优化 by @Lingyan000

- Webview 适配器支持 by @Lingyan000

- 嵌套视图实现（实验性） by @Lingyan000

- Boost 支持 by @Lingyan000

- 登录流程优化 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.6...v0.2.7

## [0.2.6] - 2026-03-31


### 🌟 新功能

- 请求链路优化 by @Lingyan000

- 适配器优化 by @Lingyan000

- 桌面端快捷键完善 by @Lingyan000

- CF 自动续期逻辑优化 by @Lingyan000

- Windows 图标圆角，close [#183](https://github.com/lingyan000/fluxdo/issues/183) by @Lingyan000

- 桌面端快捷键支持 by @Lingyan000

- 桌面平台鼠标操作优化，ref #186 by @Lingyan000

- 支持私信反馈日志 by @Lingyan000

- 附件上传支持 by @Lingyan000

- MessageBus 日志记录优化 by @Lingyan000

- 模糊效果优化 by @Lingyan000


### 🐛 修复

- 修复 Windows 上 WebView 不被代理的问题，fix [#199](https://github.com/lingyan000/fluxdo/issues/199) by @Lingyan000

- 修复 Cronet 适配器异常降级无法恢复的问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.5...v0.2.6

## [0.2.5] - 2026-03-30


### 🔧 其他

- 🚑️ Windows 卡验证修复 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.4...v0.2.5

## [0.2.4] - 2026-03-30


### 🌟 新功能

- 添加元宇宙授权遇到异常时的提示，close [#172](https://github.com/lingyan000/fluxdo/issues/172) by @Lingyan000

- 下载功能优化，close [#180](https://github.com/lingyan000/fluxdo/issues/180) by @Lingyan000

- Cookie 逻辑精简优化，⚠️ 需要重新登录 by @Lingyan000

- CA 证书相关优化，IOS 编译优化 by @Lingyan000

- 模糊效果优化 by @Lingyan000


### 🐛 修复

- 修复双栏模式下，分类/标签详情列表无法跳转的问题，fix [#191](https://github.com/lingyan000/fluxdo/issues/191) by @Lingyan000

- : APP内置网页浏览注入 iOS 15 polyfill 修复JS缺失导致白屏问题 (#190) ([#190](https://github.com/lingyan000/fluxdo/pull/190)) by @nebula5725




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.3...v0.2.4

## [0.2.3] - 2026-03-29


### 🐛 修复

- : 注入 iOS 15 JS polyfill 修复登录页白屏问题 (#185) ([#185](https://github.com/lingyan000/fluxdo/pull/185)) by @nebula5725


### 🔧 其他

- 🚑️ 取消 Android 默认 CDP 机制，不再支持 WebView 双向同步，解决新版本掉登录问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.2...v0.2.3

## [0.2.2] - 2026-03-28


### 🔧 其他

- 🚑️ 尝试解决掉登录的问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.2.1...v0.2.2

## [0.2.1] - 2026-03-27


### 🌟 新功能

- 支持对话框模糊背景 by @Lingyan000

- 长表格渲染优化，close [#170](https://github.com/lingyan000/fluxdo/issues/170) by @Lingyan000

- 功能优化 by @Lingyan000

- AI 助手可开启滑动显示模式 by @Lingyan000

- 统计卡片自定义 by @Lingyan000

- 功能优化，UI 更新 by @Lingyan000

- 新 Cookie 机制迁移 by @Lingyan000

- Windows DOH 适配 by @Lingyan000

- 修改 CookieJar 与 WebView Cookie 的同步方式 by @Lingyan000

- Cookie 相关代码逻辑优化 by @Lingyan000

- CA 证书相关优化 by @Lingyan000

- IOS DOH 功能支持 by @Lingyan000

- 优化 macOS 构建以及支持 macOS 的 WebView 代理 (#171) ([#171](https://github.com/lingyan000/fluxdo/pull/171)) by @RebornQ


### 🐛 修复

- 修复一些问题 by @Lingyan000

- 修复 IOS 编译问题 by @Lingyan000

- 修复 macOS 14 版本判断错误 ([#176](https://github.com/lingyan000/fluxdo/pull/176)) by @RebornQ

- 修复 macOS 滚轮/触控板滚动导致的吸附跳动 ([#173](https://github.com/lingyan000/fluxdo/pull/173)) by @RebornQ


### 🔧 其他

- 🚑️ 修复 Cookie 无法读取的问题 by @Lingyan000

- 🚀 CI 优化 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.56...v0.2.1

## [0.1.56] - 2026-03-23


### 🌟 新功能

- 功能优化 by @Lingyan000

- 优化下载附件文件名获取逻辑 by @Lingyan000

- AI助手未配置 API Key 时提示 by @Lingyan000

- Hcaptcha 无障碍支持，close [#166](https://github.com/lingyan000/fluxdo/issues/166) by @Lingyan000

- 优化桌面端登录按钮样式 by @Lingyan000

- 支持滑动关闭 PopupMenu by @Lingyan000

- Flatpak 构建测试 by @Lingyan000

- 优化 windows 关闭窗口流程 by @Lingyan000

- 取消登录失效二次验证，网络设置支持调整速率 by @Lingyan000

- 登录流程优化 by @Lingyan000

- 登录失效验证优化 by @Lingyan000

- Windows exe 安装包支持 by @Lingyan000


### 🐛 修复

- 修复含有 emoji 的链接无法点击跳转的问题，fix [#163](https://github.com/lingyan000/fluxdo/issues/163) by @Lingyan000

- 修复错误的日志记录 by @Lingyan000

- 修复通知面板骨架屏下移的问题 by @Lingyan000

- 尝试修复 windows 上登录完成之后不触发登录成功的问题 by @Lingyan000

- 修复个人页常用功能区域会溢出的问题 by @Lingyan000

- 加载新帖逻辑修复 by @Lingyan000

- 修复 windows 最大化异常问题 by @Lingyan000

- 通知面板显示修复，fix [#160](https://github.com/lingyan000/fluxdo/issues/160) by @Lingyan000


### 🔧 其他

- 🚀 部署优化 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/flatpak-wpe-layer-gnome48-v2...v0.1.56

## [0.1.55] - 2026-03-20


### 🌟 新功能

- 编辑器支持插入模板 by @Lingyan000

- Windows 兼容优化 by @Lingyan000

- 个人页布局优化 by @Lingyan000

- 请求并发控制优化 by @Lingyan000

- 优化 Cookie 同步逻辑 by @Lingyan000

- 提升内置浏览器体验，添加收藏能力，添加下载管理 by @Lingyan000

- 桌面端体验优化 by @Lingyan000

- 优化回复报错提示，close [#155](https://github.com/lingyan000/fluxdo/issues/155) by @Lingyan000

- 帖子详情和只看顶层实现，close [#153](https://github.com/lingyan000/fluxdo/issues/153) by @Lingyan000

- 用户登录失效判断优化 by @Lingyan000

- 过盾体验优化 by @Lingyan000

- 提高 rhttp 适配器稳定性 by @Lingyan000

- DOH 网关模式稳定性修复 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.54...v0.1.55

## [0.1.53] - 2026-03-17


### 🌟 新功能

- 支持邮箱链接登录 by @Lingyan000

- 支持切换字体，ref #152 by @Lingyan000

- AI 服务可跟随应用网络设置，close [#147](https://github.com/lingyan000/fluxdo/issues/147) by @Lingyan000

- 图片批量上传策略优化，close [#151](https://github.com/lingyan000/fluxdo/issues/151) by @Lingyan000

- 更新下载界面优化 by @Lingyan000

- 国际化支持 by @Lingyan000

- RHttp 适配器支持 by @Lingyan000


### 🐛 修复

- CF 验证相关问题修复 by @Lingyan000


### 🔧 其他

- 🚑️ 修复安卓无法启动 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.52...v0.1.53

## [0.1.52] - 2026-03-15


### 🌟 新功能

- 预览弹框可点击进入分类、标签列表 by @Lingyan000

- DOH 功能优化 by @Lingyan000

- 话题内头部信息分类、标签支持跳转，close [#146](https://github.com/lingyan000/fluxdo/issues/146) by @Lingyan000

- 表情面板功能优化 by @Lingyan000


### 🐛 修复

- 模糊剧透问题修复，fix [#150](https://github.com/lingyan000/fluxdo/issues/150) by @Lingyan000

- 修复创建或编辑话题时切换到预览无法发布的问题，fix [#116](https://github.com/lingyan000/fluxdo/issues/116) by @Lingyan000

- 修复 macOS 未声明相册权限导致的闪退，fix [#149](https://github.com/lingyan000/fluxdo/issues/149) by @Lingyan000

- 修复附件无法下载，fix [#141](https://github.com/lingyan000/fluxdo/issues/141) by @Lingyan000

- 修复了一些问题 by @Lingyan000


### 🔧 其他

- 🚀 CI 修复 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.51...v0.1.52

## [0.1.51] - 2026-03-13


### 🌟 新功能

- 表情包支持，感谢 @stevessr by @Lingyan000

- 提升网络请求稳定性 by @Lingyan000

- VPN 自动切换，close [#115](https://github.com/lingyan000/fluxdo/issues/115) by @Lingyan000

- DOH 支持复制地址、编辑，close [#138](https://github.com/lingyan000/fluxdo/issues/138)，close [#100](https://github.com/lingyan000/fluxdo/issues/100) by @Lingyan000

- 更新 doh_proxy by @Lingyan000

- FAB 子按钮支持 by @Lingyan000

- Improve upstream proxy support on android ([#125](https://github.com/lingyan000/fluxdo/pull/125)) by @RiftRays

- 帖子内容优化 by @Lingyan000

- 用户封禁显示，close [#139](https://github.com/lingyan000/fluxdo/issues/139) by @Lingyan000

- 支持图标切换 by @Lingyan000

- 图片批量上传，close [#130](https://github.com/lingyan000/fluxdo/issues/130) by @Lingyan000

- 图片查看器手势优化 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.50...v0.1.51

## [0.1.50] - 2026-03-12


### 🐛 修复

- 修复部分图片资源无法加载 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.49...v0.1.50

## [0.1.49] - 2026-03-12


### 🌟 新功能

- MacOS 图标优化 by @Lingyan000

- 图片链接提取优化 by @Lingyan000

- AI 助手界面优化，close [#136](https://github.com/lingyan000/fluxdo/issues/136) by @Lingyan000

- 帖子通知显示支持 by @Lingyan000


### 📝 文档

- README 更新 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.48...v0.1.49

## [0.1.48] - 2026-03-12


### 🌟 新功能

- 请求策略优化 by @Lingyan000

- 数据管理功能，refs #115 by @Lingyan000

- 优化书签列表显示效果 by @Lingyan000


### 🐛 修复

- 修复一些场景图片加载失效的问题 by @Lingyan000


### 🔧 其他

- 🚀 CI 修复 by @Lingyan000

- 🚀 MacOS 构建支持 by @Lingyan000

- 🚀 Altstore 支持，close [#135](https://github.com/lingyan000/fluxdo/issues/135) by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.47...v0.1.48

## [0.1.47] - 2026-03-11


### 🐛 修复

- 解决部分帖子无法点击查看大图的问题，fix [#134](https://github.com/lingyan000/fluxdo/issues/134) by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.46...v0.1.47

## [0.1.46] - 2026-03-10


### 🌟 新功能

- 优化书签卡片展示，refs #133 by @Lingyan000

- AI 助手导出图片功能，close [#132](https://github.com/lingyan000/fluxdo/issues/132) by @Lingyan000

- 优化回应弹框显示效果 by @Lingyan000

- 稍后阅读浮窗数量角标显示优化 by @Lingyan000

- AI 助手优化，close [#132](https://github.com/lingyan000/fluxdo/issues/132) by @Lingyan000

- 优化部分场景动画效果 by @Lingyan000

- 浮窗位置计算优化 by @Lingyan000

- 支持开关滚动收起导航栏 by @Lingyan000

- 启动页优化，防止一些极端场景卡启动页 by @Lingyan000

- 稍后阅读功能，refs #115 by @Lingyan000

- 书签功能优化，refs #115 by @Lingyan000

- SVG 渲染优化，close [#126](https://github.com/lingyan000/fluxdo/issues/126) by @Lingyan000

- 优化过盾逻辑 by @Lingyan000

- 异形屏横屏适配，close [#110](https://github.com/lingyan000/fluxdo/issues/110) by @Lingyan000

- Token 变更日志 by @Lingyan000

- 更详情的退出日志 by @Lingyan000


### 🐛 修复

- 修复邀请链接显示与限频提示 (#129) ([#129](https://github.com/lingyan000/fluxdo/pull/129)) by @N1nEmAn




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.45...v0.1.46

## [0.1.45] - 2026-03-10


### 🔧 其他

- 🚑️ 修复 CF 过盾异常 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.44...v0.1.45

## [0.1.44] - 2026-03-10


### 🐛 修复

- 修复话题详情到底还会继续触发加载的问题 by @Lingyan000


### 🔧 其他

- 🚑️ 修复 CF 盾后无法进入页面 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.43...v0.1.44

## [0.1.43] - 2026-03-09


### 🌟 新功能

- 一些功能优化 by @Lingyan000

- 元宇宙功能优化 by @Lingyan000

- 网络添加会话代守卫拦截器，提升应用稳定性 by @Lingyan000

- 过盾体验优化 by @Lingyan000


### 🐛 修复

- 修复了一些问题，ref #116 by @Lingyan000


### 🔧 其他

- Add invite links and remember AI model selection (#120) ([#120](https://github.com/lingyan000/fluxdo/pull/120)) by @N1nEmAn




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.42...v0.1.43

## [0.1.42] - 2026-03-07


### 🌟 新功能

- 应用日志功能优化 by @Lingyan000

- 请求相关问题优化 by @Lingyan000


### 🐛 修复

- 修复游客模式调用错误的 MessageBus 接口的问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.41...v0.1.42

## [0.1.41] - 2026-03-06


### 🌟 新功能

- 日志功能优化 by @Lingyan000

- 优化请求策略 by @Lingyan000

- 优化首页 tab 逻辑，避免同时请求 by @Lingyan000

- 请求相关优化 by @Lingyan000

- 网络断开提示 by @Lingyan000

- 优化 Toast 样式 by @Lingyan000

- 优化一些场景的请求 by @Lingyan000


### 🐛 修复

- 修复一些问题 by @Lingyan000

- 修复会通过主域名触发 MessageBus 的问题 by @Lingyan000

- 修复单栏创建话题时没有打开话题详情页面的问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.40...v0.1.41

## [0.1.40] - 2026-03-05


### 🌟 新功能

- 优化请求策略，避免频繁触发站点风控、掉登录等问题，close [#111](https://github.com/lingyan000/fluxdo/issues/111) #93 #75 #84 #60 by @Lingyan000

- 新话题/未读完计数展示 by @Lingyan000

- 优化通知计数自动归零的问题 by @Lingyan000


### 🐛 修复

- 修复话题更新提示功能的一些问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.39...v0.1.40

## [0.1.39] - 2026-03-05


### 🌟 新功能

- 优化话题更新提示和功能 by @Lingyan000

- 排序功能支持，close [#104](https://github.com/lingyan000/fluxdo/issues/104) #70 by @Lingyan000


### 🐛 修复

- 修复热门无法和其他筛选项组合的问题，fix [#107](https://github.com/lingyan000/fluxdo/issues/107) by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.38...v0.1.39

## [0.1.38] - 2026-03-03


### 🌟 新功能

- 应用样式焕新，取消绝大多数场景的卡片边框，更清爽 by @Lingyan000

- 轮播图查看支持 by @Lingyan000

- 文本选择修改为只能选择帖子内容 by @Lingyan000

- 日志集成设备信息，close [#92](https://github.com/lingyan000/fluxdo/issues/92) by @Lingyan000

- 应用日志功能实现 by @Lingyan000

- 首页向上滚动时 FAB 切换为刷新 by @Lingyan000

- 优化用户信息请求策略，回到前台时不再自动请求 by @Lingyan000

- 长按预览显示主贴，close [#98](https://github.com/lingyan000/fluxdo/issues/98) by @Lingyan000

- 优化图片上传功能，gif 不允许压缩 by @Lingyan000

- 优化内置浏览器体验，支持打开应用，close [#102](https://github.com/lingyan000/fluxdo/issues/102) by @Lingyan000

- 标签选择器逻辑优化，close [#103](https://github.com/lingyan000/fluxdo/issues/103) by @Lingyan000

- 优化 MessageBus 逻辑，更新为最新域名 by @Lingyan000

- 支持竖屏锁定 by @Lingyan000

- 集成 Firebase Crashlytics by @Lingyan000

- 优化响应式布局效果 by @Lingyan000

- 边界场景优化 by @Lingyan000

- 话题详情性能优化 by @Lingyan000

- 优化启动速度 by @Lingyan000

- 优化启动服务执行顺序 by @Lingyan000


### 🐛 修复

- 修复一些问题 by @Lingyan000

- 修复一处不影响使用的报错 by @Lingyan000


### 📝 文档

- 更新 README by @Lingyan000

- README 更新 by @Lingyan000


### 🔧 其他

- 🔧 追加 google-services.json by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.37...v0.1.38

## [0.1.37] - 2026-03-02


### 🔧 其他

- 🚑️ 回退 doh_proxy by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.36...v0.1.37

## [0.1.36] - 2026-03-02


### 🌟 新功能

- 网络错误场景优化 by @Lingyan000

- 更新 doh_proxy by @Lingyan000

- 优化一些边界场景的逻辑 by @Lingyan000

- 登录自动填充支持，close [#94](https://github.com/lingyan000/fluxdo/issues/94) by @Lingyan000

- 优化应用基础功能体验 by @Lingyan000

- 登录失效时弹框提示 by @Lingyan000


### 🐛 修复

- 修复首页不松手也会触发吸附显隐的问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.35...v0.1.36

## [0.1.35] - 2026-03-01


### 🌟 新功能

- 折叠帖子的显示，以及用户订阅功能实现 by @Lingyan000

- 混排优化功能优化，解决一些破坏 md 格式的问题 by @Lingyan000

- 元宇宙多卡片合并显示，close [#89](https://github.com/lingyan000/fluxdo/issues/89) by @Lingyan000

- AI 摘要渲染优化 by @Lingyan000


### 🐛 修复

- 修复首次打开更多菜单时打赏选项不显示的问题 by @Lingyan000

- 修复模糊剧透无法揭示的问题 by @Lingyan000


### ⚡ 性能

- ️ 长贴性能优化 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.34...v0.1.35

## [0.1.34] - 2026-02-28


### 🌟 新功能

- AI 助手交互优化，close [#83](https://github.com/lingyan000/fluxdo/issues/83) by @Lingyan000

- 图片缓存优化 by @Lingyan000

- 帖子内容渲染优化 by @Lingyan000

- 发帖审核提示，close [#86](https://github.com/lingyan000/fluxdo/issues/86) by @Lingyan000

- 实现打赏功能 by @Lingyan000

- 优化元宇宙相关功能显示逻辑 by @Lingyan000

- 图片支持长按打开菜单 by @Lingyan000

- DOH 逻辑优化 by @Lingyan000

- 模糊剧透的图片揭示之后可以点击查看大图 by @Lingyan000

- 支持输入楼层跳转，close [#80](https://github.com/lingyan000/fluxdo/issues/80) by @Lingyan000

- 离开 AI 页面时取消输入框焦点，防止返回时键盘意外弹出 by @Lingyan000


### 🐛 修复

- 修复 IOS 的一些异常情况 by @Lingyan000

- 修复贴内话题链接跳转异常问题 by @Lingyan000


### ⚡ 性能

- ️ 部分场景性能优化 by @Lingyan000


### 🔧 其他

- Create LICENSE by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.33...v0.1.34

## [0.1.33] - 2026-02-27


### 🌟 新功能

- 功能优化 by @Lingyan000

- 优化应用稳定性 by @Lingyan000

- 引用回复功能实现 by @Lingyan000

- 优化浏览分类弹框 UI by @Lingyan000

- 通知功能改版 by @Lingyan000

- 优化图片查看页面左右滑动 by @Lingyan000

- 图片查看器手势优化 by @Lingyan000

- DOH 日志完善 by @Lingyan000


### 🐛 修复

- 修复 AI 助手输入框聚焦时，帖子列表页面会弹出键盘的问题 by @Lingyan000

- 修复登录失效问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.32...v0.1.33

## [0.1.32] - 2026-02-26


### 🌟 新功能

- 优化 Cookie 读取逻辑 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.31...v0.1.32

## [0.1.31] - 2026-02-26


### 🌟 新功能

- 优化 AI 助手界面 UI，close [#74](https://github.com/lingyan000/fluxdo/issues/74) by @Lingyan000

- 优化后台通知逻辑 by @Lingyan000

- 通知卡片显示优化 by @Lingyan000

- 优化 MessageBus 代码逻辑 by @Lingyan000

- 优化 messageBus 429 重试逻辑 by @Lingyan000

- 时间显示优化 by @Lingyan000

- 通知列表分页支持 by @Lingyan000


### 🐛 修复

- 修复 IOS 保存图片闪退的问题，fix [#73](https://github.com/lingyan000/fluxdo/issues/73) by @Lingyan000

- 修复一些问题 by @Lingyan000

- 修复某些场景代码块显示异常 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.30...v0.1.31

## [0.1.30] - 2026-02-26


### 🐛 修复

- Cookie 问题修复 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.29...v0.1.30

## [0.1.29] - 2026-02-25


### 🐛 修复

- 修复 ci 异常 by @Lingyan000

- 修复 ios ci 编译异常 by @Lingyan000

- 修复一些问题 by @Lingyan000


### 🔧 其他

- 更新 CHANGELOG.md by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.28...v0.1.29

## [0.1.28] - 2026-02-24


### 🌟 新功能

- 编辑器图片上传前置 by @Lingyan000

- AI 助手集成 by @Lingyan000

- Cookie 同步逻辑优化 by @Lingyan000

- 元宇宙接入 CDK，close [#59](https://github.com/lingyan000/fluxdo/issues/59) by @Lingyan000

- 修复 callout 嵌套异常，fix [#69](https://github.com/lingyan000/fluxdo/issues/69) by @Lingyan000

- 优化图片显示 by @Lingyan000

- 优化图片查看体验 by @Lingyan000

- 图片查看页面显示图片名，close [#65](https://github.com/lingyan000/fluxdo/issues/65) by @Lingyan000

- 退出二次确认，close [#54](https://github.com/lingyan000/fluxdo/issues/54) by @Lingyan000

- 解决楼层数滚不到底的问题。 (#63) ([#63](https://github.com/lingyan000/fluxdo/pull/63)) by @Antman2023

- 优化小白条沉浸效果 by @Lingyan000


### 🐛 修复

- 修复 IOS 后台异常导致的重启 by @Lingyan000

- 修复底栏分享图标和其他图标颜色不一致的问题，fix [#68](https://github.com/lingyan000/fluxdo/issues/68) by @Lingyan000

- 修复模糊剧透显示到未展开 details 的问题，fix [#66](https://github.com/lingyan000/fluxdo/issues/66) by @Lingyan000

- 修复内置代理，webview 不被代理的问题，fix [#62](https://github.com/lingyan000/fluxdo/issues/62) by @Lingyan000


### ⚡ 性能

- ️ 优化内存占用 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.27...v0.1.28

## [0.1.27] - 2026-02-22


### 🌟 新功能

- 添加未浏览筛选项，close [#61](https://github.com/lingyan000/fluxdo/issues/61) by @Lingyan000

- 优化版主操作样式 by @Lingyan000


### 🐛 修复

- 修复表情选择器打开时，点击编辑器状态未切换的问题 by @Lingyan000


### ⚡ 性能

- ️ 缓存查询性能优化 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.26...v0.1.27

## [0.1.26] - 2026-02-22


### 🌟 新功能

- 回应支持查看回应人 by @Lingyan000

- 编辑器功能优化 by @Lingyan000


### 🐛 修复

- 修复进度指示器可能不准确的问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.25...v0.1.26

## [0.1.25] - 2026-02-21


### 🌟 新功能

- 长按预览支持更多页面，并支持快捷分享 by @Lingyan000

- 编辑器支持插入模糊剧透 by @Lingyan000

- 搜索结果包含 AI 结果，close [#52](https://github.com/lingyan000/fluxdo/issues/52) by @Lingyan000

- 话题列表排序持久化，close [#57](https://github.com/lingyan000/fluxdo/issues/57) by @Lingyan000

- 编辑器体验优化 by @Lingyan000

- 添加书签支持话题添加书签，close [#50](https://github.com/lingyan000/fluxdo/issues/50) by @Lingyan000

- 话题卡片更紧凑，并更新预览弹框显示更多信息，close [#58](https://github.com/lingyan000/fluxdo/issues/58) by @Lingyan000

- 优化全局提示效果 by @Lingyan000

- 后台通知优化 by @Lingyan000


### 🐛 修复

- 尝试修复自动混排和输入法自动括号冲突问题 by @Lingyan000

- 修复话题阅读数量不被统计的问题 by @Lingyan000

- 修复首贴不会被销毁的问题 by @Lingyan000

- 尝试修复横屏切换竖屏，布局不更新的问题，fix [#48](https://github.com/lingyan000/fluxdo/issues/48) by @Lingyan000

- 修复 IOS、MACOS 上的一些问题 by @Lingyan000

- 修复 ios 无法使用谷歌登录的问题，fix [#56](https://github.com/lingyan000/fluxdo/issues/56) by @Lingyan000

- 修复小白条沉浸问题，Fixes [#55](https://github.com/lingyan000/fluxdo/issues/55) by @Lingyan000

- 修复回复成功之后会回弹的问题 by @Lingyan000

- 修复我的页面的部分状态表情不显示的问题 by @Lingyan000

- 修复进入话题详情必须滑动才能触发阅读记录的问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.24...v0.1.25

## [0.1.24] - 2026-02-13


### 🌟 新功能

- 优化体验 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.23...v0.1.24

## [0.1.23] - 2026-02-12


### 🐛 修复

- 修复首页卡死 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.22...v0.1.23

## [0.1.22] - 2026-02-12


### 🌟 新功能

- 搜索功能优化 by @Lingyan000

- 用户资料页面优化，fix [#44](https://github.com/lingyan000/fluxdo/issues/44) by @Lingyan000

- 新、未读排序下可以一键已读，close [#42](https://github.com/lingyan000/fluxdo/issues/42) by @Lingyan000

- 优化体验 by @Lingyan000

- 首页焕新，全新的过滤交互，ref #43 by @Lingyan000

- 优化视频播放体验 by @Lingyan000

- 搜索功能优化 by @Lingyan000

- 用户资料页面优化，fix [#44](https://github.com/lingyan000/fluxdo/issues/44) by @Lingyan000

- 新、未读排序下可以一键已读，close [#42](https://github.com/lingyan000/fluxdo/issues/42) by @Lingyan000

- 优化体验 by @Lingyan000

- 首页焕新，全新的过滤交互，ref #43 by @Lingyan000

- 优化视频播放体验 by @Lingyan000


### 🐛 修复

- 修复一些问题 by @Lingyan000

- 修复一些问题 by @Lingyan000


### ♻️ 重构

- 重构图片粘贴实现 by @Lingyan000

- 重构图片粘贴实现 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.21...v0.1.22

## [0.1.21] - 2026-02-11


### 🌟 新功能

- 表情面板键盘切换效果优化 by @Lingyan000

- Connect UI 同步 by @Lingyan000

- 编辑体验优化，支持粘贴图片，refs #42 by @Lingyan000

- 链接确认打开弹框 by @Lingyan000

- 话题预览弹框样式优化 by @Lingyan000

- 生成图片分享功能优化 by @Lingyan000


### 🐛 修复

- 修复表情选择器无法切换 tab by @Lingyan000

- 修复了一些问题 by @Lingyan000

- 修复进度指示器部分场景不更新的问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.20...v0.1.21

## [0.1.19] - 2026-02-09


### 🌟 新功能

- 一些功能优化 by @Lingyan000

- 长贴性能优化 by @Lingyan000

- 新 connect 兼容 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.18...v0.1.19

## [0.1.18] - 2026-02-08


### 🐛 修复

- 转义 Telegram Markdown 特殊字符" by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.17...v0.1.18

## [0.1.17] - 2026-02-08


### 🌟 新功能

- 扫描性能优化 by @Lingyan000

- Code 表格内样式优化 by @Lingyan000

- 话题详情 Bar Actions 优化 by @Lingyan000

- 优化首页顶栏底栏隐藏逻辑，close [#39](https://github.com/lingyan000/fluxdo/issues/39) by @Lingyan000

- 话题内搜索 by @Lingyan000

- 我的书签、我的话题、浏览历史实现搜索功能 by @Lingyan000

- 优化扫描类背景的稳定性 by @Lingyan000

- 分享支持生成分享图片、导出文章功能，close [#38](https://github.com/lingyan000/fluxdo/issues/38) by @Lingyan000

- 帖子卡片显示更多的用户信息，close [#37](https://github.com/lingyan000/fluxdo/issues/37) by @Lingyan000

- Code 标签样式优化 by @Lingyan000


### 🐛 修复

- 修复分块渲染时没显示链接点击数 by @Lingyan000

- 修复搜索分页无效的问题 by @Lingyan000

- 修复 onebox 链接没有走通用链接跳转逻辑，fix [#40](https://github.com/lingyan000/fluxdo/issues/40) by @Lingyan000

- 修复图片高度显示异常 by @Lingyan000

- 修复某些场景提交完成之后不会正确删除草稿 by @Lingyan000

- 修复 image grid 画廊被隔离的问题 by @Lingyan000

- 修复引导页登录之后进入页面卡 loading 的问题 by @Lingyan000


### ♻️ 重构

- 重构 post_item by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.16...v0.1.17

## [0.1.12] - 2026-02-03


### 🌟 新功能

- 内联元素样式优化 by @Lingyan000

- 模糊剧透效果优化 by @Lingyan000

- 提升 iframe 浏览体验 by @Lingyan000

- DeepLink 逻辑优化 by @Lingyan000

- 支持图片网络显示/编辑 by @Lingyan000

- 有序/无序列表显示优化 by @Lingyan000

- 搜索记录排序记忆，Refs #31 by @Lingyan000

- 优化提及、内嵌代码块显示样式 by @Lingyan000

- Iframe 兼容性适配 by @Lingyan000

- 草稿功能体验优化 by @Lingyan000

- 响应式布局优化 by @Lingyan000

- 手动代理，close [#19](https://github.com/lingyan000/fluxdo/issues/19) by @Lingyan000

- 安卓动态图标实现，close [#33](https://github.com/lingyan000/fluxdo/issues/33) by @Lingyan000

- 草稿功能，close [#36](https://github.com/lingyan000/fluxdo/issues/36) by @Lingyan000

- 内容字体大小调节，close [#35](https://github.com/lingyan000/fluxdo/issues/35) by @Lingyan000

- 优化 iframe 实现，close [#34](https://github.com/lingyan000/fluxdo/issues/34) by @Lingyan000

- 内嵌网页版编辑个人信息，close [#27](https://github.com/lingyan000/fluxdo/issues/27) by @Lingyan000

- 页面错误提示优化 by @Lingyan000

- 支持应用链接，close [#26](https://github.com/lingyan000/fluxdo/issues/26) by @Lingyan000

- 头像显示优化 by @Lingyan000

- 链接点击数优化 by @Lingyan000

- X 卡片样式优化 by @Lingyan000

- 话题筛选功能优化，close [#29](https://github.com/lingyan000/fluxdo/issues/29) by @Lingyan000

- 应用内更新，close [#25](https://github.com/lingyan000/fluxdo/issues/25) by @Lingyan000

- 标签样式更新 by @Lingyan000

- 通知列表 emoji 显示 by @Lingyan000

- 偏好设置提供外部链接使用内置浏览器开关 by @Lingyan000

- 页面 loading 统一使用骨架屏 by @Lingyan000


### 🐛 修复

- 修复话题详情浅色模式骨架屏显示问题 by @Lingyan000

- 修复回应列表不能加载更多 by @Lingyan000

- 修复部分场景话题详情无法向下加载 by @Lingyan000

- 修复无法话题浏览器打开功能失效 by @Lingyan000

- 修复回应列表不能加载更多 by @Lingyan000

- 修复话题详情页面异常场景循环构建的问题 by @Lingyan000

- 修复部分场景跳转白屏问题 by @Lingyan000


### ⚡ 性能

- ️ 提升话题详情页滑动流畅性 by @Lingyan000


### ♻️ 重构

- 重构话题详情代码 by @Lingyan000

- 分页加载统一管理，fix [#27](https://github.com/lingyan000/fluxdo/issues/27) by @Lingyan000

- 通知列表标题优先展示纯文本，fix [#30](https://github.com/lingyan000/fluxdo/issues/30) by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.11...v0.1.12

## [0.1.11] - 2026-02-02


### 🌟 新功能

- Callout 显示优化 by @Lingyan000

- 话题头部排版优化 by @Lingyan000

- 首页底栏顶栏显示隐藏优化 by @Lingyan000

- 相关链接显示 by @Lingyan000

- 恢复完整的 pangu，提供降标安全保护，close [#18](https://github.com/lingyan000/fluxdo/issues/18) by @Lingyan000

- 切图体验优化 by @Lingyan000

- 搜索记录显示，错误消息处理，fix 23，close [#24](https://github.com/lingyan000/fluxdo/issues/24) by @Lingyan000

- 排版优化简化 by @Lingyan000

- 构建 ipa by @Lingyan000


### 🐛 修复

- 修复投票不显示查看结果按钮，fix [#13](https://github.com/lingyan000/fluxdo/issues/13) by @Lingyan000

- Tag 兼容补充 by @Lingyan000


### ⚡ 性能

- ️ 提升滑动流畅度 by @Lingyan000


### ♻️ 重构

- DiscourseService 重构 by @Lingyan000

- 代码警告消除 by @Lingyan000


### 🔧 其他

- CI 修复 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.10...v0.1.11

## [0.1.10] - 2026-02-02


### 🌟 新功能

- 图片查看器图片过渡显示优化 by @Lingyan000

- 底栏滑动自动隐藏 by @Lingyan000

- 骨架屏显示优化 by @Lingyan000

- 长按预览功能 by @Lingyan000


### 🐛 修复

- 修复话题详情嵌套视图滚动会显示隐藏底栏的问题 by @Lingyan000


### 🔧 其他

- 🚑️ 兼容新的 api 结构，解决无法显示话题详情的问题（fix [#20](https://github.com/lingyan000/fluxdo/issues/20)） by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.9...v0.1.10

## [0.1.9] - 2026-02-01


### 🌟 新功能

- 匿名分享功能实现，(close [#15](https://github.com/lingyan000/fluxdo/issues/15)) by @Lingyan000

- 话题编辑功能，(close [#17](https://github.com/lingyan000/fluxdo/issues/17)) by @Lingyan000

- 支持混排优化，(close [#16](https://github.com/lingyan000/fluxdo/issues/16)) by @Lingyan000

- 修改回复主贴为等同回复话题，(close [#14](https://github.com/lingyan000/fluxdo/issues/14)) by @Lingyan000

- 支持删除线编辑，(close [#10](https://github.com/lingyan000/fluxdo/issues/10)) by @Lingyan000

- 时间解析优化，(fix [#10](https://github.com/lingyan000/fluxdo/issues/10)) by @Lingyan000

- 兼容聊天记录引用卡片 by @Lingyan000

- 登录登出体验优化 by @Lingyan000

- 采用更真实的设备 ua by @Lingyan000

- 图片查看优化 by @Lingyan000

- 公式内容显示支持 by @Lingyan000

- 图片上传体验优化，(close [#8](https://github.com/lingyan000/fluxdo/issues/8)) by @Lingyan000

- 帖子删除功能，(close [#6](https://github.com/lingyan000/fluxdo/issues/6)) by @Lingyan000

- 快问快答话题兼容 by @Lingyan000

- 优化图片查看页面状态栏显示 by @Lingyan000

- 优化过盾流程，仅不影响操作的放到后台过盾，并在网络设置中支持手动过盾 by @Lingyan000


### 🐛 修复

- 话题详情页面 bar 背景颜色切换错误修复 by @Lingyan000

- 修复 LDC 余额显示错误，(fix [#12](https://github.com/lingyan000/fluxdo/issues/12)) by @Lingyan000

- 修复相对路径图片不加载的问题，(fix [#3](https://github.com/lingyan000/fluxdo/issues/3)) by @Lingyan000


### 📝 文档

- 添加项目提示词 by @Lingyan000


### 📦 依赖更新

- ️ 依赖更新 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.8...v0.1.9

## [0.1.8] - 2026-01-31


### 🌟 新功能

- 添加 CIRA Canadian Shield 为内置 DOH 服务，（close [#5](https://github.com/lingyan000/fluxdo/issues/5)） by @Lingyan000

- 热门回复/只看题主体验优化 by @Lingyan000

- 大屏显示优化 by @Lingyan000


### 🔧 其他

- 🚑️ CF 过盾体验优化，解决启动时遇到盾会无法启动的问题 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.7...v0.1.8

## [0.1.7] - 2026-01-30


### 🌟 新功能

- UA 修改静态值，修复无法使用谷歌登录 by @Lingyan000

- 代码块显示优化 by @Lingyan000

- 只看题主功能实现 by @Lingyan000


### 🐛 修复

- 修复发送提示不会自动消失，(fixes [#2](https://github.com/lingyan000/fluxdo/issues/2)) by @Lingyan000

- 跳转问题修复 by @Lingyan000

- Mac 构建修复 by @Lingyan000


### ⚡ 性能

- ️ CF 过盾优化与日志导出 by @Lingyan000

- ️ 优化大屏使用体验 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.6...v0.1.7

## [0.1.6] - 2026-01-29


### 🌟 新功能

- 大图查看支持隐藏功能按钮、状态栏 by @Lingyan000

- 贴内图片支持分享 by @Lingyan000

- 优化大图查看体验 by @Lingyan000

- 用户资料页面头像支持大图查看 by @Lingyan000

- 优化提及块样式 by @Lingyan000

- 热门回复功能 by @Lingyan000

- 显示题主[主]，本人[我]的标识 by @Lingyan000


### 🐛 修复

- 修复分享完成后不能回到当前应用的问题 by @Lingyan000

- Onebox 显示优化 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.5...v0.1.6

## [0.1.5] - 2026-01-28


### 🌟 新功能

- 新的代码高亮实现 by @Lingyan000

- Bar 点击标题展开 header by @Lingyan000

- 追踪链接点击 by @Lingyan000

- OneBox 更多类型展示 by @Lingyan000

- 话题订阅功能 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.4...v0.1.5

## [0.1.4] - 2026-01-27


### 🌟 新功能

- 支持帖子编辑功能和编辑时支持提及（@触发） by @Lingyan000


### 🐛 修复

- 修复话题投票时会直接刷新整个详情的问题 by @Lingyan000

- 修复回到顶部概率触发刷新 by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.3...v0.1.4

## [0.1.3] - 2026-01-26


### 🌟 新功能

- Add PreloadedDataService for efficient initial data loading and configure Android build with ABI filtering. by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.2...v0.1.3

## [0.1.2] - 2026-01-25


### 🌟 新功能

- Implement topic detail page with scroll management, post display, and visibility tracking. by @Lingyan000

- Add Discourse HTML content rendering with custom builders for various elements, including quote cards. by @Lingyan000

- Implement Discourse poll rendering and voting, and configure Android build with signing and desugaring. by @Lingyan000

- Add user profile page with login/logout, user settings, and initial Android build configuration. by @Lingyan000

- Implement topic detail page with dynamic post loading, scrolling, and user activity tracking. by @Lingyan000

- Implement core Discourse API service and topic detail page, including authentication, network handling, and screen tracking. by @Lingyan000

- Initialize Android build configuration and Flutter app entry point with service setup, theming, and localization. by @Lingyan000

- Implement topic creation flow with floating action button, navigation, and list refresh. by @Lingyan000

- Implement topic detail page with bi-directional post loading and new reply updates. by @Lingyan000

- Add GitHub Actions workflow for automated Android build, release, and changelog generation, including supporting scripts. by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.1...v0.1.2

## [0.1.1] - 2026-01-25


### 🌟 新功能

- Implement comprehensive CI/CD pipeline for Android builds, including Rust DOH proxy compilation, artifact generation, changelog, and release automation. by @Lingyan000




**Full Changelog**: https://github.com/lingyan000/fluxdo/compare/v0.1.0...v0.1.1

## [0.1.0] - 2026-01-24


### 🔧 其他

- Mvp by @Lingyan000




