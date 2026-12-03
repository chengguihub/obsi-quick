import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import '../models/note.dart';
import 'note_source.dart';

class ApiException implements Exception {
  final int statusCode;
  final String message;

  const ApiException(this.statusCode, this.message);

  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => 'ApiException($statusCode): $message';
}

class ConflictException extends ApiException {
  const ConflictException(String message) : super(409, message);
}

class HealthStatus {
  final String status;
  final int mdCount;
  final int assetCount;
  final String? lastSync;

  const HealthStatus({
    required this.status,
    required this.mdCount,
    required this.assetCount,
    this.lastSync,
  });

  factory HealthStatus.fromJson(Map<String, dynamic> json) {
    return HealthStatus(
      status: (json['status'] ?? 'unknown').toString(),
      mdCount: (json['md_count'] as num?)?.toInt() ?? 0,
      assetCount: (json['asset_count'] as num?)?.toInt() ?? 0,
      lastSync: json['last_sync']?.toString(),
    );
  }
}

class ApiService implements NoteSource {
  final String baseUrl;
  final String appToken;
  final http.Client _client;

  ApiService({
    required String baseUrl,
    this.appToken = '',
    http.Client? client,
  })  : baseUrl = _normalizeBaseUrl(baseUrl),
        _client = client ?? http.Client();

  @override
  SourceKind get kind => SourceKind.server;

  @override
  String get description => baseUrl;

  @override
  void dispose() {
    _client.close();
  }

  @override
  Future<void> refresh() async {
    if (!isConfigured) return;
    await refreshRemote();
  }

  @override
  Future<Uint8List?> loadAsset(String name) async {
    final cleanName =
        name.startsWith('/') ? name.substring(1) : name;
    final encoded = cleanName.split('/').map(Uri.encodeComponent).join('/');
    try {
      final resp = await _client
          .get(_uri('/api/asset/$encoded'), headers: authHeaders)
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return resp.bodyBytes;
      }
    } catch (_) {
      // 图片加载失败不该打断阅读，交给上层显示占位。
    }
    return null;
  }

  static String _normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  bool get isConfigured => baseUrl.isNotEmpty;

  Map<String, String> get authHeaders {
    final token = appToken.trim();
    if (token.isEmpty) return const {};
    return {
      'Authorization': 'Bearer $token',
      'X-App-Token': token,
    };
  }

  Uri _uri(String path, [Map<String, String>? queryParameters]) {
    if (!isConfigured) {
      throw const ApiException(0, '尚未配置服务器地址');
    }
    final parsed = Uri.parse('$baseUrl$path');
    if (queryParameters == null || queryParameters.isEmpty) {
      return parsed;
    }
    return parsed.replace(queryParameters: queryParameters);
  }

  Map<String, dynamic> _decodeJson(http.Response response) {
    final text = utf8.decode(response.bodyBytes);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      throw const ApiException(500, '服务端返回格式异常');
    }

    String detail = '请求失败 (${response.statusCode})';
    try {
      final errJson = jsonDecode(text);
      if (errJson is Map && errJson['detail'] != null) {
        detail = errJson['detail'].toString();
      }
    } catch (_) {
      if (text.trim().isNotEmpty && text.length < 200) {
        detail = text.trim();
      }
    }

    if (response.statusCode == 409) {
      throw ConflictException(detail);
    }
    if (response.statusCode == 401) {
      throw const ApiException(401, '访问令牌无效或未授权，请检查 App Token');
    }
    throw ApiException(response.statusCode, detail);
  }

  Future<HealthStatus> checkHealth() async {
    final resp = await _client
        .get(_uri('/health'), headers: authHeaders)
        .timeout(const Duration(seconds: 8));
    final json = _decodeJson(resp);
    return HealthStatus.fromJson(json);
  }

  Future<List<NoteCard>> fetchAllCards({
    String scope = 'all',
    Map<String, NoteCard> previous = const {},
  }) async {
    final resp = await _client
        .get(_uri('/api/cards', {'scope': scope}), headers: authHeaders)
        .timeout(const Duration(seconds: 20));
    final json = _decodeJson(resp);
    final rawCards = json['cards'] as List? ?? const [];
    return rawCards
        .whereType<Map<String, dynamic>>()
        .map(NoteCard.fromJson)
        .toList();
  }

  Future<GraphData> fetchGraph() async {
    final resp = await _client
        .get(_uri('/api/graph'), headers: authHeaders)
        .timeout(const Duration(seconds: 15));
    final json = _decodeJson(resp);
    return GraphData.fromJson(json);
  }

  Future<Map<String, dynamic>> refreshRemote() async {
    final resp = await _client
        .post(_uri('/api/refresh'), headers: authHeaders)
        .timeout(const Duration(seconds: 25));
    return _decodeJson(resp);
  }

  Future<NoteCard> updateNote({
    required String path,
    required String content,
    String? expectedEtag,
  }) async {
    final resp = await _client
        .put(
          _uri('/api/note'),
          headers: {
            ...authHeaders,
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: jsonEncode({
            'path': path,
            'content': content,
            'expected_etag': expectedEtag,
          }),
        )
        .timeout(const Duration(seconds: 12));
    final json = _decodeJson(resp);
    final noteJson = json['note'] as Map<String, dynamic>?;
    if (noteJson == null) {
      throw const ApiException(500, '服务端未返回更新后的笔记数据');
    }
    return NoteCard.fromJson(noteJson);
  }

  Future<NoteCard> createInbox({
    String? title,
    required String content,
    String? folder,
  }) async {
    final resp = await _client
        .post(
          _uri('/api/inbox'),
          headers: {
            ...authHeaders,
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: jsonEncode({
            'title': title ?? '',
            'content': content,
            if (folder != null && folder.trim().isNotEmpty)
              'folder': folder.trim(),
          }),
        )
        .timeout(const Duration(seconds: 12));
    final json = _decodeJson(resp);
    final noteJson = json['note'] as Map<String, dynamic>?;
    if (noteJson == null) {
      throw const ApiException(500, '服务端未返回新建的速记数据');
    }
    return NoteCard.fromJson(noteJson);
  }

  String buildAssetUrl(String assetName) {
    if (!isConfigured) return '';
    final cleanName = assetName.startsWith('/') ? assetName.substring(1) : assetName;
    final encoded = cleanName.split('/').map(Uri.encodeComponent).join('/');
    return '$baseUrl/api/asset/$encoded';
  }
}
