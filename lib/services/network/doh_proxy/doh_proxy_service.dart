import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import '../../network_logger.dart';
import '../../../l10n/s.dart';
import 'doh_proxy_ffi.dart';
import 'proxy_leaf_trust.dart';

/// DOH (DNS over HTTPS) 代理服务
/// 使用 Rust 实现的本地代理，通过 DOH 解析 DNS 并支持 ECH
///
/// 在桌面平台（Windows/macOS/Linux）使用进程方式运行代理
/// 在移动平台（Android/iOS）使用 FFI 直接调用 Rust 库
class DohProxyService {
  DohProxyService._();
  static final DohProxyService instance = DohProxyService._();

  // 桌面平台进程管理
  Process? _process;
  StreamSubscription<String>? _stdoutSubscription;
  StreamSubscription<String>? _stderrSubscription;

  // 共享状态
  int? _port;
  bool _isRunning = false;

  /// 本进程当前网关的启动参数快照，用于判断「配置变更是否必须重启」。
  ///
  /// 只包含启动期生效的参数；运行态参数（reportBearer / networkSig /
  /// selectStateJson 等）不参与比较。R1：1.2.0 起新增的 extra_covered_hosts
  /// 与 CA 切换曾漏在这张表外，导致保存加速范围/切换设备证书不重启网关。
  DohProxyStartConfig? _currentStartConfig;
  String? _lastError;
  bool _processAuthRejected = false;

  /// 是否真的由 FFI 原生库后端在跑（`_startWithFfi` 成功后置真）。
  ///
  /// [DohProxyFfi.isAvailable] 只是平台能力判断（Windows/Linux 恒为 true），
  /// 原生库缺失时也为 true；停止与健康检查必须按这个「真实后端状态」分流，
  /// 否则进程模式下会去查 FFI 状态，拿到 false 后 `_cleanup()`，把仍在运行
  /// 并占着端口的子进程句柄丢掉。
  bool _ffiBackendActive = false;

  /// 原生库可用性探测结果（null = 还没探测过）。
  bool? _nativeLibraryUsable;

  /// 当前网关是否回退到 `doh_proxy_bin` 进程模式（桌面预览，🟡7）。
  ///
  /// 进程模式的命令行只是 FFI 配置的子集，加速范围/CA/指纹/UA 等参数不会
  /// 下发；UI 据此标注「不支持」，快照比较也据此排除这些字段。
  bool _processModeRunning = false;
  // 进程模式下 stdout 打出的 DOH_ACCEL_UPDATE 行，等 App 取走
  DohAccelUpdate? _processAccelUpdate;
  // ignore: unused_field
  Isolate? _ffiIsolate; // 保持引用防止 GC
  SendPort? _ffiSendPort;
  Future<void> _ffiQueue = Future.value();

  /// isolate 正在创建时的单飞 Future：checkAlive（绕队列）与队列内首次启动
  /// 可能并发调用 [_ensureFfiIsolate]，必须共享同一次 spawn（🟡6）。
  Future<SendPort>? _ffiSpawnFuture;

  /// FFI 往返超时：native 调用卡住/isolate 意外退出时，不能让 `await
  /// response.first` 永久挂起，进而把全局串行队列、`leaveStandby()` 和页面
  /// 加载全部拖死（🟡6）。start/stop 的 Rust 内部重试最多约 1.3s，10s 足够。
  static const Duration _ffiReplyTimeout = Duration(seconds: 10);

  /// 代理是否正在运行
  bool get isRunning => _isRunning;

  /// 是否以进程模式（`doh_proxy_bin`）运行：FFI 原生库不可用时的桌面回退。
  bool get isProcessMode => _processModeRunning;

  /// 代理端口
  int? get port => _port;

  /// 最近一次启动失败的原因
  String? get lastError => _lastError;

  /// 启动失败信息脱敏（QA-9）。
  ///
  /// 桌面进程模式失败时 [ProcessException.toString] 会带上完整命令行，其中
  /// `--upstream-pass` / `--upstream-user` 是上游代理凭据。这个字符串会进入
  /// 网络设置页、错误页且可一键复制，必须先去掉命令行和凭据参数。
  @visibleForTesting
  static String sanitizeStartFailure(Object error) {
    var text = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return error.runtimeType.toString();
    // `Command:` 之后是可执行文件路径与全部参数，整体不展示。
    text = text.replaceAll(RegExp(r'Command:.*$'), 'Command: ***');
    // 兜底：错误文本单独带出参数时也只保留键名。
    text = text.replaceAllMapped(
      RegExp(r'(--upstream-(?:pass|user|cipher))\s+\S+'),
      (match) => '${match[1]} ***',
    );
    // URL userinfo（http://user:pass@host）同样不能出现在提示里。
    text = text.replaceAllMapped(
      RegExp(r'([a-zA-Z][a-zA-Z0-9+.-]*://)[^\s/@]+@'),
      (match) => '${match[1]}***@',
    );
    const maxLength = 200;
    if (text.length > maxLength) {
      text = '${text.substring(0, maxLength)}…';
    }
    return text;
  }

  /// 启动 DOH 代理
  ///
  /// [preferredPort] - 首选端口（0 为自动选择）
  /// [preferIPv6] - 是否优先使用 IPv6
  /// [dohServer] - DOH 服务器 URL（null 为默认 Cloudflare）
  Future<bool> start({
    int preferredPort = 0,
    bool enableDoh = true,
    bool preferIPv6 = false,
    bool gatewayMode = false,
    String? dohServer,
    String? dohServerEch,
    List<String> dohBootstrapIps = const [],
    List<String> dohEchBootstrapIps = const [],
    String? dohAuthToken,
    String? dohEchAuthToken,
    String? serverIp,
    String? upstreamProtocol,
    String? upstreamHost,
    int? upstreamPort,
    String? upstreamUsername,
    String? upstreamPassword,
    String? upstreamCipher,
    String? caCertPem,
    String? caKeyPem,
    bool mitmConnect = true,
    bool h2Mitm = false,
    String? dohRoutesUrl,
    String? dohRouteTableJson,
    String? dohNodeListJson,
    String selectMode = 'off',
    String? selectStateJson,
    List<String> customNodes = const [],
    bool shareMeasurements = false,
    String? atlasRoutesUrl,
    List<Map<String, Object>> publicDoh = const [],
    String? reportUrl,
    String? reportBearer,
    List<String> extraCoveredHosts = const [],

    /// MITM/ECH 范围（显式下发）。以前不传，`DohProxyFfi.start()` 会回落到
    /// `ProxyLeafTrust.mitmHosts`，而那段代码跑在独立 isolate 里 —— 那里的
    /// `BrowserScopeService` 是未初始化的新单例，永远只有默认范围（🔴1）。
    List<String> mitmHosts = const [],
    String? appVersion,
    String? networkSig,
    List<String> preconnectHosts = const [],
    bool browserTls = false,
    String? fingerprintCachePath,
    String? webviewUserAgent,
  }) async {
    final authSignature = _buildAuthSignature(dohAuthToken, dohEchAuthToken);
    final bootstrapSignature = _buildBootstrapSignature(
      dohBootstrapIps,
      dohEchBootstrapIps,
    );
    final upstreamSignature = _buildUpstreamSignature(
      protocol: upstreamProtocol,
      host: upstreamHost,
      port: upstreamPort,
      username: upstreamUsername,
      password: upstreamPassword,
      cipher: upstreamCipher,
    );
    // 重启判定：把全部启动期参数拍成快照再比较。路由表/节点列表只是启动
    // 时的种子，内容变了不重启；优选模式、自定义节点、加速范围、预连接主机、
    // CA、分享测量、UA 与指纹缓存路径变了都必须重启（R1）。
    final desiredConfig = DohProxyStartConfig.of(
      preferredPort: preferredPort,
      enableDoh: enableDoh,
      preferIPv6: preferIPv6,
      gatewayMode: gatewayMode,
      dohServer: dohServer,
      dohServerEch: dohServerEch,
      dohBootstrapSignature: bootstrapSignature,
      dohAuthSignature: authSignature,
      serverIp: serverIp,
      upstreamSignature: upstreamSignature,
      caCertPem: caCertPem,
      caKeyPem: caKeyPem,
      mitmConnect: mitmConnect,
      h2Mitm: h2Mitm,
      browserTls: browserTls,
      dohRoutesUrl: dohRoutesUrl,
      selectMode: selectMode,
      customNodes: customNodes,
      shareMeasurements: shareMeasurements,
      extraCoveredHosts: extraCoveredHosts,
      mitmHosts: mitmHosts,
      preconnectHosts: preconnectHosts,
      fingerprintCachePath: fingerprintCachePath,
      webviewUserAgent: webviewUserAgent,
    );
    if (_isRunning) {
      // 进程模式下快照只保留命令行真正生效的字段（forProcessMode），
      // 这里用同一套归一化再比较，否则范围/CA 等字段永远「不相等」，
      // 每次应用设置都会无意义地重启进程（🟡7）。
      final effectiveConfig = _processModeRunning
          ? desiredConfig.forProcessMode()
          : desiredConfig;
      if (_currentStartConfig == effectiveConfig) {
        NetworkLogger.log('[DOH] 代理已在运行，端口: $_port');
        return true;
      }
      NetworkLogger.log('[DOH] 配置变更，重启代理');
      await stop();
    }

    _lastError = null;

    // 按真实后端状态选择启动方式：平台能力（isAvailable）在桌面恒为 true，
    // 原生库缺失时会先白跑一次 FFI（并在回退进程模式后留下错误的「后端」
    // 认知），所以这里先探测库能否真的加载。
    final bool started;
    if (_shouldTryFfiBackend()) {
      var result = await _startWithFfi(
        preferredPort,
        enableDoh,
        gatewayMode,
        preferIPv6,
        dohServer,
        dohServerEch,
        dohBootstrapIps,
        dohEchBootstrapIps,
        dohAuthToken,
        dohEchAuthToken,
        serverIp,
        upstreamProtocol,
        upstreamHost,
        upstreamPort,
        upstreamUsername,
        upstreamPassword,
        upstreamCipher,
        caCertPem,
        caKeyPem,
        mitmConnect,
        h2Mitm,
        dohRoutesUrl,
        dohRouteTableJson,
        dohNodeListJson,
        selectMode: selectMode,
        selectStateJson: selectStateJson,
        customNodes: customNodes,
        shareMeasurements: shareMeasurements,
        atlasRoutesUrl: atlasRoutesUrl,
        publicDoh: publicDoh,
        reportUrl: reportUrl,
        reportBearer: reportBearer,
        extraCoveredHosts: extraCoveredHosts,
        mitmHosts: mitmHosts,
        appVersion: appVersion,
        networkSig: networkSig,
        preconnectHosts: preconnectHosts,
        browserTls: browserTls,
        fingerprintCachePath: fingerprintCachePath,
        webviewUserAgent: webviewUserAgent,
        startConfig: desiredConfig,
      );
      // 桌面平台 FFI 加载失败时，回退到进程模式
      if (!result && DohProxyFfi.canFallbackToProcess) {
        NetworkLogger.log('[DOH] FFI 启动失败，尝试进程模式');
        _lastError = null;
        result = await _startWithProcess(
          preferredPort,
          enableDoh,
          gatewayMode,
          preferIPv6,
          dohServer,
          dohServerEch,
          dohBootstrapIps,
          dohEchBootstrapIps,
          dohAuthToken,
          dohEchAuthToken,
          serverIp,
          upstreamProtocol,
          upstreamHost,
          upstreamPort,
          upstreamUsername,
          upstreamPassword,
          upstreamCipher,
          mitmConnect,
          h2Mitm,
          dohRoutesUrl,
          selectMode: selectMode,
          customNodes: customNodes,
          startConfig: desiredConfig,
        );
      }
      started = result;
    } else {
      started = await _startWithProcess(
        preferredPort,
        enableDoh,
        gatewayMode,
        preferIPv6,
        dohServer,
        dohServerEch,
        dohBootstrapIps,
        dohEchBootstrapIps,
        dohAuthToken,
        dohEchAuthToken,
        serverIp,
        upstreamProtocol,
        upstreamHost,
        upstreamPort,
        upstreamUsername,
        upstreamPassword,
        upstreamCipher,
        mitmConnect,
        h2Mitm,
        dohRoutesUrl,
        selectMode: selectMode,
        customNodes: customNodes,
        startConfig: desiredConfig,
      );
    }
    // 启动成功才记录快照；失败时保持 null，下次调用会重新尝试启动。
    // FFI/进程模式各自记录自己真正生效的参数：进程模式不支持范围/CA/指纹/
    // UA 等字段，记录完整快照会让这些设置每次变化都触发无意义重启（🟡7）。
    if (started && _currentStartConfig == null) {
      _currentStartConfig = desiredConfig;
    }
    return started;
  }

  /// 使用 FFI 启动代理（Android/iOS）
  Future<bool> _startWithFfi(
    int port,
    bool enableDoh,
    bool gatewayMode,
    bool preferIPv6,
    String? dohServer,
    String? dohServerEch,
    List<String> dohBootstrapIps,
    List<String> dohEchBootstrapIps,
    String? dohAuthToken,
    String? dohEchAuthToken,
    String? serverIp,
    String? upstreamProtocol,
    String? upstreamHost,
    int? upstreamPort,
    String? upstreamUsername,
    String? upstreamPassword,
    String? upstreamCipher,
    String? caCertPem,
    String? caKeyPem,
    bool mitmConnect,
    bool h2Mitm,
    String? dohRoutesUrl,
    String? dohRouteTableJson,
    String? dohNodeListJson, {
    String selectMode = 'off',
    String? selectStateJson,
    List<String> customNodes = const [],
    bool shareMeasurements = false,
    String? atlasRoutesUrl,
    List<Map<String, Object>> publicDoh = const [],
    String? reportUrl,
    String? reportBearer,
    List<String> extraCoveredHosts = const [],
    List<String> mitmHosts = const [],
    String? appVersion,
    String? networkSig,
    List<String> preconnectHosts = const [],
    bool browserTls = false,
    String? fingerprintCachePath,
    String? webviewUserAgent,
    required DohProxyStartConfig startConfig,
  }) async {
    try {
      return await _enqueueFfiOp(() async {
        final mode = enableDoh
            ? 'DoH 网关'
            : gatewayMode
            ? '浏览器指纹网关（不开 DoH）'
            : '纯上游代理';
        NetworkLogger.log('[DOH] 使用 FFI 启动代理，模式: $mode');

        await _ensureFfiStopped();
        final resultPort = await _callFfiStart(
          port: port,
          enableDoh: enableDoh,
          gatewayMode: gatewayMode,
          preferIpv6: preferIPv6,
          dohServer: dohServer,
          dohServerEch: dohServerEch,
          dohBootstrapIps: dohBootstrapIps,
          dohEchBootstrapIps: dohEchBootstrapIps,
          dohAuthToken: dohAuthToken,
          dohEchAuthToken: dohEchAuthToken,
          serverIp: serverIp,
          upstreamProtocol: upstreamProtocol,
          upstreamHost: upstreamHost,
          upstreamPort: upstreamPort,
          upstreamUsername: upstreamUsername,
          upstreamPassword: upstreamPassword,
          upstreamCipher: upstreamCipher,
          caCertPem: caCertPem,
          caKeyPem: caKeyPem,
          mitmConnect: mitmConnect,
          h2Mitm: h2Mitm,
          dohRoutesUrl: dohRoutesUrl,
          dohRouteTableJson: dohRouteTableJson,
          dohNodeListJson: dohNodeListJson,
          selectMode: selectMode,
          selectStateJson: selectStateJson,
          customNodes: customNodes,
          shareMeasurements: shareMeasurements,
          atlasRoutesUrl: atlasRoutesUrl,
          publicDoh: publicDoh,
          reportUrl: reportUrl,
          reportBearer: reportBearer,
          extraCoveredHosts: extraCoveredHosts,
          mitmHosts: mitmHosts,
          appVersion: appVersion,
          networkSig: networkSig,
          preconnectHosts: preconnectHosts,
          browserTls: browserTls,
          fingerprintCachePath: fingerprintCachePath,
          webviewUserAgent: webviewUserAgent,
        );
        if (resultPort <= 0) {
          // _callFfiStart 已设置更详细的 _lastError，仅在未设置时补充
          _lastError ??= 'FFI 启动失败，返回值: $resultPort';
          NetworkLogger.log('[DOH] $_lastError');
          return false;
        }

        _port = resultPort;
        _isRunning = true;
        _ffiBackendActive = true;
        _currentStartConfig = startConfig;
        NetworkLogger.log('[DOH] FFI 代理已启动，端口: $_port');
        return true;
      });
    } catch (e) {
      _lastError = 'FFI 启动异常: ${sanitizeStartFailure(e)}';
      NetworkLogger.log('[DOH] $_lastError');
      return false;
    }
  }

  /// 使用进程启动代理（桌面平台）
  Future<bool> _startWithProcess(
    int preferredPort,
    bool enableDoh,
    bool gatewayMode,
    bool preferIPv6,
    String? dohServer,
    String? dohServerEch,
    List<String> dohBootstrapIps,
    List<String> dohEchBootstrapIps,
    String? dohAuthToken,
    String? dohEchAuthToken,
    String? serverIp,
    String? upstreamProtocol,
    String? upstreamHost,
    int? upstreamPort,
    String? upstreamUsername,
    String? upstreamPassword,
    String? upstreamCipher,
    bool mitmConnect,
    bool h2Mitm,
    String? dohRoutesUrl, {
    // 进程模式不做本地优选，只记下模式和自定义节点让重启判定比较稳定
    String selectMode = 'off',
    List<String> customNodes = const [],
    required DohProxyStartConfig startConfig,
  }) async {
    try {
      // 进程模式：FFI 后端不再运行，_stop/_checkAlive 据此分流
      _ffiBackendActive = false;
      final executablePath = await _getExecutablePath();
      if (executablePath == null) {
        _lastError = S.current.doh_executableNotFound;
        NetworkLogger.log('[DOH] $_lastError');
        return false;
      }

      NetworkLogger.log(
        '[DOH] 启动代理进程: $executablePath, 模式: ${enableDoh ? "DoH 网关" : "纯上游代理"}',
      );

      // 构建命令行参数
      final args = <String>[
        preferredPort.toString(),
        if (!enableDoh) '--no-doh',
        if (gatewayMode) '--gateway',
        if (!mitmConnect) '--tunnel-connect',
        if (h2Mitm) '--h2-mitm',
        if (preferIPv6) '--ipv6',
        if (dohServer != null && dohServer.isNotEmpty) ...['--doh', dohServer],
        if (dohServerEch != null && dohServerEch.isNotEmpty) ...[
          '--doh-server-ech',
          dohServerEch,
        ],
        if (dohBootstrapIps.isNotEmpty) ...[
          '--doh-bootstrap-ips',
          dohBootstrapIps.join(','),
        ],
        if (dohEchBootstrapIps.isNotEmpty) ...[
          '--doh-ech-bootstrap-ips',
          dohEchBootstrapIps.join(','),
        ],
        if (serverIp != null && serverIp.isNotEmpty) ...[
          '--server-ip',
          serverIp,
        ],
        if (dohRoutesUrl != null && dohRoutesUrl.isNotEmpty) ...[
          '--doh-routes-url',
          dohRoutesUrl,
        ],
        if (upstreamHost != null && upstreamHost.isNotEmpty) ...[
          '--upstream-protocol',
          upstreamProtocol ?? 'http',
          '--upstream-host',
          upstreamHost,
          if (upstreamPort != null) ...[
            '--upstream-port',
            upstreamPort.toString(),
          ],
          if (upstreamCipher != null && upstreamCipher.isNotEmpty) ...[
            '--upstream-cipher',
            upstreamCipher,
          ],
          if (upstreamUsername != null && upstreamUsername.isNotEmpty) ...[
            '--upstream-user',
            upstreamUsername,
          ],
          if (upstreamPassword != null && upstreamPassword.isNotEmpty) ...[
            '--upstream-pass',
            upstreamPassword,
          ],
        ],
      ];

      // 启动进程；令牌走环境变量，不放命令行，避免出现在进程列表里
      _process = await Process.start(
        executablePath,
        args,
        environment: {
          if (dohAuthToken != null && dohAuthToken.isNotEmpty)
            'DOH_PROXY_AUTH_TOKEN': dohAuthToken,
          if (dohEchAuthToken != null && dohEchAuthToken.isNotEmpty)
            'DOH_PROXY_ECH_AUTH_TOKEN': dohEchAuthToken,
        },
      );

      // 监听 stdout 获取端口信息
      final stdoutLines = _process!.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter());

      final completer = Completer<bool>();
      var completed = false;

      _stdoutSubscription = stdoutLines.listen((line) {
        if (line.trim() == 'DOH_AUTH_REJECTED') {
          _processAuthRejected = true;
          return;
        }
        if (line.startsWith(_accelUpdatePrefix)) {
          _processAccelUpdate = _parseProcessAccelUpdate(
            line.substring(_accelUpdatePrefix.length),
          );
          return;
        }
        NetworkLogger.log('[DOH] $line');
        // 解析端口: "DOH proxy server listening on 127.0.0.1:12345"
        final match = RegExp(r'listening on [\d.]+:(\d+)').firstMatch(line);
        if (match != null && !completed) {
          _port = int.tryParse(match.group(1) ?? '');
          _isRunning = true;
          _processModeRunning = true;
          // 进程模式只记录命令行真正下发的参数（见 forProcessMode），
          // 范围/CA/指纹/UA 等不参与重启判定（🟡7）。
          _currentStartConfig = startConfig.forProcessMode();
          NetworkLogger.log('[DOH] 代理已启动，端口: $_port（进程模式）');
          completed = true;
          completer.complete(true);
        }
      });

      // 监听 stderr
      final stderrLines = _process!.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter());

      _stderrSubscription = stderrLines.listen((line) {
        NetworkLogger.log('[DOH][ERROR] $line');
      });

      // 监听进程退出
      _process!.exitCode.then((code) {
        NetworkLogger.log('[DOH] 进程退出，代码: $code');
        if (!completed) {
          _lastError = '代理进程异常退出，退出码: $code';
          NetworkLogger.log('[DOH] $_lastError');
        }
        _cleanup();
        if (!completed) {
          completed = true;
          completer.complete(false);
        }
      });

      // 等待代理启动或超时
      final result = await completer.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          _lastError = S.current.doh_startTimeout;
          NetworkLogger.log('[DOH] $_lastError');
          return false;
        },
      );

      if (!result) {
        await stop();
        return false;
      }

      return true;
    } catch (e) {
      _lastError = '启动失败: ${sanitizeStartFailure(e)}';
      NetworkLogger.log('[DOH] $_lastError');
      await stop();
      return false;
    }
  }

  /// 停止 DOH 代理
  Future<void> stop() async {
    // 按真实后端状态停止：桌面进程模式下即使平台支持 FFI 也要先杀子进程，
    // 否则 _cleanup() 把 _process 清空后，子进程继续运行并占着端口。
    switch (resolveDohProxyBackend(
      hasProcess: _process != null,
      // isolate 存在也要尝试停一次：FFI 启动失败/超时可能留下 Rust 侧 listener
      ffiActive: _ffiBackendActive || _ffiSendPort != null,
    )) {
      case DohProxyBackend.process:
        await _stopWithProcess();
        // 混合态（进程在跑、FFI 侧还留着 isolate/listener）：进程停完再补一次
        // FFI 停止，否则随后的 _cleanup() 清掉 _ffiBackendActive 后就再也停不掉
        if (_ffiBackendActive || _ffiSendPort != null) {
          await _enqueueFfiOp(() async {
            await _stopWithFfi();
          });
        }
      case DohProxyBackend.ffi:
        await _enqueueFfiOp(() async {
          await _stopWithFfi();
        });
      case DohProxyBackend.none:
        break;
    }
    _cleanup();
  }

  Future<void> _stopWithFfi() async {
    try {
      await _callFfiStop();
      await _ensureFfiStopped();
      NetworkLogger.log('[DOH] FFI 代理已停止');
    } catch (e) {
      NetworkLogger.log('[DOH] FFI 停止异常: $e');
    }
  }

  Future<void> _stopWithProcess() async {
    // 先取本地引用：进程退出回调里的 _cleanup() 会把 _process 置空
    final process = _process;
    if (process == null) return;
    NetworkLogger.log('[DOH] 停止代理进程...');
    process.kill();
    await process.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
  }

  void _cleanup() {
    _stdoutSubscription?.cancel();
    _stderrSubscription?.cancel();
    _process = null;
    _port = null;
    _isRunning = false;
    _processModeRunning = false;
    _ffiBackendActive = false;
    _currentStartConfig = null;
    // 注意：不清除 _lastError，保留用于 UI 展示
  }

  static const _accelUpdatePrefix = 'DOH_ACCEL_UPDATE ';

  /// 解析进程模式 stdout 里的 `DOH_ACCEL_UPDATE {json}` 行，格式同 FFI 返回值
  DohAccelUpdate? _parseProcessAccelUpdate(String rawJson) {
    try {
      final map = jsonDecode(rawJson);
      if (map is! Map) return null;
      final routeTable = map['route_table'];
      final nodes = map['nodes'];
      final envelope = map['nodes_envelope'];
      final selectState = map['select_state'];
      final update = DohAccelUpdate(
        routeTable: routeTable is String && routeTable.isNotEmpty
            ? routeTable
            : null,
        nodes: nodes is String && nodes.isNotEmpty ? nodes : null,
        nodesEnvelopeJson: envelope is Map ? jsonEncode(envelope) : null,
        selectState: selectState is String && selectState.isNotEmpty
            ? selectState
            : null,
        reportAuthRejected: map['report_auth_rejected'] == true,
      );
      return update.isEmpty ? null : update;
    } catch (e) {
      NetworkLogger.log('[DOH] 解析 DOH_ACCEL_UPDATE 失败: $e');
      return null;
    }
  }

  /// 获取 DOH 代理可执行文件路径（仅桌面平台）
  Future<String?> _getExecutablePath() async {
    // 根据平台确定可执行文件名
    String executableName;
    if (Platform.isWindows) {
      executableName = 'doh_proxy_bin.exe';
    } else if (Platform.isMacOS || Platform.isLinux) {
      executableName = 'doh_proxy_bin';
    } else {
      // Android/iOS 使用 FFI，不需要可执行文件
      return null;
    }

    // 查找可执行文件的可能位置
    final execPath = Platform.resolvedExecutable;
    final execDir = p.dirname(execPath);
    final possiblePaths = <String>[
      // 打包后：与应用程序同目录
      p.join(execDir, executableName),
      // 打包后：桌面平台统一收口到 native 子目录
      p.join(execDir, 'native', executableName),
      if (Platform.isMacOS)
        p.join(execDir, '..', 'Resources', 'native', executableName),
      // 打包后：assets 目录
      p.join(execDir, 'data', 'flutter_assets', 'assets', executableName),
      // 开发时：通过 app bundle 路径反推项目根目录
      ...() {
        final buildIdx = execPath.indexOf('${p.separator}build${p.separator}');
        if (buildIdx > 0) {
          final projectRoot = execPath.substring(0, buildIdx);
          return [
            if (Platform.isWindows)
              p.join(
                projectRoot,
                'windows',
                'runner',
                'native',
                executableName,
              ),
            if (Platform.isMacOS)
              p.join(projectRoot, 'macos', 'Runner', 'native', executableName),
            if (Platform.isLinux)
              p.join(projectRoot, 'linux', 'runner', 'native', executableName),
            p.join(
              projectRoot,
              'core',
              'doh_proxy',
              'target',
              'release',
              executableName,
            ),
            p.join(
              projectRoot,
              'core',
              'doh_proxy',
              'target',
              'debug',
              executableName,
            ),
          ];
        }
        return <String>[];
      }(),
      // 开发时：CWD 可能是项目根目录
      if (Platform.isWindows)
        p.join(
          Directory.current.path,
          'windows',
          'runner',
          'native',
          executableName,
        ),
      if (Platform.isMacOS)
        p.join(
          Directory.current.path,
          'macos',
          'Runner',
          'native',
          executableName,
        ),
      if (Platform.isLinux)
        p.join(
          Directory.current.path,
          'linux',
          'runner',
          'native',
          executableName,
        ),
      p.join(
        Directory.current.path,
        'core',
        'doh_proxy',
        'target',
        'release',
        executableName,
      ),
      p.join(
        Directory.current.path,
        'core',
        'doh_proxy',
        'target',
        'debug',
        executableName,
      ),
    ];

    for (final path in possiblePaths) {
      if (File(path).existsSync()) {
        return path;
      }
    }

    return null;
  }

  /// 检查代理是否真正存活（按真实后端分别检查）
  ///
  /// iOS 进入后台时系统会挂起进程，Rust 代理的 TCP listener 可能失效，
  /// 但 Dart 侧的 [_isRunning] 标志位不会自动更新。
  /// FFI 后端通过查询 Rust 侧的实际运行状态来检测这种不一致；子进程后端
  /// 以进程句柄为准（进程退出回调会清理状态），不会误杀仍在运行的进程。
  ///
  /// 返回 true 表示代理正常运行，false 表示已停止或状态不一致。
  Future<bool> checkAlive() async {
    if (!_isRunning) return false;
    // 按真实后端状态检查：进程模式下即使平台支持 FFI 也不能去查 FFI 状态，
    // 否则会把「进程还在跑」误判成已停止 → _cleanup() 丢掉句柄，端口一直被占。
    switch (resolveDohProxyBackend(
      hasProcess: _process != null,
      ffiActive: _ffiBackendActive,
    )) {
      case DohProxyBackend.process:
        // 子进程退出时会走 exitCode 回调并 _cleanup()，句柄在即为存活
        return true;
      case DohProxyBackend.ffi:
        return _checkFfiAlive();
      case DohProxyBackend.none:
        NetworkLogger.log('[DOH] 健康检查: 后端已不在，同步 Dart 侧状态');
        _cleanup();
        return false;
    }
  }

  Future<bool> _checkFfiAlive() async {
    try {
      final status = await _callFfiStatus();
      final running = status['running'] as bool? ?? false;
      if (!running) {
        // Rust 侧已停止，同步 Dart 侧状态
        NetworkLogger.log('[DOH] 健康检查: Rust 代理已停止，同步 Dart 状态');
        _cleanup();
      }
      return running;
    } catch (e) {
      NetworkLogger.log('[DOH] 健康检查异常: $e');
      return false;
    }
  }

  /// 是否值得尝试 FFI 后端启动（真实探测，不是平台能力）。
  bool _shouldTryFfiBackend() {
    final platformSupportsFfi = DohProxyFfi.isAvailable;
    if (!platformSupportsFfi) return false;
    final canFallback = DohProxyFfi.canFallbackToProcess;
    return shouldTryFfiBackend(
      platformSupportsFfi: platformSupportsFfi,
      canFallbackToProcess: canFallback,
      nativeLibraryUsable: canFallback ? _probeNativeLibrary() : true,
    );
  }

  /// 探测原生库能否加载（缓存结果，失败只记一次日志）。
  bool _probeNativeLibrary() {
    final cached = _nativeLibraryUsable;
    if (cached != null) return cached;
    var usable = false;
    try {
      usable = DohProxyFfi.instance.initialize();
    } catch (_) {
      usable = false;
    }
    _nativeLibraryUsable = usable;
    if (!usable) {
      NetworkLogger.log('[DOH] 原生库不可用，桌面改用进程模式（doh_proxy_bin）');
    }
    return usable;
  }

  /// 获取代理 URL（用于配置 HTTP 客户端）
  String? get proxyUrl {
    if (_isRunning && _port != null) {
      return 'http://127.0.0.1:$_port';
    }
    return null;
  }

  /// 生成新的 CA 证书（仅 FFI 可用时）
  Future<({String certPem, String keyPem})?> generateCa() async {
    if (!DohProxyFfi.isAvailable) return null;
    return _enqueueFfiOp(() async {
      final sendPort = await _ensureFfiIsolate();
      final response = ReceivePort();
      sendPort.send({'cmd': 'generate_ca', 'replyTo': response.sendPort});
      final result = await _awaitFfiReply(response);
      if (result is Map && result['ok'] == true) {
        return (
          certPem: result['certPem'] as String,
          keyPem: result['keyPem'] as String,
        );
      }
      return null;
    });
  }

  Future<Uint8List?> lookupEchConfig(String host, String dohServer) async {
    if (!DohProxyFfi.isAvailable) {
      return DohProxyFfi.instance.lookupEchConfig(host, dohServer);
    }
    return _enqueueFfiOp(() => _callFfiLookupEchConfig(host, dohServer));
  }

  Future<List<String>> lookupIp(
    String host,
    String dohServer, {
    bool preferIpv6 = false,
  }) async {
    if (!DohProxyFfi.isAvailable) {
      return DohProxyFfi.instance.lookupIp(
            host,
            dohServer,
            preferIpv6: preferIpv6,
          ) ??
          const [];
    }
    return _enqueueFfiOp(
      () => _callFfiLookupIp(host, dohServer, preferIpv6: preferIpv6),
    );
  }

  Future<DohHostLookupResult?> lookupHost(
    String host,
    String dohServer, {
    String? dohServerEch,
    bool preferIpv6 = false,
    bool forceRefresh = false,
  }) async {
    if (!DohProxyFfi.isAvailable) {
      return DohProxyFfi.instance.lookupHost(
        host,
        dohServer,
        dohServerEch: dohServerEch,
        preferIpv6: preferIpv6,
        forceRefresh: forceRefresh,
      );
    }
    return _enqueueFfiOp(
      () => _callFfiLookupHost(
        host,
        dohServer,
        dohServerEch: dohServerEch,
        preferIpv6: preferIpv6,
        forceRefresh: forceRefresh,
      ),
    );
  }

  /// 取出并清除「DoH 服务器拒绝了令牌」标记，true 表示需要重新申请令牌
  Future<bool> takeAuthRejected() async {
    // 与 stop()/checkAlive() 一致按真实后端分流：桌面缺原生库时走进程模式，
    // 只看平台能力会永远读不到进程侧标记，还会每轮轮询白拉一次 FFI isolate
    switch (resolveDohProxyBackend(
      hasProcess: _process != null,
      ffiActive: _ffiBackendActive || _ffiSendPort != null,
    )) {
      case DohProxyBackend.process:
        final rejected = _processAuthRejected;
        _processAuthRejected = false;
        return rejected;
      case DohProxyBackend.ffi:
        return _enqueueFfiOp(() async {
          final sendPort = await _ensureFfiIsolate();
          final response = ReceivePort();
          sendPort.send({
            'cmd': 'take_auth_rejected',
            'replyTo': response.sendPort,
          });
          final result = await _awaitFfiReply(response);
          return result is Map && result['rejected'] == true;
        });
      case DohProxyBackend.none:
        // 没有后端在跑：没有标记可读，也不要为此拉起 isolate
        return false;
    }
  }

  /// 取出 Rust 侧新拉到的加速路由表 / 节点列表（取出即清），没有则 null
  Future<DohAccelUpdate?> takeAccelUpdate() async {
    // 与 takeAuthRejected 同理：按真实后端分流，进程模式读进程侧缓存
    switch (resolveDohProxyBackend(
      hasProcess: _process != null,
      ffiActive: _ffiBackendActive || _ffiSendPort != null,
    )) {
      case DohProxyBackend.process:
        final update = _processAccelUpdate;
        _processAccelUpdate = null;
        return update;
      case DohProxyBackend.ffi:
        return _enqueueFfiOp(() async {
          final sendPort = await _ensureFfiIsolate();
          final response = ReceivePort();
          sendPort.send({'cmd': 'take_accel_update', 'replyTo': response.sendPort});
          final result = await _awaitFfiReply(response);
          if (result is! Map || result['ok'] != true) return null;
          final data = result['data'];
          if (data is! Map) return null;
          final update = DohAccelUpdate(
            routeTable: data['routeTable'] as String?,
            nodes: data['nodes'] as String?,
            nodesEnvelopeJson: data['nodesEnvelopeJson'] as String?,
            selectState: data['selectState'] as String?,
            reportAuthRejected: data['reportAuthRejected'] == true,
          );
          return update.isEmpty ? null : update;
        });
      case DohProxyBackend.none:
        // 没有后端在跑：没有更新可读，也不要为此拉起 isolate
        return null;
    }
  }

  /// 通知 Rust 侧网络环境变了（[sig] 来自 ConnectivityService.signatureOf）
  ///
  /// 只在 FFI 可用的平台有效；进程模式 / 代理未运行时直接返回，不抛异常
  Future<void> networkChanged(String sig) async {
    if (!DohProxyFfi.isAvailable || _ffiSendPort == null) return;
    await _enqueueFfiOp(() async {
      final sendPort = await _ensureFfiIsolate();
      final response = ReceivePort();
      sendPort.send({
        'cmd': 'network_changed',
        'sig': sig,
        'replyTo': response.sendPort,
      });
      await _awaitFfiReply(response);
    });
  }

  /// 查询本地动态优选状态；进程模式 / 未运行 / 库不支持 / 没有优选实例返回 null
  Future<DohSelectStatus?> selectStatus() async {
    if (!DohProxyFfi.isAvailable || _ffiSendPort == null) return null;
    return _enqueueFfiOp(() async {
      final sendPort = await _ensureFfiIsolate();
      final response = ReceivePort();
      sendPort.send({'cmd': 'select_status', 'replyTo': response.sendPort});
      final result = await _awaitFfiReply(response);
      if (result is! Map || result['ok'] != true) return null;
      final data = result['data'];
      if (data is! Map) return null;
      return DohSelectStatus.fromJson(data.cast<String, dynamic>());
    });
  }

  /// 手动触发重新优选；true 表示已发车，false 表示冷却中 / 没有实例 / 不可用
  Future<bool> reraceSelection() async {
    if (!DohProxyFfi.isAvailable || _ffiSendPort == null) return false;
    return _enqueueFfiOp(() async {
      final sendPort = await _ensureFfiIsolate();
      final response = ReceivePort();
      sendPort.send({'cmd': 'select_rerace', 'replyTo': response.sendPort});
      final result = await _awaitFfiReply(response);
      return result is Map && result['ok'] == true && result['started'] == true;
    });
  }

  /// 开关「帮助优选」；[bearer] 为 cfhub 令牌，关闭时可为 null，只传给 Rust 不进日志。
  /// true 表示已应用，false 表示没有优选实例 / 不可用
  Future<bool> setShareMeasurements(bool enabled, String? bearer) async {
    if (!DohProxyFfi.isAvailable || _ffiSendPort == null) return false;
    return _enqueueFfiOp(() async {
      final sendPort = await _ensureFfiIsolate();
      final response = ReceivePort();
      sendPort.send({
        'cmd': 'set_share_measurements',
        'enabled': enabled,
        'bearer': bearer,
        'replyTo': response.sendPort,
      });
      final result = await _awaitFfiReply(response);
      return result is Map && result['ok'] == true && result['applied'] == true;
    });
  }

  /// 经 Rust 的 DoH 客户端向加速服务端发 HTTP 请求，返回 (status, body)
  ///
  /// 只在 FFI 可用的平台有效；进程模式 / 库太旧返回 null，由调用方自行回退。
  /// 连不上或超时也返回 null，非 2xx 状态照常返回。
  Future<({int status, String body})?> accelRequest(
    String method,
    String url, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    if (!DohProxyFfi.isAvailable) return null;
    return _enqueueFfiOp(() async {
      final sendPort = await _ensureFfiIsolate();
      final response = ReceivePort();
      sendPort.send({
        'cmd': 'accel_request',
        'method': method,
        'url': url,
        'headers': Map<String, String>.of(headers),
        'body': body,
        'replyTo': response.sendPort,
      });
      final result = await _awaitFfiReply(response);
      if (result is! Map || result['ok'] != true) return null;
      final status = result['status'];
      if (status is! int) return null;
      return (status: status, body: result['body']?.toString() ?? '');
    });
  }

  Future<bool> clearDnsCache() async {
    if (!DohProxyFfi.isAvailable) {
      return DohProxyFfi.instance.clearDnsCache();
    }
    return _enqueueFfiOp(_callFfiClearDnsCache);
  }

  /// 网络引擎计数（进程级累计）；进程模式 / 库不支持返回 null。只读原子量，同步调用即可
  Map<String, dynamic>? netStats() {
    if (!DohProxyFfi.isAvailable || _process != null) return null;
    return DohProxyFfi.instance.netStats();
  }

  /// 浏览器指纹模板的状态（见 [DohProxyFfi.fingerprintStatus]）；进程模式 / 库不支持返回 null
  Map<String, dynamic>? fingerprintStatus() {
    if (!DohProxyFfi.isAvailable || _process != null) return null;
    return DohProxyFfi.instance.fingerprintStatus();
  }

  Future<DohDnsCacheStats?> dnsCacheStats() async {
    if (!DohProxyFfi.isAvailable) {
      return DohProxyFfi.instance.dnsCacheStats();
    }
    return _enqueueFfiOp(_callFfiDnsCacheStats);
  }

  Future<List<DohDnsCacheRecord>?> dnsCacheRecords() async {
    if (!DohProxyFfi.isAvailable) {
      return DohProxyFfi.instance.dnsCacheRecords();
    }
    return _enqueueFfiOp(_callFfiDnsCacheRecords);
  }

  Future<bool> recordHostSuccess(
    String host,
    String dohServer, {
    String? dohServerEch,
    bool preferIpv6 = false,
    required String ip,
  }) async {
    if (!DohProxyFfi.isAvailable) {
      return DohProxyFfi.instance.recordHostSuccess(
        host,
        dohServer,
        dohServerEch: dohServerEch,
        preferIpv6: preferIpv6,
        ip: ip,
      );
    }
    return _enqueueFfiOp(
      () => _callFfiRecordHostSuccess(
        host,
        dohServer,
        dohServerEch: dohServerEch,
        preferIpv6: preferIpv6,
        ip: ip,
      ),
    );
  }

  /// 报告连 [host] -> [ip] 失败（作废粘性 IP；[ip] 是钉住的优选赢家时计入它的连败）
  Future<bool> reportHostFailure(
    String host,
    String dohServer, {
    String? dohServerEch,
    bool preferIpv6 = false,
    required String ip,
  }) async {
    if (!DohProxyFfi.isAvailable) {
      return DohProxyFfi.instance.reportHostFailure(
        host,
        dohServer,
        dohServerEch: dohServerEch,
        preferIpv6: preferIpv6,
        ip: ip,
      );
    }
    return _enqueueFfiOp(
      () => _callFfiReportHostFailure(
        host,
        dohServer,
        dohServerEch: dohServerEch,
        preferIpv6: preferIpv6,
        ip: ip,
      ),
    );
  }

  Future<bool> clearPreferredHostIp(
    String host,
    String dohServer, {
    String? dohServerEch,
    bool preferIpv6 = false,
  }) async {
    if (!DohProxyFfi.isAvailable) {
      return DohProxyFfi.instance.clearPreferredHostIp(
        host,
        dohServer,
        dohServerEch: dohServerEch,
        preferIpv6: preferIpv6,
      );
    }
    return _enqueueFfiOp(
      () => _callFfiClearPreferredHostIp(
        host,
        dohServer,
        dohServerEch: dohServerEch,
        preferIpv6: preferIpv6,
      ),
    );
  }

  Future<T> _enqueueFfiOp<T>(Future<T> Function() op) {
    final completer = Completer<T>();
    _ffiQueue = _ffiQueue.then((_) async {
      try {
        final result = await op();
        completer.complete(result);
      } catch (e, stack) {
        completer.completeError(e, stack);
      }
    });
    return completer.future;
  }

  /// 等待 FFI 回包，并保证无论成功、超时还是异常都释放 [ReceivePort]（🟡6）。
  ///
  /// 20 多个 `_callFfi*` 都走这里：漏回包时 `response.first` 会一直等，由
  /// [_ffiReplyTimeout] 兜底抛错；如果只在成功路径 `close()`，每次超时都会
  /// 留下一个永不关闭的 ReceivePort。
  Future<Object?> _awaitFfiReply(ReceivePort response) async {
    try {
      return await response.first.timeout(_ffiReplyTimeout);
    } finally {
      response.close();
    }
  }

  Future<int> _callFfiStart({
    required int port,
    required bool enableDoh,
    required bool gatewayMode,
    required bool preferIpv6,
    required String? dohServer,
    required String? dohServerEch,
    List<String> dohBootstrapIps = const [],
    List<String> dohEchBootstrapIps = const [],
    String? dohAuthToken,
    String? dohEchAuthToken,
    required String? serverIp,
    required String? upstreamProtocol,
    required String? upstreamHost,
    required int? upstreamPort,
    required String? upstreamUsername,
    required String? upstreamPassword,
    required String? upstreamCipher,
    String? caCertPem,
    String? caKeyPem,
    bool mitmConnect = true,
    bool h2Mitm = false,
    String? dohRoutesUrl,
    String? dohRouteTableJson,
    String? dohNodeListJson,
    String selectMode = 'off',
    String? selectStateJson,
    List<String> customNodes = const [],
    bool shareMeasurements = false,
    String? atlasRoutesUrl,
    List<Map<String, Object>> publicDoh = const [],
    String? reportUrl,
    String? reportBearer,
    List<String> extraCoveredHosts = const [],
    List<String> mitmHosts = const [],
    String? appVersion,
    String? networkSig,
    List<String> preconnectHosts = const [],
    bool browserTls = false,
    String? fingerprintCachePath,
    String? webviewUserAgent,
  }) async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send(
      buildFfiStartMessage(
        port: port,
        enableDoh: enableDoh,
        gatewayMode: gatewayMode,
        preferIpv6: preferIpv6,
        dohServer: dohServer,
        dohServerEch: dohServerEch,
        dohBootstrapIps: dohBootstrapIps,
        dohEchBootstrapIps: dohEchBootstrapIps,
        dohAuthToken: dohAuthToken,
        dohEchAuthToken: dohEchAuthToken,
        serverIp: serverIp,
        upstreamProtocol: upstreamProtocol,
        upstreamHost: upstreamHost,
        upstreamPort: upstreamPort,
        upstreamUsername: upstreamUsername,
        upstreamPassword: upstreamPassword,
        upstreamCipher: upstreamCipher,
        caCertPem: caCertPem,
        caKeyPem: caKeyPem,
        mitmConnect: mitmConnect,
        h2Mitm: h2Mitm,
        mitmHosts: mitmHosts,
        dohRoutesUrl: dohRoutesUrl,
        dohRouteTableJson: dohRouteTableJson,
        dohNodeListJson: dohNodeListJson,
        selectMode: selectMode,
        selectStateJson: selectStateJson,
        customNodes: customNodes,
        shareMeasurements: shareMeasurements,
        atlasRoutesUrl: atlasRoutesUrl,
        publicDoh: publicDoh,
        reportUrl: reportUrl,
        reportBearer: reportBearer,
        extraCoveredHosts: extraCoveredHosts,
        appVersion: appVersion,
        networkSig: networkSig,
        preconnectHosts: preconnectHosts,
        browserTls: browserTls,
        fingerprintCachePath: fingerprintCachePath,
        webviewUserAgent: webviewUserAgent,
        replyTo: response.sendPort,
      ),
    );
    final result = await _awaitFfiReply(response);
    if (result is Map && result['ok'] == true) {
      return (result['port'] as int?) ?? -1;
    }
    final error = result is Map ? result['error']?.toString() : null;
    _lastError = 'FFI 启动失败: ${error ?? 'unknown error'}';
    NetworkLogger.log('[DOH] $_lastError');
    return -1;
  }

  Future<void> _callFfiStop() async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send({'cmd': 'stop', 'replyTo': response.sendPort});
    final result = await _awaitFfiReply(response);
    if (result is Map && result['ok'] != true) {
      if (result['error'] != null) {
        NetworkLogger.log('[DOH] FFI 停止失败: ${result['error']}');
      } else {
        NetworkLogger.log('[DOH] FFI 停止失败: unknown error');
      }
    }
  }

  Future<Map<String, dynamic>> _callFfiStatus() async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send({'cmd': 'status', 'replyTo': response.sendPort});
    final result = await _awaitFfiReply(response);
    if (result is Map<String, dynamic>) return result;
    return {'ok': false};
  }

  Future<Uint8List?> _callFfiLookupEchConfig(
    String host,
    String dohServer,
  ) async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send({
      'cmd': 'lookup_ech',
      'host': host,
      'dohServer': dohServer,
      'replyTo': response.sendPort,
    });
    final result = await _awaitFfiReply(response);
    if (result is Map && result['ok'] == true && result['data'] is Uint8List) {
      return result['data'] as Uint8List;
    }
    return null;
  }

  Future<List<String>> _callFfiLookupIp(
    String host,
    String dohServer, {
    required bool preferIpv6,
  }) async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send({
      'cmd': 'lookup_ip',
      'host': host,
      'dohServer': dohServer,
      'preferIpv6': preferIpv6,
      'replyTo': response.sendPort,
    });
    final result = await _awaitFfiReply(response);
    if (result is Map && result['ok'] == true && result['data'] is List) {
      return (result['data'] as List)
          .map((value) => value.toString())
          .where((value) => value.isNotEmpty)
          .toList();
    }
    return const [];
  }

  Future<DohHostLookupResult?> _callFfiLookupHost(
    String host,
    String dohServer, {
    required String? dohServerEch,
    required bool preferIpv6,
    required bool forceRefresh,
  }) async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send({
      'cmd': 'lookup_host',
      'host': host,
      'dohServer': dohServer,
      'dohServerEch': dohServerEch,
      'preferIpv6': preferIpv6,
      'forceRefresh': forceRefresh,
      'replyTo': response.sendPort,
    });
    final result = await _awaitFfiReply(response);
    if (result is Map && result['ok'] == true && result['data'] is Map) {
      final data = (result['data'] as Map).cast<String, dynamic>();
      final ips = ((data['ips'] as List?) ?? const [])
          .map((value) => value.toString())
          .where((value) => value.isNotEmpty)
          .toList();
      final ttlMs = (data['ttl_ms'] as num?)?.toInt() ?? 300000;
      return DohHostLookupResult(
        ips: ips,
        preferredIp: data['preferredIp']?.toString(),
        echConfig: data['echConfig'] as Uint8List?,
        ttl: Duration(milliseconds: ttlMs),
        pinned: data['pinned'] == true,
      );
    }
    return null;
  }

  Future<bool> _callFfiClearDnsCache() async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send({'cmd': 'clear_dns_cache', 'replyTo': response.sendPort});
    final result = await _awaitFfiReply(response);
    return result is Map && result['ok'] == true;
  }

  Future<DohDnsCacheStats?> _callFfiDnsCacheStats() async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send({'cmd': 'dns_cache_stats', 'replyTo': response.sendPort});
    final result = await _awaitFfiReply(response);
    if (result is Map && result['ok'] == true && result['data'] is Map) {
      return DohDnsCacheStats.fromJson(
        (result['data'] as Map).cast<String, dynamic>(),
      );
    }
    return null;
  }

  Future<List<DohDnsCacheRecord>?> _callFfiDnsCacheRecords() async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send({'cmd': 'dns_cache_records', 'replyTo': response.sendPort});
    final result = await _awaitFfiReply(response);
    if (result is Map && result['ok'] == true && result['records'] is List) {
      return (result['records'] as List)
          .whereType<Map>()
          .map(
            (record) =>
                DohDnsCacheRecord.fromJson(record.cast<String, dynamic>()),
          )
          .where((record) => record.host.isNotEmpty && record.kind.isNotEmpty)
          .toList();
    }
    return null;
  }

  Future<bool> _callFfiRecordHostSuccess(
    String host,
    String dohServer, {
    required String? dohServerEch,
    required bool preferIpv6,
    required String ip,
  }) async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send({
      'cmd': 'record_host_success',
      'host': host,
      'dohServer': dohServer,
      'dohServerEch': dohServerEch,
      'preferIpv6': preferIpv6,
      'ip': ip,
      'replyTo': response.sendPort,
    });
    final result = await _awaitFfiReply(response);
    return result is Map && result['ok'] == true;
  }

  Future<bool> _callFfiReportHostFailure(
    String host,
    String dohServer, {
    required String? dohServerEch,
    required bool preferIpv6,
    required String ip,
  }) async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send({
      'cmd': 'report_host_failure',
      'host': host,
      'dohServer': dohServer,
      'dohServerEch': dohServerEch,
      'preferIpv6': preferIpv6,
      'ip': ip,
      'replyTo': response.sendPort,
    });
    final result = await _awaitFfiReply(response);
    return result is Map && result['ok'] == true;
  }

  Future<bool> _callFfiClearPreferredHostIp(
    String host,
    String dohServer, {
    required String? dohServerEch,
    required bool preferIpv6,
  }) async {
    final sendPort = await _ensureFfiIsolate();
    final response = ReceivePort();
    sendPort.send({
      'cmd': 'clear_preferred_host_ip',
      'host': host,
      'dohServer': dohServer,
      'dohServerEch': dohServerEch,
      'preferIpv6': preferIpv6,
      'replyTo': response.sendPort,
    });
    final result = await _awaitFfiReply(response);
    return result is Map && result['ok'] == true;
  }

  Future<void> _ensureFfiStopped() async {
    const timeout = Duration(seconds: 1);
    const interval = Duration(milliseconds: 50);
    final start = DateTime.now();
    while (DateTime.now().difference(start) < timeout) {
      final status = await _callFfiStatus();
      final running = status['running'] as bool? ?? false;
      if (!running) return;
      await Future<void>.delayed(interval);
    }
    NetworkLogger.log('[DOH] FFI 停止超时，可能仍占用端口');
  }

  String? _buildUpstreamSignature({
    required String? protocol,
    required String? host,
    required int? port,
    required String? username,
    required String? password,
    required String? cipher,
  }) {
    if (host == null || host.isEmpty || port == null || port <= 0) {
      return null;
    }
    return jsonEncode({
      'protocol': protocol ?? 'http',
      'host': host,
      'port': port,
      'username': username ?? '',
      'password': password ?? '',
      'cipher': cipher ?? '',
    });
  }

  String _buildBootstrapSignature(
    List<String> dohBootstrapIps,
    List<String> dohEchBootstrapIps,
  ) => '${dohBootstrapIps.join(',')}|${dohEchBootstrapIps.join(',')}';

  String _buildAuthSignature(String? dohAuthToken, String? dohEchAuthToken) =>
      '${dohAuthToken ?? ''}|${dohEchAuthToken ?? ''}';

  /// 拿到 FFI isolate 的 sendPort，必要时创建；并发调用共享同一次 spawn。
  Future<SendPort> _ensureFfiIsolate() {
    final existing = _ffiSendPort;
    if (existing != null) return Future<SendPort>.value(existing);
    // checkAlive 不进队列，会和队列里的首次启动并发调用这里；不单飞就会
    // 各自 spawn 一次，后赋值者覆盖 sendPort，另一个 isolate 成孤儿（🟡6）。
    return _ffiSpawnFuture ??= _spawnFfiIsolate();
  }

  Future<SendPort> _spawnFfiIsolate() async {
    final readyPort = ReceivePort();
    final exitPort = ReceivePort();
    var handled = false;
    var exitClosed = false;
    void closeExitPort() {
      if (exitClosed) return;
      exitClosed = true;
      exitPort.close();
    }

    // isolate 退出/未捕获异常时清掉缓存的 sendPort：否则后续消息全部发给
    // 死端口，只能靠超时兜底，而且永远恢复不了（🟡6）。
    void handleGone(Object? _) {
      if (handled) return;
      handled = true;
      _ffiSendPort = null;
      _ffiIsolate = null;
      closeExitPort();
    }

    exitPort.listen(handleGone);
    try {
      _ffiIsolate = await Isolate.spawn(
        _ffiIsolateEntry,
        readyPort.sendPort,
        onExit: exitPort.sendPort,
        onError: exitPort.sendPort,
        errorsAreFatal: true,
      );
      final sendPort = await readyPort.first.timeout(_ffiReplyTimeout);
      _ffiSendPort = sendPort as SendPort;
      return _ffiSendPort!;
    } catch (_) {
      // 握手失败/超时：杀掉半初始化的 isolate，避免留下一个没人管的孤儿
      // （它的 sendPort 我们永远拿不到，只会白占线程/端口，🟡6）。
      _ffiIsolate?.kill(priority: Isolate.immediate);
      rethrow;
    } finally {
      readyPort.close();
      // 握手失败时不要把死 isolate 句柄/端口留在字段里
      if (_ffiSendPort == null) {
        _ffiIsolate = null;
        closeExitPort();
      }
      _ffiSpawnFuture = null;
    }
  }
}

/// 代理的真实后端。
enum DohProxyBackend {
  /// `doh_proxy_bin` 子进程（桌面回退/进程模式）
  process,

  /// FFI 原生库（移动端主链路，桌面原生库可用时）
  ffi,

  /// 都没有在跑（停止操作应直接跳过，别为停止而拉起 isolate）
  none,
}

/// 按真实后端状态决定停止/健康检查操作谁，而不是按平台能力。
///
/// [DohProxyFfi.isAvailable] 在 Windows/Linux 恒为 true；原生库缺失或已经
/// 回退到子进程时，按平台能力分流会把操作打到不存在的后端：停止不杀子进程，
/// 健康检查误判「已停止」后 `_cleanup()` 丢掉句柄，端口一直被占。
@visibleForTesting
DohProxyBackend resolveDohProxyBackend({
  required bool hasProcess,
  required bool ffiActive,
}) {
  if (hasProcess) return DohProxyBackend.process;
  if (ffiActive) return DohProxyBackend.ffi;
  return DohProxyBackend.none;
}

/// 是否值得尝试 FFI 后端启动。
///
/// 桌面（有进程模式可回退）只有探测到原生库真的能加载才走 FFI；移动端没有
/// 回退路径，只能按平台能力直接试 FFI。
@visibleForTesting
bool shouldTryFfiBackend({
  required bool platformSupportsFfi,
  required bool canFallbackToProcess,
  required bool nativeLibraryUsable,
}) {
  if (!platformSupportsFfi) return false;
  if (!canFallbackToProcess) return true;
  return nativeLibraryUsable;
}

List<String> _stringList(Object? value) =>
    value is List ? value.whereType<String>().toList() : const [];

/// 跨 isolate 传来的公共 DoH 池：每项 `{'url': String, 'bootstrap_ips': List<String>}`
List<Map<String, Object>> _publicDohList(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((item) {
        final url = item['url']?.toString() ?? '';
        return <String, Object>{
          'url': url,
          'bootstrap_ips': _stringList(item['bootstrap_ips']),
        };
      })
      .where((item) => (item['url'] as String).isNotEmpty)
      .toList();
}

/// 构造发给 FFI isolate 的 `start` 消息。
///
/// 抽成顶层函数便于单测断言启动参数（尤其 [mitmHosts]）确实被下发：
/// isolate 内部逻辑无法在单测里直接执行（🔴1 回归保护）。
@visibleForTesting
Map<String, Object?> buildFfiStartMessage({
  required int port,
  required bool enableDoh,
  required bool gatewayMode,
  required bool preferIpv6,
  required String? dohServer,
  required String? dohServerEch,
  List<String> dohBootstrapIps = const [],
  List<String> dohEchBootstrapIps = const [],
  String? dohAuthToken,
  String? dohEchAuthToken,
  required String? serverIp,
  required String? upstreamProtocol,
  required String? upstreamHost,
  required int? upstreamPort,
  required String? upstreamUsername,
  required String? upstreamPassword,
  required String? upstreamCipher,
  String? caCertPem,
  String? caKeyPem,
  bool mitmConnect = true,
  bool h2Mitm = false,
  List<String> mitmHosts = const [],
  String? dohRoutesUrl,
  String? dohRouteTableJson,
  String? dohNodeListJson,
  String selectMode = 'off',
  String? selectStateJson,
  List<String> customNodes = const [],
  bool shareMeasurements = false,
  String? atlasRoutesUrl,
  List<Map<String, Object>> publicDoh = const [],
  String? reportUrl,
  String? reportBearer,
  List<String> extraCoveredHosts = const [],
  String? appVersion,
  String? networkSig,
  List<String> preconnectHosts = const [],
  bool browserTls = false,
  String? fingerprintCachePath,
  String? webviewUserAgent,
  required SendPort replyTo,
}) {
  // 兜底：调用方没传范围时在这里（主 isolate）求值。绝不能留给 isolate 里的
  // `DohProxyFfi.start()` 自己回落 —— 那里的 `BrowserScopeService` 是未初始化的
  // 新单例，永远只有默认范围，用户配置的范围不会生效（🔴1）。
  final effectiveMitmHosts = mitmHosts.isNotEmpty
      ? mitmHosts
      : ProxyLeafTrust.mitmHosts;
  return {
    'cmd': 'start',
    'port': port,
    'enableDoh': enableDoh,
    'gatewayMode': gatewayMode,
    'h2Mitm': h2Mitm,
    'preferIpv6': preferIpv6,
    'dohServer': dohServer,
    'dohServerEch': dohServerEch,
    'dohBootstrapIps': dohBootstrapIps,
    'dohEchBootstrapIps': dohEchBootstrapIps,
    'dohAuthToken': dohAuthToken,
    'dohEchAuthToken': dohEchAuthToken,
    'serverIp': serverIp,
    'upstreamProtocol': upstreamProtocol,
    'upstreamHost': upstreamHost,
    'upstreamPort': upstreamPort,
    'upstreamUsername': upstreamUsername,
    'upstreamPassword': upstreamPassword,
    'upstreamCipher': upstreamCipher,
    'caCertPem': caCertPem,
    'caKeyPem': caKeyPem,
    'mitmConnect': mitmConnect,
    // MITM/ECH 范围：必须显式下发。isolate 里的 BrowserScopeService 是未初始化
    // 的新单例，回落到 ProxyLeafTrust.mitmHosts 只会拿到默认范围（🔴1）。
    'mitmHosts': effectiveMitmHosts,
    'dohRoutesUrl': dohRoutesUrl,
    'dohRouteTableJson': dohRouteTableJson,
    'dohNodeListJson': dohNodeListJson,
    'selectMode': selectMode,
    'selectStateJson': selectStateJson,
    'customNodes': customNodes,
    'shareMeasurements': shareMeasurements,
    'atlasRoutesUrl': atlasRoutesUrl,
    'publicDoh': publicDoh,
    'reportUrl': reportUrl,
    'reportBearer': reportBearer,
    'extraCoveredHosts': extraCoveredHosts,
    'appVersion': appVersion,
    'networkSig': networkSig,
    'preconnectHosts': preconnectHosts,
    'browserTls': browserTls,
    'fingerprintCachePath': fingerprintCachePath,
    'webviewUserAgent': webviewUserAgent,
    'preferredPort': port,
    'replyTo': replyTo,
  };
}

void _ffiIsolateEntry(SendPort mainSendPort) {
  final port = ReceivePort();
  mainSendPort.send(port.sendPort);

  port.listen((message) {
    if (message is! Map) return;
    final cmd = message['cmd']?.toString();
    final replyTo = message['replyTo'];
    if (replyTo is! SendPort) return;

    try {
      if (!DohProxyFfi.instance.initialize()) {
        final detail = DohProxyFfi.instance.lastInitError ?? '未知原因';
        replyTo.send({'ok': false, 'error': '无法加载原生库: $detail'});
        return;
      }

      switch (cmd) {
        case 'start':
          final portValue = message['port'] as int? ?? 0;
          final preferredPort = message['preferredPort'] as int? ?? 0;
          final enableDoh = message['enableDoh'] as bool? ?? true;
          final gatewayMode = message['gatewayMode'] as bool? ?? false;
          final h2Mitm = message['h2Mitm'] as bool? ?? false;
          final preferIpv6 = message['preferIpv6'] as bool? ?? false;
          final dohServer = message['dohServer'] as String?;
          final dohServerEch = message['dohServerEch'] as String?;
          final dohBootstrapIps = _stringList(message['dohBootstrapIps']);
          final dohEchBootstrapIps = _stringList(message['dohEchBootstrapIps']);
          final dohAuthToken = message['dohAuthToken'] as String?;
          final dohEchAuthToken = message['dohEchAuthToken'] as String?;
          final serverIp = message['serverIp'] as String?;
          final upstreamProtocol = message['upstreamProtocol'] as String?;
          final upstreamHost = message['upstreamHost'] as String?;
          final upstreamPort = message['upstreamPort'] as int?;
          final upstreamUsername = message['upstreamUsername'] as String?;
          final upstreamPassword = message['upstreamPassword'] as String?;
          final upstreamCipher = message['upstreamCipher'] as String?;
          final caCertPem = message['caCertPem'] as String?;
          final caKeyPem = message['caKeyPem'] as String?;
          final mitmConnect = message['mitmConnect'] as bool? ?? true;
          final dohRoutesUrl = message['dohRoutesUrl'] as String?;
          final dohRouteTableJson = message['dohRouteTableJson'] as String?;
          final dohNodeListJson = message['dohNodeListJson'] as String?;
          final selectMode = message['selectMode'] as String? ?? 'off';
          final selectStateJson = message['selectStateJson'] as String?;
          final shareMeasurements =
              message['shareMeasurements'] as bool? ?? false;
          final atlasRoutesUrl = message['atlasRoutesUrl'] as String?;
          final publicDoh = _publicDohList(message['publicDoh']);
          final reportUrl = message['reportUrl'] as String?;
          final reportBearer = message['reportBearer'] as String?;
          final extraCoveredHosts = _stringList(message['extraCoveredHosts']);
          final mitmHosts = _stringList(message['mitmHosts']);
          final customNodes = _stringList(message['customNodes']);
          final appVersion = message['appVersion'] as String?;
          final networkSig = message['networkSig'] as String?;
          final preconnectHosts = _stringList(message['preconnectHosts']);
          final browserTls = message['browserTls'] as bool? ?? false;
          final fingerprintCachePath =
              message['fingerprintCachePath'] as String?;
          final webviewUserAgent = message['webviewUserAgent'] as String?;
          var resultPort = DohProxyFfi.instance.start(
            port: portValue,
            enableDoh: enableDoh,
            gatewayMode: gatewayMode,
            preferIpv6: preferIpv6,
            dohServer: dohServer,
            dohServerEch: dohServerEch,
            dohBootstrapIps: dohBootstrapIps,
            dohEchBootstrapIps: dohEchBootstrapIps,
            dohAuthToken: dohAuthToken,
            dohEchAuthToken: dohEchAuthToken,
            serverIp: serverIp,
            upstreamProtocol: upstreamProtocol,
            upstreamHost: upstreamHost,
            upstreamPort: upstreamPort,
            upstreamUsername: upstreamUsername,
            upstreamPassword: upstreamPassword,
            upstreamCipher: upstreamCipher,
            caCertPem: caCertPem,
            caKeyPem: caKeyPem,
            mitmConnect: mitmConnect,
            h2Mitm: h2Mitm,
            mitmHosts: mitmHosts,
            dohRoutesUrl: dohRoutesUrl,
            dohRouteTableJson: dohRouteTableJson,
            dohNodeListJson: dohNodeListJson,
            selectMode: selectMode,
            selectStateJson: selectStateJson,
            customNodes: customNodes,
            shareMeasurements: shareMeasurements,
            atlasRoutesUrl: atlasRoutesUrl,
            publicDoh: publicDoh,
            reportUrl: reportUrl,
            reportBearer: reportBearer,
            extraCoveredHosts: extraCoveredHosts,
            appVersion: appVersion,
            networkSig: networkSig,
            preconnectHosts: preconnectHosts,
            browserTls: browserTls,
            fingerprintCachePath: fingerprintCachePath,
            webviewUserAgent: webviewUserAgent,
          );
          if (resultPort <= 0 && preferredPort != 0) {
            resultPort = DohProxyFfi.instance.start(
              port: 0,
              enableDoh: enableDoh,
              gatewayMode: gatewayMode,
              preferIpv6: preferIpv6,
              dohServer: dohServer,
              dohServerEch: dohServerEch,
              dohBootstrapIps: dohBootstrapIps,
              dohEchBootstrapIps: dohEchBootstrapIps,
              dohAuthToken: dohAuthToken,
              dohEchAuthToken: dohEchAuthToken,
              serverIp: serverIp,
              upstreamProtocol: upstreamProtocol,
              upstreamHost: upstreamHost,
              upstreamPort: upstreamPort,
              upstreamUsername: upstreamUsername,
              upstreamPassword: upstreamPassword,
              upstreamCipher: upstreamCipher,
              caCertPem: caCertPem,
              caKeyPem: caKeyPem,
              mitmConnect: mitmConnect,
              h2Mitm: h2Mitm,
              mitmHosts: mitmHosts,
              dohRoutesUrl: dohRoutesUrl,
              dohRouteTableJson: dohRouteTableJson,
              dohNodeListJson: dohNodeListJson,
              selectMode: selectMode,
              selectStateJson: selectStateJson,
              customNodes: customNodes,
              shareMeasurements: shareMeasurements,
              atlasRoutesUrl: atlasRoutesUrl,
              publicDoh: publicDoh,
              reportUrl: reportUrl,
              reportBearer: reportBearer,
              extraCoveredHosts: extraCoveredHosts,
              appVersion: appVersion,
              networkSig: networkSig,
              preconnectHosts: preconnectHosts,
              browserTls: browserTls,
              fingerprintCachePath: fingerprintCachePath,
              webviewUserAgent: webviewUserAgent,
            );
          }
          if (resultPort <= 0) {
            // Rust 内部只等 200ms 就检查端口，老设备可能不够
            // 在 Dart 侧延迟重试，最多再等 1 秒
            for (var i = 0; i < 5; i++) {
              sleep(const Duration(milliseconds: 200));
              if (DohProxyFfi.instance.isRunning()) {
                final runningPort = DohProxyFfi.instance.getPort();
                if (runningPort > 0) {
                  replyTo.send({'ok': true, 'port': runningPort});
                  return;
                }
              }
            }
            // 重试后仍失败，构建诊断信息
            final details = StringBuffer('Rust 代理启动返回 $resultPort');
            details.write('，端口=$portValue');
            if (dohServer != null) details.write('，DoH=$dohServer');
            details.write('，延迟重试后仍未就绪');
            replyTo.send({'ok': false, 'error': details.toString()});
          } else {
            replyTo.send({'ok': true, 'port': resultPort});
          }
          return;
        case 'stop':
          DohProxyFfi.instance.stop();
          replyTo.send({'ok': true});
          return;
        case 'status':
          final running = DohProxyFfi.instance.isRunning();
          final portValue = running ? DohProxyFfi.instance.getPort() : 0;
          replyTo.send({'ok': true, 'running': running, 'port': portValue});
          return;
        case 'lookup_ech':
          final host = message['host'] as String? ?? '';
          final dohServer = message['dohServer'] as String? ?? '';
          final bytes = DohProxyFfi.instance.lookupEchConfig(host, dohServer);
          replyTo.send({'ok': true, 'data': bytes});
          return;
        case 'lookup_ip':
          final host = message['host'] as String? ?? '';
          final dohServer = message['dohServer'] as String? ?? '';
          final preferIpv6 = message['preferIpv6'] as bool? ?? false;
          final addrs =
              DohProxyFfi.instance.lookupIp(
                host,
                dohServer,
                preferIpv6: preferIpv6,
              ) ??
              const <String>[];
          replyTo.send({'ok': true, 'data': addrs});
          return;
        case 'lookup_host':
          final host = message['host'] as String? ?? '';
          final dohServer = message['dohServer'] as String? ?? '';
          final dohServerEch = message['dohServerEch'] as String?;
          final preferIpv6 = message['preferIpv6'] as bool? ?? false;
          final forceRefresh = message['forceRefresh'] as bool? ?? false;
          final result = DohProxyFfi.instance.lookupHost(
            host,
            dohServer,
            dohServerEch: dohServerEch,
            preferIpv6: preferIpv6,
            forceRefresh: forceRefresh,
          );
          replyTo.send({
            'ok': true,
            'data': result == null
                ? null
                : {
                    'ips': result.ips,
                    'preferredIp': result.preferredIp,
                    'echConfig': result.echConfig,
                    'ttl_ms': result.ttl.inMilliseconds,
                    'pinned': result.pinned,
                  },
          });
          return;
        case 'generate_ca':
          final result = DohProxyFfi.instance.generateCa();
          if (result != null) {
            replyTo.send({
              'ok': true,
              'certPem': result.certPem,
              'keyPem': result.keyPem,
            });
          } else {
            replyTo.send({'ok': false, 'error': 'generate_ca failed'});
          }
          return;
        case 'clear_dns_cache':
          final ok = DohProxyFfi.instance.clearDnsCache();
          replyTo.send({'ok': ok});
          return;
        case 'take_auth_rejected':
          final rejected = DohProxyFfi.instance.takeAuthRejected();
          replyTo.send({'ok': true, 'rejected': rejected});
          return;
        case 'take_accel_update':
          final update = DohProxyFfi.instance.takeAccelUpdate();
          replyTo.send({
            'ok': true,
            'data': update == null
                ? null
                : {
                    'routeTable': update.routeTable,
                    'nodes': update.nodes,
                    'nodesEnvelopeJson': update.nodesEnvelopeJson,
                    'selectState': update.selectState,
                    'reportAuthRejected': update.reportAuthRejected,
                  },
          });
          return;
        case 'network_changed':
          final sig = message['sig'] as String? ?? '';
          final code = DohProxyFfi.instance.networkChanged(sig);
          replyTo.send({'ok': true, 'code': code});
          return;
        case 'select_status':
          final status = DohProxyFfi.instance.selectStatus();
          replyTo.send({'ok': true, 'data': status?.toJson()});
          return;
        case 'select_rerace':
          final started = DohProxyFfi.instance.reraceSelection();
          replyTo.send({'ok': true, 'started': started});
          return;
        case 'set_share_measurements':
          final enabled = message['enabled'] as bool? ?? false;
          final bearer = message['bearer'] as String?;
          final applied = DohProxyFfi.instance.setShareMeasurements(
            enabled,
            bearer,
          );
          replyTo.send({'ok': true, 'applied': applied});
          return;
        case 'accel_request':
          final method = message['method'] as String? ?? 'GET';
          final url = message['url'] as String? ?? '';
          final rawHeaders = message['headers'];
          final headers = <String, String>{
            if (rawHeaders is Map)
              for (final entry in rawHeaders.entries)
                entry.key.toString(): entry.value.toString(),
          };
          final body = message['body'] as String?;
          final result = DohProxyFfi.instance.accelRequest(
            method,
            url,
            headers,
            body,
          );
          if (result == null) {
            replyTo.send({'ok': false, 'error': 'accel_request failed'});
          } else {
            replyTo.send({
              'ok': true,
              'status': result.status,
              'body': result.body,
            });
          }
          return;
        case 'dns_cache_stats':
          final stats = DohProxyFfi.instance.dnsCacheStats();
          replyTo.send({
            'ok': true,
            'data': stats == null
                ? null
                : {
                    'resolver_count': stats.resolverCount,
                    'host_count': stats.hostCount,
                    'ip_count': stats.ipCount,
                    'ech_count': stats.echCount,
                    'ech_negative_count': stats.echNegativeCount,
                    'ip_rtt_count': stats.ipRttCount,
                    'preferred_ip_count': stats.preferredIpCount,
                    'total_entries': stats.totalEntries,
                  },
          });
          return;
        case 'dns_cache_records':
          final records = DohProxyFfi.instance.dnsCacheRecords();
          replyTo.send({
            'ok': true,
            'records': records?.map((record) => record.toJson()).toList(),
          });
          return;
        case 'record_host_success':
          final host = message['host'] as String? ?? '';
          final dohServer = message['dohServer'] as String? ?? '';
          final dohServerEch = message['dohServerEch'] as String?;
          final preferIpv6 = message['preferIpv6'] as bool? ?? false;
          final ip = message['ip'] as String? ?? '';
          final ok = DohProxyFfi.instance.recordHostSuccess(
            host,
            dohServer,
            dohServerEch: dohServerEch,
            preferIpv6: preferIpv6,
            ip: ip,
          );
          replyTo.send({'ok': ok});
          return;
        case 'report_host_failure':
          final host = message['host'] as String? ?? '';
          final dohServer = message['dohServer'] as String? ?? '';
          final dohServerEch = message['dohServerEch'] as String?;
          final preferIpv6 = message['preferIpv6'] as bool? ?? false;
          final ip = message['ip'] as String? ?? '';
          final ok = DohProxyFfi.instance.reportHostFailure(
            host,
            dohServer,
            dohServerEch: dohServerEch,
            preferIpv6: preferIpv6,
            ip: ip,
          );
          replyTo.send({'ok': ok});
          return;
        case 'clear_preferred_host_ip':
          final host = message['host'] as String? ?? '';
          final dohServer = message['dohServer'] as String? ?? '';
          final dohServerEch = message['dohServerEch'] as String?;
          final preferIpv6 = message['preferIpv6'] as bool? ?? false;
          final ok = DohProxyFfi.instance.clearPreferredHostIp(
            host,
            dohServer,
            dohServerEch: dohServerEch,
            preferIpv6: preferIpv6,
          );
          replyTo.send({'ok': ok});
          return;
      }
      replyTo.send({'ok': false, 'error': 'unknown command'});
    } catch (e) {
      replyTo.send({'ok': false, 'error': e.toString()});
    }
  });
}

/// Backwards compatibility alias
@Deprecated('Use DohProxyService instead')
typedef EchProxyService = DohProxyService;

/// 网关启动参数快照，用于判断「配置是否变化到必须重启」。
///
/// 设计要点：
/// - 只放**启动期生效**的参数；运行态参数（reportBearer / networkSig /
///   selectStateJson / appVersion 等）不参与比较，避免无意义重启；
/// - 列表参数排序后比较，顺序变化不等于配置变化；
/// - CA 只比较 SHA-256，不把私钥原文塞进比较/日志路径（审计 R1）；
/// - 这是纯数据类，便于单测断言「只有 extraCoveredHosts 变化也要重启」。
class DohProxyStartConfig {
  const DohProxyStartConfig({
    required this.preferredPort,
    required this.enableDoh,
    required this.preferIPv6,
    required this.gatewayMode,
    required this.dohServer,
    required this.dohServerEch,
    required this.dohBootstrapSignature,
    required this.dohAuthSignature,
    required this.serverIp,
    required this.upstreamSignature,
    required this.caSignature,
    required this.mitmConnect,
    required this.h2Mitm,
    required this.browserTls,
    required this.dohRoutesUrl,
    required this.selectMode,
    required this.customNodes,
    required this.shareMeasurements,
    required this.extraCoveredHosts,
    required this.mitmHosts,
    required this.preconnectHosts,
    required this.fingerprintCachePath,
    required this.webviewUserAgent,
  });

  /// 从 [DohProxyService.start] 的原始入参构造快照。
  factory DohProxyStartConfig.of({
    required int preferredPort,
    required bool enableDoh,
    required bool preferIPv6,
    required bool gatewayMode,
    required String? dohServer,
    required String? dohServerEch,
    required String? dohBootstrapSignature,
    required String? dohAuthSignature,
    required String? serverIp,
    required String? upstreamSignature,
    required String? caCertPem,
    required String? caKeyPem,
    required bool mitmConnect,
    required bool h2Mitm,
    required bool browserTls,
    required String? dohRoutesUrl,
    required String selectMode,
    required List<String> customNodes,
    required bool shareMeasurements,
    required List<String> extraCoveredHosts,
    required List<String> mitmHosts,
    required List<String> preconnectHosts,
    required String? fingerprintCachePath,
    required String? webviewUserAgent,
  }) {
    return DohProxyStartConfig(
      preferredPort: preferredPort,
      enableDoh: enableDoh,
      preferIPv6: preferIPv6,
      gatewayMode: gatewayMode,
      dohServer: dohServer,
      dohServerEch: dohServerEch,
      dohBootstrapSignature: dohBootstrapSignature,
      dohAuthSignature: dohAuthSignature,
      serverIp: serverIp,
      upstreamSignature: upstreamSignature,
      caSignature: caSignatureOf(caCertPem, caKeyPem),
      mitmConnect: mitmConnect,
      h2Mitm: h2Mitm,
      browserTls: browserTls,
      dohRoutesUrl: dohRoutesUrl,
      selectMode: selectMode,
      customNodes: customNodes.join('\n'),
      shareMeasurements: shareMeasurements,
      extraCoveredHosts: _sortedJoin(extraCoveredHosts),
      mitmHosts: _sortedJoin(mitmHosts),
      preconnectHosts: _sortedJoin(preconnectHosts),
      fingerprintCachePath: fingerprintCachePath,
      webviewUserAgent: webviewUserAgent,
    );
  }

  final int preferredPort;
  final bool enableDoh;
  final bool preferIPv6;
  final bool gatewayMode;
  final String? dohServer;
  final String? dohServerEch;
  final String? dohBootstrapSignature;
  final String? dohAuthSignature;
  final String? serverIp;
  final String? upstreamSignature;

  /// CA 证书 + 私钥的 SHA-256；两者都为空时为 null。
  final String? caSignature;
  final bool mitmConnect;
  final bool h2Mitm;
  final bool browserTls;
  final String? dohRoutesUrl;
  final String selectMode;
  final String customNodes;
  final bool shareMeasurements;
  final String extraCoveredHosts;

  /// MITM/ECH 范围（排序后拼接，仅用于重启判定；实际值走 [DohProxyService.start]
  /// 的 mitmHosts 参数显式下发）。
  final String mitmHosts;
  final String preconnectHosts;
  final String? fingerprintCachePath;
  final String? webviewUserAgent;

  /// 进程模式（`doh_proxy_bin`）真正生效的启动参数子集，用于快照比较。
  ///
  /// 进程模式的命令行不支持加速范围/预连接/CA/浏览器指纹/UA/优选等字段，
  /// 这些设置在进程模式下不会生效；把它们从快照里排除，避免用户每改一次
  /// 设置就重启一次进程却没有任何效果（🟡7）。
  DohProxyStartConfig forProcessMode() => DohProxyStartConfig(
    preferredPort: preferredPort,
    enableDoh: enableDoh,
    preferIPv6: preferIPv6,
    gatewayMode: gatewayMode,
    dohServer: dohServer,
    dohServerEch: dohServerEch,
    dohBootstrapSignature: dohBootstrapSignature,
    dohAuthSignature: dohAuthSignature,
    serverIp: serverIp,
    upstreamSignature: upstreamSignature,
    caSignature: null,
    mitmConnect: mitmConnect,
    h2Mitm: h2Mitm,
    browserTls: false,
    dohRoutesUrl: dohRoutesUrl,
    selectMode: 'off',
    customNodes: '',
    shareMeasurements: false,
    extraCoveredHosts: '',
    mitmHosts: '',
    preconnectHosts: '',
    fingerprintCachePath: null,
    webviewUserAgent: null,
  );

  /// CA 变更判定用的摘要；不直接比较私钥字符串。
  static String? caSignatureOf(String? caCertPem, String? caKeyPem) {
    if (caCertPem == null && caKeyPem == null) return null;
    return sha256.convert(utf8.encode('$caCertPem\n$caKeyPem')).toString();
  }

  static String _sortedJoin(List<String> values) =>
      ([...values]..sort()).join('\n');

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DohProxyStartConfig &&
        other.preferredPort == preferredPort &&
        other.enableDoh == enableDoh &&
        other.preferIPv6 == preferIPv6 &&
        other.gatewayMode == gatewayMode &&
        other.dohServer == dohServer &&
        other.dohServerEch == dohServerEch &&
        other.dohBootstrapSignature == dohBootstrapSignature &&
        other.dohAuthSignature == dohAuthSignature &&
        other.serverIp == serverIp &&
        other.upstreamSignature == upstreamSignature &&
        other.caSignature == caSignature &&
        other.mitmConnect == mitmConnect &&
        other.h2Mitm == h2Mitm &&
        other.browserTls == browserTls &&
        other.dohRoutesUrl == dohRoutesUrl &&
        other.selectMode == selectMode &&
        other.customNodes == customNodes &&
        other.shareMeasurements == shareMeasurements &&
        other.extraCoveredHosts == extraCoveredHosts &&
        other.mitmHosts == mitmHosts &&
        other.preconnectHosts == preconnectHosts &&
        other.fingerprintCachePath == fingerprintCachePath &&
        other.webviewUserAgent == webviewUserAgent;
  }

  @override
  int get hashCode => Object.hashAll([
    preferredPort,
    enableDoh,
    preferIPv6,
    gatewayMode,
    dohServer,
    dohServerEch,
    dohBootstrapSignature,
    dohAuthSignature,
    serverIp,
    upstreamSignature,
    caSignature,
    mitmConnect,
    h2Mitm,
    browserTls,
    dohRoutesUrl,
    selectMode,
    customNodes,
    shareMeasurements,
    extraCoveredHosts,
    mitmHosts,
    preconnectHosts,
    fingerprintCachePath,
    webviewUserAgent,
  ]);
}
