/// 地址栏输入归一化。
///
/// 浏览器地址栏要同时处理三种输入：
/// - 完整 URL（`https://example.com/a`）
/// - 省略 scheme 的域名（`example.com`、`localhost:3000`）
/// - 搜索词（`flutter webview`）
class BrowserUrl {
  BrowserUrl._();

  /// 默认搜索。Bing 在国内可直连，且不像 Google 那样需要额外网络条件。
  static const String searchTemplate = 'https://www.bing.com/search?q={query}';

  static final RegExp _schemePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:');

  /// 把地址栏输入变成可加载的 URL；空输入返回空字符串。
  static String normalize(String raw, {String template = searchTemplate}) {
    final value = raw.trim();
    if (value.isEmpty) return '';

    if (isWebUrl(value)) return value;
    if (value == 'about:blank') return value;

    // 先识别主机与端口；不能把 localhost:3000 当成 scheme。
    if (!RegExp(r'\s').hasMatch(value) && !value.contains('://')) {
      final candidate = value.startsWith('//')
          ? 'https:$value'
          : 'https://$value';
      final uri = Uri.tryParse(candidate);
      if (uri != null && uri.userInfo.isEmpty && isWebUrl(candidate)) {
        final host = uri.host.toLowerCase();
        final octets = host.split('.').map(int.tryParse).toList();
        final ipv4 =
            octets.length == 4 &&
            octets.every((part) => part != null && part >= 0 && part <= 255);
        final privateIpv4 =
            ipv4 &&
            (octets[0] == 127 ||
                octets[0] == 10 ||
                (octets[0] == 192 && octets[1] == 168) ||
                (octets[0] == 172 && octets[1]! >= 16 && octets[1]! <= 31));
        final local =
            host == 'localhost' ||
            host.endsWith('.localhost') ||
            privateIpv4 ||
            host == '::1' ||
            host == '[::1]';
        if (local || host.contains('.') || host.contains(':')) {
          return local ? uri.replace(scheme: 'http').toString() : candidate;
        }
      }
    }
    // 地址栏只加载网页；应用协议由网页内的确认入口处理。
    if (_schemePattern.hasMatch(value)) return '';

    return template.replaceFirst('{query}', Uri.encodeQueryComponent(value));
  }

  /// 显示用 host；解析失败时回退到原串。
  static String hostOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return uri.host;
  }

  static bool isWebUrl(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty &&
        !RegExp(r'\s').hasMatch(uri.host) &&
        !uri.host.contains('%');
  }
}
