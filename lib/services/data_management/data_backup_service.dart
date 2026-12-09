import 'dart:convert';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/s.dart';
import '../migration_service.dart';
import '../storage/resilient_secure_storage.dart';
import '../../utils/share_utils.dart';

/// 数据备份导出/导入服务
///
/// ## v2:反白名单(排除清单)
///
/// v1 是前缀白名单(pref_/ai_/theme_/…),问题是**持续腐烂**:每加一个
/// 不在白名单前缀下的配置就静默漏备(实际审计发现主题字体/自定义配色、
/// 网页收藏、贴纸订阅、代理另一半 upstream_proxy_* 等十余项全漏,主题
/// 恢复"一半对一半错")。
///
/// v2 反转:**默认全备,只排除稳定类别**——缓存/派生、会话/凭证、
/// 设备绑定/运行态、一次性 UI 标记、迁移标记。新配置项自动纳入,
/// 失败模式从"用户丢配置"变成"备份文件多几个无害 key"。
/// 排除规则在导出与导入两侧都生效(防旧备份/手改文件把会话态灌回来)。
class DataBackupService {
  static final ResilientSecureStorage _secureStorage = ResilientSecureStorage();
  static const _apiKeyPrefix = 'ai_provider_key_';

  /// 排除前缀:命中即不备份。按类别分组,新增排除项时对号入座。
  static const _excludeKeyPrefixes = [
    // ── 缓存 / 派生数据(可重建,体积大或随会话变)──
    'ai_chat_session_messages_',
    'ai_chat_topic_sessions_',
    'ai_chat_all_sessions_index',
    'ai_post_review_guidelines_cache',
    'current_user_cache',
    'user_summary_cache',
    'cdk_user_info',
    'ldc_user_info',
    'update_', // update_cache / update_cache_time / update_etag
    'cfbrowser_update_',
    'sticker_market_', // 贴纸市场缓存(真配置 base_url 在下面精确回捞)
    'bookmark_last_full_sync_',
    'blob_image_cache_last_sweep',
    // ── 会话 / 凭证(跨设备无效或有害)──
    'linux_do_', // csrf_token / username
    'cookie_',
    '__secure_fallback__', // 安全存储迁移失败时残留的旧凭据，不能当普通设置导出
    'auth_passive_logout_history',
    'bg_shared_session_key',
    'one_time_password',
    'cfhub_probe_', // 探针上报令牌 / 绑定的账号 id(cfhub 按账号发,换机无效)
    'doh_accel_', // 加速服务的 Bearer 令牌、会员与设备绑定、退避状态(换机无效)
    // ── 设备绑定 / 运行态 ──
    'vpn_suppressed_',
    'per_device_cert_installed',
    'cert_use_per_device',
    'doh_select_state', // 本地优选的赢家 / ECH 钥匙(按当前网络测出来的,换机无意义)
    'window_', // 桌面端窗口几何(legacy keys)
    'download_items', // 含本机绝对文件路径，跨设备恢复会指向错误文件
    'download_segmented_', // 下载进行中/冷却状态不随备份迁移
    // ── 一次性 UI 标记(新设备应重新引导)──
    'onboarding_completed',
    'crashlytics_notice_shown',
    'doh_select_notice_version', // 本地优选首次说明已弹过的版本
    'cursor_swipe_hint_',
  ];

  /// 排除后缀:一次性引导标记的通用形态(xxx_guide_shown)。
  static const _excludeKeySuffixes = ['_guide_shown'];

  /// 被排除前缀误伤的真配置,精确回捞。
  static const _includeExactKeys = ['sticker_market_base_url'];

  /// 判断 key 是否应该被备份(导出与导入同一套规则)。
  static bool _shouldBackup(String key) {
    if (key.contains('_corrupt_')) return false;
    if (_includeExactKeys.contains(key)) return true;
    // 迁移完成标记:动态从 MigrationService 派生,不抄常量
    if (MigrationService.migrationKeys.contains(key)) return false;
    for (final prefix in _excludeKeyPrefixes) {
      if (key.startsWith(prefix)) return false;
    }
    for (final suffix in _excludeKeySuffixes) {
      if (key.endsWith(suffix)) return false;
    }
    return true;
  }

  /// 导出数据为 Map
  static Future<Map<String, dynamic>> exportData(
    SharedPreferences prefs,
  ) async {
    final pkg = await PackageInfo.fromPlatform();
    final data = <String, Map<String, dynamic>>{};

    for (final key in prefs.getKeys()) {
      if (!_shouldBackup(key)) continue;

      final value = prefs.get(key);
      if (value == null) continue;

      String type;
      dynamic serializedValue;

      if (value is bool) {
        type = 'bool';
        serializedValue = value;
      } else if (value is int) {
        type = 'int';
        serializedValue = value;
      } else if (value is double) {
        type = 'double';
        serializedValue = value;
      } else if (value is String) {
        type = 'String';
        serializedValue = value;
      } else if (value is List<String>) {
        type = 'StringList';
        serializedValue = value;
      } else {
        continue;
      }

      data[key] = {'type': type, 'value': serializedValue};
    }

    // 导出 AI 供应商 API Key（存储在 FlutterSecureStorage 中）。
    // 其余 SecureStorage 项(登录账密 / User-Api-Key 凭证)是设备绑定,
    // 刻意不导出。
    final apiKeys = await _exportApiKeys(prefs);

    return {
      'version': 2,
      'appVersion': pkg.version,
      'exportTime': DateTime.now().toIso8601String(),
      'data': data,
      if (apiKeys.isNotEmpty) 'apiKeys': apiKeys,
    };
  }

  /// 从 SecureStorage 中导出所有 AI 供应商的 API Key
  static Future<Map<String, String>> _exportApiKeys(
    SharedPreferences prefs,
  ) async {
    final apiKeys = <String, String>{};
    final providersJson = prefs.getString('ai_providers');
    if (providersJson == null) return apiKeys;

    try {
      final list = jsonDecode(providersJson) as List<dynamic>;
      for (final item in list) {
        final id = (item as Map<String, dynamic>)['id'] as String?;
        if (id == null) continue;
        final key = await _secureStorage.read(key: '$_apiKeyPrefix$id');
        if (key != null && key.isNotEmpty) {
          apiKeys[id] = key;
        }
      }
    } catch (_) {
      // 解析失败时跳过
    }
    return apiKeys;
  }

  /// 将导出数据写入临时文件，返回文件路径
  static Future<String> exportToFile(SharedPreferences prefs) async {
    final exportData = await DataBackupService.exportData(prefs);
    final jsonStr = const JsonEncoder.withIndent('  ').convert(exportData);

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final file = await ShareUtils.createOutboxFile(
      'fluxdo_backup_$timestamp.json',
    );
    await file.writeAsString(jsonStr);

    return file.path;
  }

  /// 从 Map 导入数据。
  ///
  /// 导入侧同样过 [_shouldBackup]:v1 旧备份(白名单时代)与手改文件
  /// 里可能混着会话态/缓存 key,一律过滤。
  ///
  /// 先整表预校验再写入：任一 key 的类型不符时抛 [FormatException]，
  /// 此时一个键都不会写，避免「导入失败但已留下半套设置」（审计 03-1）。
  static Future<void> importData(
    SharedPreferences prefs,
    Map<String, dynamic> backup,
  ) async {
    final data = backup['data'] as Map<String, dynamic>?;
    if (data == null) throw FormatException(S.current.backup_missingDataField);

    // 阶段 1：全部转换成功才进入写入阶段。
    final entries = _validateDataEntries(data);
    final apiKeys = _validateApiKeys(backup['apiKeys']);

    // 写入失败时恢复旧值；包括 setX 返回 false 的情况。
    final previous = {
      for (final entry in entries) entry.key: prefs.get(entry.key),
    };
    final oldApiKeys = <String, String?>{};
    for (final id in apiKeys.keys) {
      oldApiKeys[id] = await _secureStorage.read(key: '$_apiKeyPrefix$id');
    }
    final attempted = <String>[];
    final attemptedKeys = <String>[];
    try {
      for (final entry in entries) {
        attempted.add(entry.key);
        await _writePreference(
          prefs,
          entry.key,
          entry.type == 'double'
              ? (entry.value as num).toDouble()
              : entry.value,
        );
      }
      for (final entry in apiKeys.entries) {
        attemptedKeys.add(entry.key);
        await _secureStorage.write(
          key: '$_apiKeyPrefix${entry.key}',
          value: entry.value,
        );
      }
    } catch (_) {
      var restored = true;
      for (final id in attemptedKeys.reversed) {
        try {
          final value = oldApiKeys[id];
          if (value == null) {
            await _secureStorage.delete(key: '$_apiKeyPrefix$id');
          } else {
            await _secureStorage.write(key: '$_apiKeyPrefix$id', value: value);
          }
        } catch (_) {
          restored = false;
        }
      }
      for (final key in attempted.reversed) {
        try {
          await _writePreference(prefs, key, previous[key]);
        } catch (_) {
          restored = false;
        }
      }
      throw StateError(restored ? '导入失败，已恢复原有设置' : '导入失败，部分设置未能恢复，请保留备份并重试');
    }
  }

  static Future<void> _writePreference(
    SharedPreferences prefs,
    String key,
    Object? value,
  ) async {
    final bool saved;
    switch (value) {
      case null:
        saved = await prefs.remove(key);
      case bool value:
        saved = await prefs.setBool(key, value);
      case int value:
        saved = await prefs.setInt(key, value);
      case double value:
        saved = await prefs.setDouble(key, value);
      case String value:
        saved = await prefs.setString(key, value);
      case List value:
        saved = await prefs.setStringList(key, value.cast<String>());
      default:
        throw FormatException('无法写入备份中的设置类型');
    }
    if (!saved) throw StateError('设置写入失败');
  }

  /// 校验并转换 prefs 数据段；返回可直接写入的条目（未知类型沿用旧行为跳过）。
  static List<_ImportPrefEntry> _validateDataEntries(
    Map<String, dynamic> data,
  ) {
    final result = <_ImportPrefEntry>[];
    for (final entry in data.entries) {
      final key = entry.key;
      if (!_shouldBackup(key)) continue;
      final raw = entry.value;
      if (raw is! Map) {
        throw FormatException('备份中「$key」的记录格式不正确');
      }
      final item = Map<String, dynamic>.from(raw);
      final type = item['type'];
      if (type is! String) {
        throw FormatException('备份中「$key」缺少类型字段');
      }
      final value = item['value'];
      switch (type) {
        case 'bool':
          if (value is! bool) throw _typeError(key, type);
        case 'int':
          if (value is! int) throw _typeError(key, type);
        case 'double':
          if (value is! num) throw _typeError(key, type);
        case 'String':
          if (value is! String) throw _typeError(key, type);
        case 'StringList':
          if (value is! List || value.any((e) => e is! String)) {
            throw _typeError(key, type);
          }
        default:
          // 未来版本新增的类型：旧客户端忽略，不影响其余设置。
          continue;
      }
      result.add(_ImportPrefEntry(key, type, value));
    }
    return result;
  }

  static FormatException _typeError(String key, String type) =>
      FormatException('备份中「$key」的值不是合法的 $type');

  /// 校验 API Key 段；类型不符时在写入 prefs 之前就失败。
  static Map<String, String> _validateApiKeys(Object? raw) {
    if (raw == null) return const {};
    if (raw is! Map) {
      throw const FormatException('备份中的 API Key 段格式不正确');
    }
    final result = <String, String>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || value is! String) {
        throw const FormatException('备份中的 API Key 段格式不正确');
      }
      result[key] = value;
    }
    return result;
  }

  /// 从文件路径读取并解析备份数据
  static Future<Map<String, dynamic>> parseBackupFile(String filePath) async {
    final file = File(filePath);
    final content = await file.readAsString();
    final json = jsonDecode(content) as Map<String, dynamic>;

    // 基本校验(v1 / v2 结构相同,均可导入)
    if (json['version'] == null || json['data'] == null) {
      throw FormatException(S.current.backup_invalidFormat);
    }

    return json;
  }

  /// 测试钩子:暴露备份判定(仅测试用)。
  static bool debugShouldBackup(String key) => _shouldBackup(key);
}

/// 预校验通过、等待写入 SharedPreferences 的一条偏好。
class _ImportPrefEntry {
  const _ImportPrefEntry(this.key, this.type, this.value);

  final String key;
  final String type;
  final Object? value;
}
