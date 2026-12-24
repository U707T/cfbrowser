import 'dart:io';

/// DoH 服务器表单可能出现的校验问题。
///
/// 服务层只返回问题类型，文案由页面按当前语言映射，避免把中文写进服务。
enum DohValidationIssue {
  required,
  urlMustHttps,
  urlInvalid,
  urlDuplicate,
  ipInvalid,
}

/// 把 DoH 地址转成用于比较是否重复的规范形式。
///
/// 只做不影响请求语义的归一化：协议和主机名小写、去掉默认 443 端口、
/// 去掉末尾的 `/` 和 fragment。路径与查询参数保持原样。
String canonicalDohServerUrl(String raw) {
  final trimmed = raw.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
    return trimmed;
  }

  var path = uri.path;
  if (path.isEmpty) {
    path = '/';
  }
  while (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }

  final port = uri.hasPort && uri.port != 443 ? uri.port : null;
  return Uri(
    scheme: 'https',
    host: uri.host.toLowerCase(),
    port: port,
    path: path,
    query: uri.hasQuery ? uri.query : null,
  ).toString();
}

/// 校验一个自定义 DoH 地址。
///
/// [editingUrl] 是编辑前的地址：把它排除在重复检查之外，否则原名保存也会
/// 被自己判重。
DohValidationIssue? validateDohServerUrl(
  String raw, {
  Iterable<String> existingUrls = const [],
  String? editingUrl,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return DohValidationIssue.required;

  final uri = Uri.tryParse(trimmed);
  if (uri == null) return DohValidationIssue.urlInvalid;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https') return DohValidationIssue.urlMustHttps;
  if (uri.host.isEmpty || uri.userInfo.isNotEmpty) {
    return DohValidationIssue.urlInvalid;
  }
  if (trimmed.contains(RegExp(r'\s'))) {
    return DohValidationIssue.urlInvalid;
  }
  // 超出范围的端口在部分平台上到访问 port 时才会抛错，提前拦下来。
  try {
    // ignore: unnecessary_statements
    uri.port;
  } catch (_) {
    return DohValidationIssue.urlInvalid;
  }

  final key = canonicalDohServerUrl(trimmed);
  final editingKey = editingUrl == null
      ? null
      : canonicalDohServerUrl(editingUrl);
  if (key == editingKey) return null;
  for (final existing in existingUrls) {
    if (canonicalDohServerUrl(existing) == key) {
      return DohValidationIssue.urlDuplicate;
    }
  }
  return null;
}

/// 校验单个 IP 字面量；空串表示「未设置」，由调用方决定是否允许。
DohValidationIssue? validateDohIp(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  return InternetAddress.tryParse(trimmed) == null
      ? DohValidationIssue.ipInvalid
      : null;
}

/// 「固定出口 IP」输入的校验问题（页面按语言映射文案）。
enum FixedServerIpIssue {
  /// 既不是合法 IPv4/IPv6，也不是 `IP:端口` 形式
  invalidIp,

  /// 写了端口但端口不在 1–65535
  portOutOfRange,

  /// 端口合法，但网关 `--server-ip` 只接受裸 IP，带端口会一直不通
  portNotAllowed,
}

/// 校验「固定出口 IP」输入（空串表示自动优选，返回 null）。
///
/// 网关侧（`core/doh_proxy` 的 `--server-ip`）只解析裸 `IpAddr`，所以带端口的
/// 写法必须拦下来：先区分「端口越界」和「不该带端口」，别把 `1.2.3.4:443`
/// 静默存成一个永远走不通的值。
FixedServerIpIssue? validateFixedServerIpInput(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (InternetAddress.tryParse(trimmed) != null) return null;

  final withPort = _splitIpAndPort(trimmed);
  if (withPort == null) return FixedServerIpIssue.invalidIp;
  if (withPort.port < 1 || withPort.port > 65535) {
    return FixedServerIpIssue.portOutOfRange;
  }
  return FixedServerIpIssue.portNotAllowed;
}

/// 拆 `ip:port` / `[v6]:port`；不是这种形式（或端口不是纯数字）返回 null。
({String host, int port})? _splitIpAndPort(String raw) {
  final String hostPart;
  final String portPart;
  if (raw.startsWith('[')) {
    final end = raw.indexOf(']');
    if (end <= 1) return null;
    hostPart = raw.substring(1, end);
    final rest = raw.substring(end + 1);
    if (!rest.startsWith(':')) return null;
    portPart = rest.substring(1);
  } else {
    final idx = raw.lastIndexOf(':');
    if (idx <= 0) return null;
    hostPart = raw.substring(0, idx);
    // 多个冒号且没有方括号 = 裸 IPv6 写法，上面已经放过，这里不拆
    if (hostPart.contains(':')) return null;
    portPart = raw.substring(idx + 1);
  }
  if (portPart.isEmpty || !RegExp(r'^\d+$').hasMatch(portPart)) return null;
  if (InternetAddress.tryParse(hostPart) == null) return null;
  // 超长数字用 -1 表示越界，交给调用方判 portOutOfRange，别抛 FormatException
  return (host: hostPart, port: int.tryParse(portPart) ?? -1);
}

/// 解析逗号/空白分隔的 Bootstrap IP，分别返回可用值和非法项。
///
/// 合法项保持用户输入文本，按解析后的规范地址去重；非法项也会回显给用户，
/// 而不是悄悄丢掉或交给底层连接代码再抛异常。
({List<String> ips, List<String> invalid}) parseDohBootstrapIps(String raw) {
  final ips = <String>[];
  final invalid = <String>[];
  final seen = <String>{};
  for (final token in raw.split(RegExp(r'[,\s]+'))) {
    final trimmed = token.trim();
    if (trimmed.isEmpty) continue;
    final parsed = InternetAddress.tryParse(trimmed);
    if (parsed == null) {
      invalid.add(trimmed);
      continue;
    }
    if (seen.add(parsed.address)) {
      ips.add(trimmed);
    }
  }
  return (ips: ips, invalid: invalid);
}

/// 编辑服务器地址后，同步指向旧地址的 DNS / ECH 选择。
({String selectedUrl, String? echServerUrl}) remapDohServerReferences({
  required String selectedUrl,
  required String? echServerUrl,
  required String oldUrl,
  required String newUrl,
}) {
  return (
    selectedUrl: selectedUrl == oldUrl ? newUrl : selectedUrl,
    echServerUrl: echServerUrl == oldUrl ? newUrl : echServerUrl,
  );
}

/// 删除自定义服务器后，清理悬空的 DNS / ECH 选择。
///
/// ECH 没有可用的回退项时回到「与 DNS 相同」；DNS 选择回到调用方给的默认项。
({String selectedUrl, String? echServerUrl}) removeDohServerReferences({
  required String selectedUrl,
  required String? echServerUrl,
  required String removedUrl,
  required String fallbackSelectedUrl,
}) {
  return (
    selectedUrl: selectedUrl == removedUrl ? fallbackSelectedUrl : selectedUrl,
    echServerUrl: echServerUrl == removedUrl ? null : echServerUrl,
  );
}
