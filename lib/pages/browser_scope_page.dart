import 'package:flutter/material.dart';

import '../services/browser/browser_scope_service.dart';
import '../services/network/doh/doh_server_rules.dart';
import '../services/network/doh/network_settings_service.dart';

/// 加速范围设置页。
///
/// 上游 cfluxdo 把 ECH/MITM 范围写死成 `linux.do`，因为它只是论坛客户端。
/// cfbrowser 是浏览器，必须让用户决定「哪些域名交给本地网关做 ECH 改写」：
///
/// - 范围内的域名：走本地网关 → 钉住/竞速的 Cloudflare 边缘 IP → ECH 握手，
///   可以绕过 DNS 污染与 SNI 阻断；
/// - 范围外的域名：CONNECT 隧道直通，端到端 TLS，**不被解密也不被加速**。
///
/// 范围越大，设备 CA 参与解密的场景越多，所以默认只有 `linux.do`。
class BrowserScopePage extends StatefulWidget {
  const BrowserScopePage({super.key});

  @override
  State<BrowserScopePage> createState() => _BrowserScopePageState();
}

class _BrowserScopePageState extends State<BrowserScopePage> {
  late final TextEditingController _hostsController;
  late final TextEditingController _ipController;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _hostsController = TextEditingController(
      text: BrowserScopeService.instance.mitmHosts.join('\n'),
    );
    _ipController = TextEditingController(
      text: NetworkSettingsService.instance.current.serverIp ?? '',
    );
  }

  @override
  void dispose() {
    _hostsController.dispose();
    _ipController.dispose();
    super.dispose();
  }

  List<String> _parseHosts() => _hostsController.text
      .split(RegExp(r'[\s,;]+'))
      .where((e) => e.trim().isNotEmpty)
      .toList(growable: false);

  Future<void> _save() async {
    if (_saving) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ip = _ipController.text.trim();
    // 保存前先校验固定出口 IP：非法值早先会被 service 静默丢弃，页面却仍提示
    // 「已保存 / 网关已重启」，用户以为生效了。这里拦在保存前，已保存的原值不变。
    final ipIssue = validateFixedServerIpInput(ip);
    if (ipIssue != null) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text('固定出口 IP 无效：${_fixedServerIpIssueText(ipIssue)}'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final update = await BrowserScopeService.instance.setMitmHosts(
        _parseHosts(),
      );
      final hosts = update.accepted;
      final ipSaved = await NetworkSettingsService.instance.setServerIp(
        ip.isEmpty ? null : ip,
      );
      if (!ipSaved) {
        // 本地存储未就绪或校验未通过：不能继续报「已保存」。
        messenger?.showSnackBar(
          const SnackBar(content: Text('固定出口 IP 保存失败：设置未生效')),
        );
        return;
      }
      // 范围与出口 IP 都是网关启动参数，改完必须重启才生效。
      // restartProxy 现在会真的 stop + start，并返回真实结果（🟡1）。
      final restarted = await NetworkSettingsService.instance.restartProxy();
      final processMode = NetworkSettingsService.instance.proxyIsProcessMode;
      if (!mounted) return;
      _hostsController.text = hosts.join('\n');
      // B3：被静默丢弃的输入要当场说清楚（截断到 3 项，别盖住保存成功反馈）。
      final ignoredHint = update.hasRejected
          ? '；已忽略 ${update.rejected.length} 项非法输入：'
                '${update.rejected.take(3).join('、')}'
                '${update.rejected.length > 3 ? ' 等' : ''}'
          : '';
      // 桌面进程模式不支持下发范围：要明确说「不生效」，不能假报已重启（🟡7）。
      final String message;
      if (processMode) {
        message = '已保存，但当前桌面预览为进程模式：加速范围不会生效（详见网络设置）$ignoredHint';
      } else if (restarted) {
        message = '已保存，网关已重启：${hosts.join('、')}$ignoredHint';
      } else {
        message = '设置已保存，但网关未启动（原因见网络设置）$ignoredHint';
      }
      messenger?.showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      if (!mounted) return;
      messenger?.showSnackBar(SnackBar(content: Text('保存失败：$e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _resetHosts() async {
    _hostsController.text = BrowserScopeService.defaultHosts.join('\n');
  }

  /// 固定出口 IP 校验问题的提示文案（服务层只给类型，文案留在页面）。
  String _fixedServerIpIssueText(FixedServerIpIssue issue) {
    switch (issue) {
      case FixedServerIpIssue.invalidIp:
        return '请输入合法的 IPv4/IPv6 地址（留空为自动优选）';
      case FixedServerIpIssue.portOutOfRange:
        return '端口超出范围（1–65535）';
      case FixedServerIpIssue.portNotAllowed:
        return '只填 IP 地址，不要带端口';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('加速范围'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('保存'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 桌面预览回退到进程模式时，本页设置不会下发到网关，先说明清楚（🟡7）。
          if (NetworkSettingsService.instance.proxyIsProcessMode) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '当前桌面预览回退为进程模式（doh_proxy_bin）：加速范围、设备证书、'
                '浏览器指纹等启动参数不会下发，修改本页范围不会生效。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          Text('加速域名', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            '每行一个。范围内的域名由本地网关接管：设备 CA 现签证书 + ECH 握手；'
            '范围外的域名只做隧道直通，不解密也不加速。\n'
            '解密按子域匹配：填 example.com 会连带它的所有子域（含 www.）。默认的 '
            'linux.do / ldstatic.com 已包含站内静态资源域，并额外钉住同一个 Cloudflare '
            '出口 IP。\n'
            '自己加的域名只做解密与 ECH，不钉出口：非 Cloudflare 站点被钉到 CF 边缘会直接'
            '打不开（DNS 答案也被限制在 CF 网段）。\n'
            '例外：*.challenges.cloudflare.com（CF 人机验证）始终走隧道；'
            '它必须是真证书，浏览器才会认。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _hostsController,
            minLines: 4,
            maxLines: 10,
            autocorrect: false,
            keyboardType: TextInputType.multiline,
            decoration: const InputDecoration(
              hintText: 'linux.do',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _resetHosts,
              icon: const Icon(Icons.restore, size: 18),
              label: Text(
                '恢复默认（${BrowserScopeService.defaultHosts.join('、')}）',
              ),
            ),
          ),
          const Divider(height: 32),
          Text('固定出口 IP（可选）', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            '留空 = 本地优选自动竞速。填入一个 Cloudflare 边缘 IP 可钉死出口，'
            '让 CF 始终看到同一个来源 IP（减少人机验证、避免掉登录）。'
            'CF 所有边缘都认任意 Host，所以换成哪个 IP 都能回源到同一站点。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _ipController,
            autocorrect: false,
            keyboardType: TextInputType.text,
            decoration: const InputDecoration(
              hintText: '172.64.x.x（留空为自动）',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '提示：修改会在保存时重启本地网关，正在加载的页面需要刷新一次。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ),
    );
  }
}
