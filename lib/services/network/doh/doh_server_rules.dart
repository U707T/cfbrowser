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
