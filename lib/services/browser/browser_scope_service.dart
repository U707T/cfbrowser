import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'browser_storage_recovery.dart';

/// [BrowserScopeService.setMitmHosts] 的结果（Wave B B3）。
///
/// [accepted] 是归一化后的最终范围（去协议/端口/路径、小写、去重、保序）；
/// [rejected] 是被静默丢弃的原始输入（`*.example.com/path`、`localhost` 等），
/// 供保存提示列出「已忽略 N 项」。
class MitmHostsUpdate {
  const MitmHostsUpdate({
    required this.accepted,
    required this.rejected,
    required this.restoredDefaults,
  });

  final List<String> accepted;
  final List<String> rejected;

  /// 全部输入都非法，范围回落到默认值（不能把范围清空）。
  final bool restoredDefaults;

  bool get hasRejected => rejected.isNotEmpty;
}

/// cfbrowser 的「浏览器域名范围」配置。
///
/// 上游 fluxdo/cfluxdo 把 MITM（ECH 改写）范围写死成 `linux.do` 一个域，
/// 因为它只是一个论坛客户端。cfbrowser 把它变成浏览器后，范围必须可配：
///
/// - [mitmHosts]：交给 Rust 网关做 MITM + ECH 的域名（后缀匹配）。
///   落在范围外的域名走 CONNECT 隧道，端到端 TLS，**不会被加速，也不会被解密**。
/// - 范围越大，设备 CA 参与解密的场景越多。默认只保留 `linux.do`，
///   新增域名由用户显式添加，避免默默扩大信任面。
///
/// 固定出口 IP（`server_ip`）沿用 [NetworkSettingsService.setServerIp]，
/// 不在这里重复存储，避免两套状态打架。
class BrowserScopeService {
  BrowserScopeService._();

  static final BrowserScopeService instance = BrowserScopeService._();

  static const String _hostsKey = 'browser_mitm_hosts';

  /// 默认范围：linux.do 主站 + 它的静态资源域。
  ///
  /// 上游 23e0c32b 实测：L 站把图片/表情/消息总线/直传迁到了 ldstatic.com，
  /// 高墙地区对它的明文 SNI 同样 RST。只加速主站会表现为「站内图片全 502」。
  static const List<String> defaultHosts = <String>['linux.do', 'ldstatic.com'];

  /// ldstatic.com 下真实在用的主机（仅供桌面端 WPE 预放行证书使用）。
  ///
  /// 钉出口不靠这张表：`extra_covered_hosts` 自 core/doh_proxy f584d0e 起
  /// 也按子域后缀匹配（edge_pin.rs `is_covered`），范围里写 `ldstatic.com`
  /// 就覆盖它所有子域。WPE 的子资源证书错误不回调，只能逐主机预放行，
  /// 所以这里仍要列出来。
  static const List<String> staticAssetHosts = <String>[
    'cdn.ldstatic.com',
    'cdn3.ldstatic.com',
    'ping.ldstatic.com',
    'linuxdo-uploads.s3.ldstatic.com',
  ];

  List<String> _hosts = const <String>[...defaultHosts];

  /// 当前 MITM/ECH 范围（已归一化、去重、保序）
  List<String> get mitmHosts => List<String>.unmodifiable(_hosts);

  /// 是否仍是上游默认范围（用于 UI 提示）
  bool get isDefault =>
      _hosts.length == defaultHosts.length &&
      _hosts.every(defaultHosts.contains);

  /// 启动时读一次，之后 getter 同步可用。
  ///
  /// 未初始化时 getter 返回默认值，保证网关启动路径永远不会拿到空范围
  /// （空范围 = Rust 侧「除 CF 验证域名外全部 MITM」，那是更激进的默认值）。
  Future<void> initialize(SharedPreferences prefs) async {
    final stored = prefs.get(_hostsKey);
    _hosts = const [...defaultHosts];
    if (stored is! List<String>) {
      if (stored != null) {
        preserveBrowserStorage(prefs, _hostsKey, jsonEncode(stored));
      }
      return;
    }
    final normalized = normalizeAll(stored);
    if (normalized.isEmpty) return;
    _hosts = normalized;
  }

  /// 保存新的范围，返回归一化结果与被忽略的输入（Wave B B3）。
  ///
  /// [MitmHostsUpdate.rejected] 保留用户原始输入，调用方可在保存提示里
  /// 列出来，改完不用再刷新页面才发现没生效。
  ///
  /// 调用方负责在保存后重启网关（[NetworkSettingsService.restartProxy]）才生效。
  Future<MitmHostsUpdate> setMitmHosts(
    List<String> hosts, {
    SharedPreferences? prefs,
  }) async {
    final accepted = <String>[];
    final rejected = <String>[];
    for (final raw in hosts) {
      final host = normalizeHost(raw);
      if (host == null) {
        final trimmed = raw.trim();
        if (trimmed.isNotEmpty) rejected.add(trimmed);
        continue;
      }
      if (!accepted.contains(host)) accepted.add(host);
    }
    // 不允许清空：空范围会被 Rust 解释成「全部 MITM」，反而比默认更宽
    final restoredDefaults = accepted.isEmpty;
    final next = restoredDefaults ? const [...defaultHosts] : accepted;
    final p = prefs ?? await SharedPreferences.getInstance();
    if (!await p.setStringList(_hostsKey, next)) {
      throw StateError('无法保存加速范围');
    }
    _hosts = next;
    return MitmHostsUpdate(
      accepted: mitmHosts,
      rejected: rejected,
      restoredDefaults: restoredDefaults,
    );
  }

  /// [host] 是否落在范围内（自身或子域）
  bool covers(String host) {
    final h = host.toLowerCase();
    for (final scope in _hosts) {
      if (h == scope || h.endsWith('.$scope')) return true;
    }
    return false;
  }

  /// 网关启动时预热的上游连接：范围域名本身
  List<String> get preconnectHosts => mitmHosts;

  /// 交给 Rust 的「覆盖域名」（钉住同一个赢家 IP、按地址族亲和、DoH 答案只留
  /// CF 网段）。
  ///
  /// **只下发确认托管在 Cloudflare 上的域名**（[defaultHosts]）。用户后来加
  /// 进来的域名不再下发：Rust 侧对覆盖域名有两条硬规则——
  /// 1) DoH / 系统 DNS 的答案只保留 CF 网段内的地址（`CfScreen`），非 CF 站点
  ///    会被当成投毒，解析直接失败；
  /// 2) 有赢家时先连赢家 IP（CF 边缘），非 CF 站点要拿别人的 SNI 去 CF 握手。
  ///
  /// 两条叠加的结果是「把域名加进加速范围 → 这个域名再也打不开」。用户加的
  /// 域名仍然留在 [mitmHosts] 里，照常做 MITM/ECH，只是不钉出口。
  /// `extra_covered_hosts` 自 core/doh_proxy f584d0e 起按子域后缀匹配
  /// （edge_pin.rs `is_covered`），所以这里给根域即可覆盖子域。
  List<String> get coveredHosts => List<String>.unmodifiable([
    for (final host in _hosts)
      if (_isCloudflareHosted(host)) host,
  ]);

  /// 是否确定托管在 Cloudflare（钉出口只对这类域名安全）。
  static bool _isCloudflareHosted(String host) {
    final h = host.toLowerCase();
    return defaultHosts.any((base) => h == base || h.endsWith('.$base'));
  }

  /// 归一化：去协议、去端口、去路径、小写、去重、保序
  static List<String> normalizeAll(Iterable<String> raw) {
    final out = <String>[];
    for (final item in raw) {
      final host = normalizeHost(item);
      if (host == null) continue;
      if (!out.contains(host)) out.add(host);
    }
    return out;
  }

  /// 单个输入归一化，非法返回 null
  static String? normalizeHost(String raw) {
    var value = raw.trim().toLowerCase();
    if (value.isEmpty) return null;
    // 允许用户直接粘贴 URL
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri != null && uri.host.isNotEmpty) value = uri.host;
    // 去掉残留的端口与路径
    value = value.split('/').first.split(':').first;
    if (value.startsWith('*.')) value = value.substring(2);
    if (value.startsWith('.')) value = value.substring(1);
    if (value.isEmpty) return null;
    // 粗校验：只接受字母数字/连字符的域名标签，至少两段
    final label = RegExp(r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?$');
    final parts = value.split('.');
    if (parts.length < 2 || !parts.every(label.hasMatch)) return null;
    return value;
  }
}
