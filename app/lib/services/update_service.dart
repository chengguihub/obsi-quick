import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../theme/app_themes.dart';

const String kAppVersion = '1.4.1';
const String kGithubRepo = 'chengguihub/obsi-quick';

class UpdateInfo {
  final String version;
  final String tag;
  final String notes;
  final String apkName;
  final String apkUrl;
  final int size;

  const UpdateInfo({
    required this.version,
    required this.tag,
    required this.notes,
    required this.apkName,
    required this.apkUrl,
    required this.size,
  });

  factory UpdateInfo.fromServerJson(Map<String, dynamic> json) {
    final tag = (json['tag'] ?? '').toString().trim();
    final rawVer = (json['version'] ?? tag).toString().trim();
    final version = rawVer.replaceFirst(RegExp(r'^[vV]'), '');
    return UpdateInfo(
      version: version,
      tag: tag.isNotEmpty ? tag : 'v$version',
      notes: (json['notes'] ?? '').toString().trim(),
      apkName: (json['apk_name'] ?? 'obsi-quick-update.apk').toString(),
      apkUrl: (json['apk_url'] ?? '').toString(),
      size: (json['size'] as num?)?.toInt() ?? 0,
    );
  }

  factory UpdateInfo.fromGithubJson(Map<String, dynamic> json) {
    final tag = (json['tag_name'] ?? '').toString().trim();
    final version = tag.replaceFirst(RegExp(r'^[vV]'), '');
    final assets = json['assets'] as List? ?? const [];
    Map<String, dynamic>? apkAsset;
    for (final item in assets) {
      if (item is Map<String, dynamic>) {
        final name = (item['name'] ?? '').toString().toLowerCase();
        if (name.endsWith('.apk')) {
          apkAsset = item;
          break;
        }
      }
    }
    if (apkAsset == null) {
      throw Exception('最新 Release 暂未附带 APK 安装包');
    }
    return UpdateInfo(
      version: version,
      tag: tag,
      notes: (json['body'] ?? '').toString().trim(),
      apkName: (apkAsset['name'] ?? 'obsi-quick-$tag.apk').toString(),
      apkUrl: (apkAsset['browser_download_url'] ?? '').toString(),
      size: (apkAsset['size'] as num?)?.toInt() ?? 0,
    );
  }
}

List<int> _parseSemverParts(String version) {
  final cleaned = version
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split('+')
      .first
      .split('-')
      .first;
  if (cleaned.isEmpty) return const [0];
  return cleaned
      .split('.')
      .map((s) => int.tryParse(s.trim()) ?? 0)
      .toList();
}

/// Returns true when [remote] is strictly newer than [local].
bool isNewerVersion(String remote, String local) {
  final r = _parseSemverParts(remote);
  final l = _parseSemverParts(local);
  final len = r.length > l.length ? r.length : l.length;
  for (var i = 0; i < len; i++) {
    final rv = i < r.length ? r[i] : 0;
    final lv = i < l.length ? l[i] : 0;
    if (rv > lv) return true;
    if (rv < lv) return false;
  }
  return false;
}

class UpdateService {
  static String _normalizeBase(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static Map<String, String> _authHeaders(String appToken) {
    final token = appToken.trim();
    if (token.isEmpty) return const {};
    return {
      'Authorization': 'Bearer $token',
      'X-App-Token': token,
    };
  }

  /// Checks GitHub directly first, falling back to self-hosted server proxy.
  static Future<UpdateInfo?> checkForUpdate({
    String serverBaseUrl = '',
    String appToken = '',
  }) async {
    UpdateInfo? latest;
    Object? lastError;

    // 1. Direct GitHub API (5s timeout)
    try {
      final ghUri = Uri.parse(
        'https://api.github.com/repos/$kGithubRepo/releases/latest',
      );
      final resp = await http.get(
        ghUri,
        headers: const {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'ObsiQuick/$kAppVersion',
        },
      ).timeout(const Duration(seconds: 5));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
        if (decoded is Map<String, dynamic>) {
          latest = UpdateInfo.fromGithubJson(decoded);
        }
      } else {
        lastError = Exception('GitHub 返回 HTTP ${resp.statusCode}');
      }
    } catch (e) {
      lastError = e;
    }

    // 2. Fallback to user's self-hosted server proxy when available
    final normalizedServer = _normalizeBase(serverBaseUrl);
    if (latest == null && normalizedServer.isNotEmpty) {
      try {
        final srvUri = Uri.parse('$normalizedServer/api/app-update/latest');
        final resp = await http
            .get(srvUri, headers: _authHeaders(appToken))
            .timeout(const Duration(seconds: 10));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
          if (decoded is Map<String, dynamic>) {
            latest = UpdateInfo.fromServerJson(decoded);
          }
        } else {
          lastError = Exception('服务端更新接口返回 HTTP ${resp.statusCode}');
        }
      } catch (e) {
        lastError = e;
      }
    }

    if (latest == null) {
      throw lastError ?? Exception('检查更新失败，请稍后再试');
    }

    if (isNewerVersion(latest.version, kAppVersion)) {
      return latest;
    }
    return null;
  }

  static Future<void> _downloadStreamToFile({
    required Uri uri,
    required Map<String, String> headers,
    required File targetFile,
    required int fallbackTotalBytes,
    required void Function(double? progress, int received, int total) onProgress,
  }) async {
    final client = http.Client();
    try {
      final request = http.Request('GET', uri);
      request.headers.addAll(headers);
      final response =
          await client.send(request).timeout(const Duration(seconds: 15));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('下载失败 (HTTP ${response.statusCode})');
      }

      final total = (response.contentLength ?? 0) > 0
          ? response.contentLength!
          : fallbackTotalBytes;
      var received = 0;
      final sink = targetFile.openWrite();
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          onProgress(
            total > 0 ? (received / total).clamp(0.0, 1.0) : null,
            received,
            total,
          );
        }
      } finally {
        await sink.close();
      }
    } finally {
      client.close();
    }
  }

  /// Downloads APK (GitHub direct first, then server proxy) and opens installer.
  static Future<void> downloadAndInstall(
    UpdateInfo info, {
    required void Function(double? progress, int receivedBytes, int totalBytes)
        onProgress,
    String serverBaseUrl = '',
    String appToken = '',
  }) async {
    final tempDir = await getTemporaryDirectory();
    final safeName = info.apkName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final file = File('${tempDir.path}/$safeName');
    if (await file.exists()) {
      await file.delete();
    }

    var downloaded = false;
    Object? lastError;

    if (info.apkUrl.isNotEmpty) {
      try {
        await _downloadStreamToFile(
          uri: Uri.parse(info.apkUrl),
          headers: const {'User-Agent': 'ObsiQuick/$kAppVersion'},
          targetFile: file,
          fallbackTotalBytes: info.size,
          onProgress: onProgress,
        );
        downloaded = true;
      } catch (e) {
        lastError = e;
      }
    }

    final normalizedServer = _normalizeBase(serverBaseUrl);
    if (!downloaded && normalizedServer.isNotEmpty) {
      try {
        await _downloadStreamToFile(
          uri: Uri.parse('$normalizedServer/api/app-update/download'),
          headers: _authHeaders(appToken),
          targetFile: file,
          fallbackTotalBytes: info.size,
          onProgress: onProgress,
        );
        downloaded = true;
      } catch (e) {
        lastError = e;
      }
    }

    if (!downloaded) {
      throw lastError ?? Exception('APK 下载失败');
    }

    final openResult = await OpenFilex.open(
      file.path,
      type: 'application/vnd.android.package-archive',
    );
    if (openResult.type != ResultType.done) {
      throw Exception('无法拉起系统安装器：${openResult.message}');
    }
  }

  /// Shared dialog flow for confirming, downloading, and installing an update.
  static Future<void> promptAndInstallUpdate({
    required BuildContext context,
    required UpdateInfo info,
    required AppThemeSpec theme,
    required String serverBaseUrl,
    required String appToken,
    VoidCallback? onDismissed,
  }) async {
    final sizeMb = info.size > 0
        ? '${(info.size / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '未知大小';

    final shouldUpdate = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: theme.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          '发现新版本 v${info.version}',
          style: TextStyle(
            color: theme.ink,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '当前版本：v$kAppVersion · 安装包：$sizeMb',
              style: TextStyle(color: theme.muted, fontSize: 12.5),
            ),
            if (info.notes.isNotEmpty) ...[
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 180),
                child: SingleChildScrollView(
                  child: Text(
                    info.notes,
                    style: TextStyle(
                      color: theme.body,
                      fontSize: 13.5,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              onDismissed?.call();
              Navigator.of(ctx).pop(false);
            },
            child: Text('暂不更新', style: TextStyle(color: theme.muted)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: theme.accent,
              foregroundColor:
                  theme.isDark ? const Color(0xFF111111) : Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('立即更新'),
          ),
        ],
      ),
    );

    if (shouldUpdate != true || !context.mounted) return;

    double? progress;
    var receivedBytes = 0;
    var totalBytes = info.size;
    StateSetter? setDialogState;
    var dialogClosed = false;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          setDialogState = setState;
          final pctText = progress != null
              ? '${(progress! * 100).round()}%'
              : '连接中…';
          final mbText = totalBytes > 0
              ? '${(receivedBytes / (1024 * 1024)).toStringAsFixed(1)} / ${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
              : '${(receivedBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
          return AlertDialog(
            backgroundColor: theme.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            title: Text(
              '正在下载 v${info.version}',
              style: TextStyle(
                color: theme.ink,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(
                  value: progress,
                  color: theme.accent,
                  backgroundColor: theme.surfaceSub,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(4),
                ),
                const SizedBox(height: 10),
                Text(
                  '$pctText · $mbText',
                  style: TextStyle(color: theme.muted, fontSize: 12.5),
                ),
              ],
            ),
          );
        },
      ),
    ).then((_) => dialogClosed = true);

    try {
      await downloadAndInstall(
        info,
        serverBaseUrl: serverBaseUrl,
        appToken: appToken,
        onProgress: (p, rec, tot) {
          progress = p;
          receivedBytes = rec;
          if (tot > 0) totalBytes = tot;
          setDialogState?.call(() {});
        },
      );
      if (context.mounted && !dialogClosed) {
        Navigator.of(context, rootNavigator: true).pop();
      }
    } catch (e) {
      if (context.mounted && !dialogClosed) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('更新失败：$e')),
        );
      }
    }
  }
}
