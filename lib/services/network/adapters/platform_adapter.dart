import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';

import '../../../constants.dart';
import '../doh/network_settings_service.dart';
import '../proxy/proxy_settings_service.dart';
import '../rhttp/rhttp_settings_service.dart';
import '../system_proxy_service.dart';
import '../flux_request_spec.dart';
import '../vpn_auto_toggle_service.dart';
import '../webview/webview_adapter_settings_service.dart';
import 'adapter_log_metadata.dart';
import 'network_http_adapter.dart';
import '../../../l10n/s.dart';
import 'rhttp_adapter.dart';
import 'webview_http_adapter.dart';

/// 当前使用的适配器类型
enum AdapterType {
  webview, // WebView 适配器（仅 Windows 显式兜底）
  native, // Dart IO 适配器（dart:io HttpClient 直连）
  network, // Network 适配器（通过代理）
  rhttp, // rhttp 引擎（Rust reqwest）
}

/// 当前适配器生效的原因（用于 UI 解释"为什么是这个引擎"）
enum AdapterReason {
  rhttp, // rhttp 已启用且满足使用条件
  gateway, // DoH 直连模式（Native + URL 改写到本地代理）
  proxy, // 本地代理（MITM）转发
  native, // 默认直连
}

/// 当前生效的适配器及其原因
class EffectiveAdapter {
  const EffectiveAdapter(this.type, this.reason);

  final AdapterType type;
  final AdapterReason reason;
}

/// 全局变量：记录当前使用的适配器类型
AdapterType? _currentAdapterType;

/// 获取当前使用的适配器类型
AdapterType? getCurrentAdapterType() => _currentAdapterType;

AdapterType? tryParseAdapterType(String? value) {
  if (value == null || value.isEmpty) {
    return null;
  }
  for (final type in AdapterType.values) {
    if (type.name == value) {
      return type;
    }
  }
  return null;
}

/// 获取适配器类型的显示名称
String getAdapterDisplayName(AdapterType type) {
  switch (type) {
    case AdapterType.webview:
      return S.current.network_adapterWebView;
    case AdapterType.native:
      if (Platform.isAndroid) {
        return S.current.network_adapterNativeAndroid;
      }
      if (Platform.isIOS || Platform.isMacOS) {
        return S.current.network_adapterNativeIos;
      }
      return _getDesktopIoAdapterDisplayName();
    case AdapterType.network:
      return S.current.network_adapterNetwork;
    case AdapterType.rhttp:
      return S.current.network_adapterRhttp;
  }
}

/// 创建一个 HttpClientAdapter，用于外部服务（如 AI 请求）复用应用网络配置
HttpClientAdapter createExternalHttpAdapter() {
  final settings = NetworkSettingsService.instance;
  final proxySettings = ProxySettingsService.instance;
  final rhttpSettings = RhttpSettingsService.instance;

  final adapter = _DynamicAdapter(settings, proxySettings, rhttpSettings);
  return _GatewayAdapterWrapper(adapter);
}

/// 配置平台适配器
void configurePlatformAdapter(Dio dio, {bool preferWebViewFallback = false}) {
  final settings = NetworkSettingsService.instance;
  final proxySettings = ProxySettingsService.instance;
  final rhttpSettings = RhttpSettingsService.instance;

  if (Platform.isWindows && preferWebViewFallback) {
    configureWebViewFallbackAdapter(dio);
    return;
  }

  // 所有平台默认使用主链路动态适配；
  // 主链路为 Dio IO 适配器，WebView 仅保留显式兜底入口。
  dio.httpClientAdapter = _DynamicAdapter(
    settings,
    proxySettings,
    rhttpSettings,
  );
  _currentAdapterType = _resolveAdapterType(
    settings,
    proxySettings,
    rhttpSettings,
  );

  // Gateway 包装：在传输层透明改写 URL 到 localhost 代理
  // 所有拦截器始终看到原始 URL，避免 cookie 域名不匹配等问题
  dio.httpClientAdapter = _GatewayAdapterWrapper(dio.httpClientAdapter);
}

/// 配置 WebView 适配器（仅 Windows 显式兜底）
void configureWebViewFallbackAdapter(Dio dio) {
  _configureWebViewAdapter(dio);
  _currentAdapterType = AdapterType.webview;
}

/// 配置 WebView 适配器
void _configureWebViewAdapter(Dio dio) {
  final adapter = WebViewHttpAdapter();
  dio.httpClientAdapter = adapter;
  adapter
      .initialize()
      .then((_) {
        debugPrint('[DIO] Using WebViewHttpAdapter as Windows fallback');
      })
      .catchError((e) {
        debugPrint('[DIO] WebViewHttpAdapter init failed: $e');
      });
}

AdapterType _resolveAdapterType(
  NetworkSettingsService settings,
  ProxySettingsService proxySettings,
  RhttpSettingsService rhttpSettings,
) {
  return _resolveEffective(settings, proxySettings, rhttpSettings).type;
}

AdapterType _resolveAdapterTypeForRequest(
  RequestOptions options,
  NetworkSettingsService settings,
  ProxySettingsService proxySettings,
  RhttpSettingsService rhttpSettings,
) {
  return _resolveEffective(
    settings,
    proxySettings,
    rhttpSettings,
    requestOptions: options,
  ).type;
}

/// 实时解析当前生效的适配器及原因（UI 单一数据源）。
///
/// 不依赖请求触发，读取各 service 当前状态即时推算，
/// 与 [_DynamicAdapter] 每次请求时的判断完全同源。
EffectiveAdapter resolveEffectiveAdapter() {
  return _resolveEffective(
    NetworkSettingsService.instance,
    ProxySettingsService.instance,
    RhttpSettingsService.instance,
  );
}

EffectiveAdapter _resolveEffective(
  NetworkSettingsService settings,
  ProxySettingsService proxySettings,
  RhttpSettingsService rhttpSettings, {
  RequestOptions? requestOptions,
}) {
  // rhttp 优先（满足条件时）
  if (rhttpSettings.shouldUseRhttp(settings.current, proxySettings.current) &&
      (requestOptions == null || requestAllowsRhttpAdapter(requestOptions))) {
    return const EffectiveAdapter(AdapterType.rhttp, AdapterReason.rhttp);
  }
  // Gateway 模式：Dart IO 直连 + 拦截器改写 URL 到 localhost 代理
  // 出站（优选、ECH、浏览器指纹）都在 Rust 网关里；加速关着时安卓的网关只管浏览器指纹
  if (settings.routesAppThroughGateway) {
    return const EffectiveAdapter(AdapterType.native, AdapterReason.gateway);
  }
  // MITM 代理模式（gateway 不可用时的 fallback）
  if (settings.shouldRunLocalProxy) {
    return const EffectiveAdapter(AdapterType.network, AdapterReason.proxy);
  }
  return const EffectiveAdapter(AdapterType.native, AdapterReason.native);
}

@visibleForTesting
bool requestAllowsRhttpAdapter(RequestOptions options) {
  return !options.spec.skipRhttpAdapter;
}

/// 创建 Dart IO 适配器（dart:io HttpClient）。
///
/// Android 下默认链路是 gateway 模式：请求被改写成明文 HTTP 送到 127.0.0.1
/// 的 Rust 网关，TLS 在 Rust 侧完成，这里只需要一个可靠的本地 HTTP 客户端。
HttpClientAdapter _createNativeAdapter() {
  debugPrint('[DIO] Dynamic adapter -> IOHttpClientAdapter');
  // 与 RhttpAdapter 一致:跟随系统代理（目前仅 Windows 实现，其它平台恒为
  // null 即直连），保持与 WebView 同一出口（cf_clearance 绑 IP，出口不一致
  // 会导致 CF 验证无限循环）。findProxy 每个请求求值，代理开关变化即时生效。
  return IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient();
      client.findProxy = (uri) {
        // Gateway 模式会把 https URL 改写为明文 http 指向本地 DoH 网关
        // (127.0.0.1:port)。这类回环请求绝不能再进系统代理,否则明文
        // HTTP 会被代理直接送到 CF,触发 Always-Use-HTTPS 301 死循环。
        if (_isLoopbackHost(uri.host)) return 'DIRECT';
        final proxy = SystemProxyService.instance.effectiveProxyUrl;
        if (proxy == null) return 'DIRECT';
        final u = Uri.tryParse(proxy);
        // dart:io HttpClient 不支持 SOCKS 代理,该场景保持直连。
        if (u == null || u.scheme.startsWith('socks')) return 'DIRECT';
        return 'PROXY ${u.host}:${u.port}';
      };
      return client;
    },
  );
}

/// 回环地址判定:本地网关/本地代理的请求必须直连,不跟随系统代理。
bool _isLoopbackHost(String host) {
  if (host == 'localhost') return true;
  final address = InternetAddress.tryParse(host);
  return address?.isLoopback ?? false;
}

/// Gateway 适配器包装器：在传输层透明改写 URL
///
/// 将 HTTPS 请求改写为 HTTP 指向 localhost gateway 代理，
/// 消除 MITM 双重 TLS 开销。改写仅在 `fetch()` 调用期间生效，
/// 结束后立即恢复原始 URL，确保所有拦截器始终看到原始 URL。
///
/// 这解决了在拦截器链中改写 URL 导致的根本问题：
/// Cookie 管理器按 localhost 域名存取 cookie，
/// 重试拦截器拿到被改写的 localhost URL 等。
class _GatewayAdapterWrapper implements HttpClientAdapter {
  _GatewayAdapterWrapper(this._inner) {
    WebViewAdapterSettingsService.instance.effectiveNotifier.addListener(
      _handleWebViewSettingChanged,
    );
  }

  final HttpClientAdapter _inner;
  WebViewHttpAdapter? _webViewAdapter;

  WebViewHttpAdapter _getWebViewAdapter() {
    return _webViewAdapter ??= WebViewHttpAdapter();
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    // WebView 适配器：主域名 API 请求走 WebView 内核（真正的浏览器 TLS 指纹）
    if (_shouldUseWebView(options)) {
      return _getWebViewAdapter().fetch(options, requestStream, cancelFuture);
    }

    final settings = NetworkSettingsService.instance;
    final uri = options.uri;
    final proxySettings = ProxySettingsService.instance;
    final rhttpSettings = RhttpSettingsService.instance;

    // rhttp 直连时保留原始 HTTPS URL；显式旁路 rhttp 的请求
    // 仍需要在 gateway 模式下改写到本地代理。
    final shouldUseRhttp =
        rhttpSettings.shouldUseRhttp(settings.current, proxySettings.current) &&
        requestAllowsRhttpAdapter(options);

    if (!shouldUseRhttp && settings.routesAppThroughGateway) {
      final port = settings.current.proxyPort;
      if (port != null && uri.scheme == 'https') {
        final restore = applyGatewayRewrite(options, uri, port);
        try {
          final body = await _inner.fetch(options, requestStream, cancelFuture);
          // 连本机网关本身失败（抛错）不算论坛连不上，只看网关回的结果
          _reportForumTransport(uri, viaGateway: true, body: body);
          return body;
        } finally {
          // 恢复原始 URL，确保拦截器响应链始终看到原始域名
          restore();
        }
      }
    }

    try {
      final body = await _inner.fetch(options, requestStream, cancelFuture);
      _reportForumTransport(uri, viaGateway: false, body: body);
      return body;
    } catch (e) {
      _reportForumTransport(uri, viaGateway: false, error: e);
      rethrow;
    }
  }

  /// 论坛请求在连接层的结果交给「VPN 让路」：让路期间一直连不上就恢复加速
  void _reportForumTransport(
    Uri uri, {
    required bool viaGateway,
    ResponseBody? body,
    Object? error,
  }) {
    if (!isForumHost(uri.host)) return;
    final reachable = forumReachabilityOf(
      viaGateway: viaGateway,
      body: body,
      error: error,
    );
    if (reachable == null) return;
    VpnAutoToggleService.instance.reportForumTransport(
      reachable: reachable,
      detail: reachable
          ? null
          : _clipDetail(
              body != null ? _gatewayErrorText(body) : error.toString(),
            ),
    );
  }

  @override
  void close({bool force = false}) {
    WebViewAdapterSettingsService.instance.effectiveNotifier.removeListener(
      _handleWebViewSettingChanged,
    );
    _webViewAdapter?.close(force: force);
    _webViewAdapter = null;
    _inner.close(force: force);
  }

  void _handleWebViewSettingChanged() {
    if (WebViewAdapterSettingsService.instance.effectiveEnabled) {
      return;
    }
    _webViewAdapter?.disposeWhenIdle();
  }

  bool _shouldUseWebView(RequestOptions options) {
    if (!WebViewAdapterSettingsService.instance.effectiveEnabled) {
      return false;
    }
    return requestCanUseWebViewAdapter(options);
  }
}

/// 计算网关改写后的请求 URL（明文 HTTP 指向本机网关）。
///
/// [original] 是改写前的原始 URI：path 原样带过来，查询串用 `uri.query`
/// （已是编码后的形式），避免二次编码或丢参数。
@visibleForTesting
String gatewayUrlForRequest(Uri original, int port) {
  return Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: port,
    path: original.path,
    query: original.query.isEmpty ? null : original.query,
    fragment: original.fragment.isEmpty ? null : original.fragment,
  ).toString();
}

/// 把请求改写成指向本机网关，返回还原函数（在 `finally` 里调用）。
///
/// 关键：写回的 path 里**已经带着编码后的查询串**，而 Dio 的
/// `RequestOptions.uri` 还会把 `queryParameters` 再拼一次（见
/// third_party/dio/lib/src/options.dart 的 `uri` getter），所以必须在这里
/// 临时清空 `queryParameters` 并在还原时放回去；否则网关模式下论坛搜索/分页
/// 会变成 `?q=a&q=a`、分页参数翻倍（重复参数）。
@visibleForTesting
void Function() applyGatewayRewrite(
  RequestOptions options,
  Uri original,
  int port,
) {
  final savedBaseUrl = options.baseUrl;
  final savedPath = options.path;
  final savedQueryParameters = options.queryParameters;
  final savedHost = options.headers['Host'];

  // Host 必须带上非默认端口：网关按 Host 头决定上游 host:port，只写
  // 域名会把 https://host:8443 的请求打到 443。
  options.headers['Host'] = original.port == 443
      ? original.host
      : '${original.host}:${original.port}';
  options.baseUrl = '';
  options.path = gatewayUrlForRequest(original, port);
  options.queryParameters = const <String, dynamic>{};

  return () {
    options.baseUrl = savedBaseUrl;
    options.path = savedPath;
    options.queryParameters = savedQueryParameters;
    if (savedHost != null) {
      options.headers['Host'] = savedHost;
    } else {
      options.headers.remove('Host');
    }
  };
}

/// 论坛的主域或子域（本仓单站点：AppConstants.baseUrl）
@visibleForTesting
bool isForumHost(String host) {
  final normalized = host.toLowerCase();
  final siteHost = Uri.parse(AppConstants.baseUrl).host.toLowerCase();
  return normalized == siteHost || normalized.endsWith('.$siteHost');
}

/// 网关自己回的错误响应带的头（Rust 网关 9efbcc6 起）
const String gatewayErrorHeader = 'x-cfluxdo-gateway-error';

/// 论坛请求在连接层通没通（给「VPN 让路时一直连不上就恢复加速」用）：
/// - 拿到任何 HTTP 响应（含挑战 403、源站 5xx）→ 通；
/// - 本机网关回的 502（带网关错误头）→ 网关连不上论坛；
/// - 不经网关时连接出错 / 连接超时 / 握手失败 / 证书不对（DNS 被污染）→ 连不上；
/// 其余（取消、读超时、网关自己的 4xx、连本机网关本身失败）返回 null，不算数
@visibleForTesting
bool? forumReachabilityOf({
  required bool viaGateway,
  ResponseBody? body,
  Object? error,
}) {
  if (body != null) {
    if (viaGateway && _gatewayErrorText(body) != null) {
      return body.statusCode == 502 ? false : null;
    }
    return true;
  }
  if (viaGateway) return null;
  if (error is DioException) {
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.connectionError ||
      DioExceptionType.badCertificate => false,
      DioExceptionType.unknown => error.error is IOException ? false : null,
      _ => null,
    };
  }
  return error is IOException ? false : null;
}

/// 网关错误头的值（网关自己回的错误才有）
String? _gatewayErrorText(ResponseBody body) {
  for (final entry in body.headers.entries) {
    if (entry.key.toLowerCase() == gatewayErrorHeader) {
      return entry.value.isEmpty ? '' : entry.value.first;
    }
  }
  return null;
}

String _clipDetail(String? text) {
  final value = (text ?? '').trim();
  return value.length > 200 ? value.substring(0, 200) : value;
}

/// 判断请求本身是否能由 WebView 适配器承载，不考虑当前兼容模式开关。
/// 用于 CF 恢复在弹出兼容提示前确认该请求确实可以被浏览器网络栈接管。
bool requestCanUseWebViewAdapter(RequestOptions options) {
  final uri = options.uri;
  if (options.spec.skipWebViewAdapter) {
    return false;
  }
  // CF 的 /cdn-cgi/ 端点(challenge-platform 等)必须走原生栈,
  // 不能被 WebView 适配器接管。
  if (uri.path.startsWith('/cdn-cgi/')) {
    return false;
  }

  final resourceKind = options.extra[WebViewHttpAdapter.resourceKindExtraKey]
      ?.toString();
  final method = options.method.toUpperCase();
  final isBinaryResponse =
      options.responseType == ResponseType.stream ||
      options.responseType == ResponseType.bytes;

  // 当前 WebView fetch 运行在 linux.do origin；跨域图片即使浏览器能显示，
  // JS 也不能读取响应字节。图片流仅允许同源请求，其它 stream 请求
  //（MessageBus、下载等）仍不走 WebView。
  if (resourceKind == WebViewHttpAdapter.resourceKindImage) {
    return (method == 'GET' || method == 'HEAD') &&
        isBinaryResponse &&
        WebViewAdapterSettingsService.instance.canUseWebView(uri);
  }

  if (!WebViewAdapterSettingsService.instance.canUseWebView(uri)) {
    return false;
  }
  if (isBinaryResponse) {
    return false;
  }

  final accept = _requestHeaderValue(options.headers, 'Accept').toLowerCase();
  final requestedWith = _requestHeaderValue(
    options.headers,
    'X-Requested-With',
  );
  final explicitlyHtml =
      accept.contains('text/html') || accept.contains('application/xhtml+xml');
  if (explicitlyHtml) {
    return false;
  }
  final apiLikeGet =
      requestedWith == 'XMLHttpRequest' ||
      uri.path.endsWith('.json') ||
      accept.contains('application/json') ||
      accept.contains('text/javascript');
  if ((method == 'GET' || method == 'HEAD') && !apiLikeGet) {
    return false;
  }

  return method == 'GET' ||
      method == 'HEAD' ||
      method == 'POST' ||
      method == 'PUT' ||
      method == 'PATCH' ||
      method == 'DELETE';
}

String _requestHeaderValue(Map<String, dynamic> headers, String name) {
  for (final entry in headers.entries) {
    if (entry.key.toString().toLowerCase() == name.toLowerCase()) {
      return _requestHeaderValueToString(entry.value);
    }
  }
  return '';
}

String _requestHeaderValueToString(Object? value) {
  if (value == null) return '';
  if (value is Iterable) {
    return value
        .where((e) => e != null)
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .join(', ');
  }
  return value.toString().trim();
}

/// 动态适配器：每次请求时根据设置 version 变化自动切换底层适配器
///
/// 在 rhttp ↔ network ↔ native（Dart IO）之间切换。
class _DynamicAdapter implements HttpClientAdapter {
  _DynamicAdapter(this._settings, this._proxySettings, this._rhttpSettings);

  final NetworkSettingsService _settings;
  final ProxySettingsService _proxySettings;
  final RhttpSettingsService _rhttpSettings;

  final Map<AdapterType, HttpClientAdapter> _delegates = {};
  int _settingsVersion = -1;
  int _proxyVersion = -1;
  int _rhttpVersion = -1;
  bool _closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    if (_closed) {
      throw StateError(
        "Can't establish connection after the adapter was closed.",
      );
    }
    final desiredType = _resolveAdapterTypeForRequest(
      options,
      _settings,
      _proxySettings,
      _rhttpSettings,
    );
    final delegate = _ensureDelegate(desiredType);
    setRequestAdapterLogName(options, desiredType.name);
    _currentAdapterType = desiredType;
    return delegate.fetch(options, requestStream, cancelFuture);
  }

  HttpClientAdapter _ensureDelegate(AdapterType desiredType) {
    final settingsVersion = _settings.version;
    final proxyVersion = _proxySettings.version;
    final rhttpVersion = _rhttpSettings.version;

    final configChanged =
        _settingsVersion != settingsVersion ||
        _proxyVersion != proxyVersion ||
        _rhttpVersion != rhttpVersion;

    if (configChanged) {
      // 不要强杀旧 delegate，避免进行中的 rhttp 请求触发 native 崩溃。
      for (final delegate in _delegates.values) {
        delegate.close(force: false);
      }
      _delegates.clear();
    }

    final existing = _delegates[desiredType];
    if (existing != null) {
      return existing;
    }

    final delegate = switch (desiredType) {
      AdapterType.webview => WebViewHttpAdapter(),
      AdapterType.rhttp => RhttpAdapter(_settings, _proxySettings),
      AdapterType.network => NetworkHttpAdapter(_settings, _proxySettings),
      AdapterType.native => _createNativeAdapter(),
    };

    switch (desiredType) {
      case AdapterType.webview:
        debugPrint('[DIO] Dynamic adapter -> WebViewHttpAdapter');
      case AdapterType.rhttp:
        debugPrint('[DIO] Dynamic adapter -> RhttpAdapter');
      case AdapterType.network:
        debugPrint('[DIO] Dynamic adapter -> NetworkHttpAdapter');
      case AdapterType.native:
        break;
    }

    _settingsVersion = settingsVersion;
    _proxyVersion = proxyVersion;
    _rhttpVersion = rhttpVersion;
    _delegates[desiredType] = delegate;
    return delegate;
  }

  @override
  void close({bool force = false}) {
    _closed = true;
    for (final delegate in _delegates.values) {
      delegate.close(force: force);
    }
    _delegates.clear();
  }
}

String _getDesktopIoAdapterDisplayName() {
  final localeName = S.current.localeName.toLowerCase();
  if (localeName.startsWith('zh_hk')) {
    return 'Dio IO 適配器';
  }
  if (localeName.startsWith('zh_tw')) {
    return 'Dio IO 介面卡';
  }
  if (localeName.startsWith('zh')) {
    return 'Dio IO 适配器';
  }
  return 'Dio IO adapter';
}
