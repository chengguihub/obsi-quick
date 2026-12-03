import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../models/note.dart';
import 'api_service.dart' show ApiException, ConflictException;
import 'note_source.dart';

/// 通过 WebDAV 直连云盘（坚果云 / Nextcloud / 群晖 / 阿里云盘 WebDAV 等）。
///
/// 适合「不想自己搭服务器，但手机和电脑需要真同步」的人：
/// 只要有一个支持 WebDAV 的网盘，填地址和账号密码即可。
class WebDavSource implements NoteSource {
  final String baseUrl;
  final String username;
  final String password;
  final String inboxFolder;
  final List<String> excludedPrefixes;
  final http.Client _client;

  WebDavSource({
    required String baseUrl,
    this.username = '',
    this.password = '',
    this.inboxFolder = 'Inbox',
    this.excludedPrefixes = const [
      '.obsidian/',
      '.obsidian-mcp/',
      '.trash/',
      '.git/',
    ],
    http.Client? client,
  })  : baseUrl = _normalize(baseUrl),
        _client = client ?? http.Client();

  static String _normalize(String raw) {
    var value = raw.trim();
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  @override
  SourceKind get kind => SourceKind.webdav;

  @override
  bool get isConfigured => baseUrl.isNotEmpty;

  @override
  String get description {
    if (!isConfigured) return '未填写 WebDAV 地址';
    final uri = Uri.tryParse(baseUrl);
    return uri == null ? baseUrl : '${uri.host}${uri.path}';
  }

  @override
  void dispose() {
    _client.close();
  }

  Map<String, String> get _authHeaders {
    if (username.isEmpty && password.isEmpty) return const {};
    final raw = '$username:$password';
    return {
      'Authorization': 'Basic ${base64Encode(utf8.encode(raw))}',
    };
  }

  String _absolute(String relPath) {
    final clean = relPath.replaceAll(RegExp(r'^/+'), '');
    if (clean.isEmpty) return baseUrl;
    final encoded = clean.split('/').map(Uri.encodeComponent).join('/');
    return '$baseUrl/$encoded';
  }

  @override
  Future<void> refresh() async {
    // WebDAV 没有服务端缓存，每次都实时列目录，无需额外动作。
  }

  /// 先探一次 PROPFIND，用于设置页的「测试连接」。
  Future<int> testConnection() async {
    final entries = await _listFolder('');
    return entries.length;
  }

  @override
  Future<List<NoteCard>> fetchAllCards({
    String scope = 'all',
    Map<String, NoteCard> previous = const {},
  }) async {
    if (!isConfigured) {
      throw const SourceException('还没有填写 WebDAV 地址');
    }
    final mdFiles = <_DavEntry>[];
    await _walk('', mdFiles, 0);

    // 先按 etag 分流：没改过的直接用上次的正文，不再下载。
    // 这一条把「每次同步整个库重下一遍」变成「只下改过的那几篇」，
    // 库大、网盘限速时差别是分钟级。
    final cards = <NoteCard>[];
    final pending = <_DavEntry>[];
    for (final entry in mdFiles) {
      final cached = previous[entry.path];
      if (cached != null &&
          entry.etag.isNotEmpty &&
          cached.etag == entry.etag &&
          cached.body.isNotEmpty) {
        cards.add(cached);
      } else {
        pending.add(entry);
      }
    }

    // 云盘对并发敏感，控制在小批并发，避免被限速或判定为爬虫。
    const batchSize = 6;
    for (var i = 0; i < pending.length; i += batchSize) {
      final batch = pending.sublist(
        i,
        i + batchSize > pending.length ? pending.length : i + batchSize,
      );
      final results = await Future.wait(batch.map(_loadCard));
      for (final card in results) {
        if (card != null) cards.add(card);
      }
    }

    if (scope != 'featured') return cards;
    return cards.where(ObsidianNoteBuilder.isFeaturedNote).toList();
  }

  @override
  Future<GraphData> fetchGraph() async {
    final cards = await fetchAllCards();
    return GraphData.fromNotes(cards);
  }

  @override
  Future<NoteCard> updateNote({
    required String path,
    required String content,
    String? expectedEtag,
  }) async {
    final uri = Uri.parse(_absolute(path));
    final request = http.Request('PUT', uri)
      ..headers.addAll({
        ..._authHeaders,
        'Content-Type': 'text/markdown; charset=utf-8',
        if (expectedEtag != null && expectedEtag.isNotEmpty)
          'If-Match': '"$expectedEtag"',
      })
      ..bodyBytes = utf8.encode(content);

    final streamed = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    final resp = await http.Response.fromStream(streamed);

    if (resp.statusCode == 412) {
      throw const ConflictException('这篇笔记在别处被改过了，请先同步再编辑');
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw ApiException(
        resp.statusCode,
        '写回云盘失败 (${resp.statusCode})',
      );
    }

    final stat = await _stat(path);
    return ObsidianNoteBuilder.build(
      path: path,
      rawText: content,
      etag: stat?.etag ?? '',
      modified: stat?.lastModified ?? DateTime.now(),
    );
  }

  @override
  Future<NoteCard> createInbox({
    String? title,
    required String content,
    String? folder,
  }) async {
    final targetFolder = (folder == null || folder.trim().isEmpty)
        ? inboxFolder
        : folder.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    await _ensureFolder(targetFolder);

    final now = DateTime.now();
    final stamp = '${now.year}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}-'
        '${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}'
        '${now.second.toString().padLeft(2, '0')}';
    final cleanTitle = (title ?? '').trim();
    final fileName = cleanTitle.isEmpty
        ? '速记-$stamp'
        : cleanTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-');
    final relPath = '$targetFolder/$fileName.md';

    final uri = Uri.parse(_absolute(relPath));
    final resp = await _client
        .put(
          uri,
          headers: {
            ..._authHeaders,
            'Content-Type': 'text/markdown; charset=utf-8',
          },
          body: utf8.encode(content),
        )
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw ApiException(resp.statusCode, '写入云盘失败 (${resp.statusCode})');
    }
    final stat = await _stat(relPath);
    return ObsidianNoteBuilder.build(
      path: relPath,
      rawText: content,
      etag: stat?.etag ?? '',
      modified: stat?.lastModified ?? now,
    );
  }

  @override
  Future<Uint8List?> loadAsset(String name) async {
    final clean = name.startsWith('/') ? name.substring(1) : name;
    // 先按相对路径直接拿，命中率最高；失败再按文件名在整库里找一次。
    final direct = await _getBytes(clean);
    if (direct != null) return direct;

    final base = clean.contains('/') ? clean.split('/').last : clean;
    final all = <String>[];
    final mdScratch = <_DavEntry>[];
    try {
      await _walk('', mdScratch, 0, collectAssets: all);
    } catch (_) {
      return null;
    }
    final lowered = base.toLowerCase();
    for (final abs in all) {
      if (abs.toLowerCase().endsWith('/$lowered')) {
        return _getBytes(abs);
      }
    }
    return null;
  }

  Future<Uint8List?> _getBytes(String relPath) async {
    try {
      final resp = await _client
          .get(Uri.parse(_absolute(relPath)), headers: _authHeaders)
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return resp.bodyBytes;
      }
    } catch (_) {
      // 图片失败不打断阅读。
    }
    return null;
  }

  Future<NoteCard?> _loadCard(_DavEntry entry) async {
    try {
      final resp = await _client
          .get(Uri.parse(_absolute(entry.path)), headers: _authHeaders)
          .timeout(const Duration(seconds: 25));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final rawText = utf8.decode(resp.bodyBytes, allowMalformed: true);
      return ObsidianNoteBuilder.build(
        path: entry.path,
        rawText: rawText,
        etag: entry.etag,
        modified: entry.lastModified,
      );
    } catch (_) {
      // 单篇失败跳过，避免整库同步失败。
      return null;
    }
  }

  Future<void> _walk(
    String relDir,
    List<_DavEntry> mdOut,
    int depth, {
    List<String>? collectAssets,
  }) async {
    if (depth > 8) return;
    final entries = await _listFolder(relDir);
    for (final entry in entries) {
      if (entry.isDir) {
        final lowered = '${entry.path.toLowerCase()}/';
        final skip = excludedPrefixes.any(
          (p) =>
              lowered.startsWith(p.toLowerCase()) ||
              lowered.contains('/${p.toLowerCase()}'),
        );
        if (skip) continue;
        if (entry.path.split('/').any((seg) => seg.startsWith('.'))) continue;
        await _walk(entry.path, mdOut, depth + 1, collectAssets: collectAssets);
        continue;
      }
      final lower = entry.path.toLowerCase();
      if (lower.endsWith('.md')) {
        mdOut.add(entry);
      } else if (collectAssets != null &&
          !lower.endsWith('.canvas') &&
          !lower.endsWith('.base')) {
        collectAssets.add(entry.path);
      }
    }
  }

  /// PROPFIND 列一层目录。`relDir` 为空表示库根。
  Future<List<_DavEntry>> _listFolder(String relDir) async {
    final uri = Uri.parse(relDir.isEmpty ? baseUrl : _absolute(relDir));
    final request = http.Request('PROPFIND', uri)
      ..headers.addAll({
        ..._authHeaders,
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8',
      })
      ..bodyBytes = utf8.encode(
        '<?xml version="1.0" encoding="utf-8"?>'
        '<d:propfind xmlns:d="DAV:">'
        '<d:prop>'
        '<d:resourcetype/>'
        '<d:getetag/>'
        '<d:getlastmodified/>'
        '<d:getcontentlength/>'
        '</d:prop>'
        '</d:propfind>',
      );

    final streamed = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    final resp = await http.Response.fromStream(streamed);

    if (resp.statusCode == 401) {
      throw const ApiException(401, 'WebDAV 账号或密码不正确');
    }
    if (resp.statusCode == 404) {
      throw const ApiException(404, 'WebDAV 地址不存在，请检查路径');
    }
    if (resp.statusCode != 207 && (resp.statusCode < 200 || resp.statusCode >= 300)) {
      throw ApiException(
        resp.statusCode,
        '云盘返回异常 (${resp.statusCode})，请确认地址是 WebDAV 入口',
      );
    }

    final results = <_DavEntry>[];
    final currentDir = relDir.replaceAll(RegExp(r'^/+|/+$'), '');
    // 用 pathSegments 比较（它一定是已解码的），避免中文 / 空格路径在
    // 不同服务器的编码风格下对不上。
    final baseSegments = Uri.parse(baseUrl)
        .pathSegments
        .where((seg) => seg.isNotEmpty)
        .toList();

    XmlDocument doc;
    try {
      doc = XmlDocument.parse(utf8.decode(resp.bodyBytes, allowMalformed: true));
    } catch (_) {
      throw const SourceException('云盘返回的不是有效 WebDAV 响应');
    }

    for (final response in doc.descendants.whereType<XmlElement>().where(
          (e) => e.name.local == 'response',
        )) {
      final hrefEl = _descendant(response, 'href');
      if (hrefEl == null) continue;
      final href = hrefEl.innerText.trim();
      if (href.isEmpty) continue;

      List<String> hrefSegments;
      try {
        hrefSegments = Uri.parse(href)
            .pathSegments
            .where((seg) => seg.isNotEmpty)
            .toList();
      } catch (_) {
        continue;
      }
      // PROPFIND 的第一条是目录自身，段数相等时直接跳过。
      if (hrefSegments.length <= baseSegments.length) continue;
      var prefixOk = true;
      for (var i = 0; i < baseSegments.length; i++) {
        if (hrefSegments[i] != baseSegments[i]) {
          prefixOk = false;
          break;
        }
      }
      if (!prefixOk) continue;

      final relativePath =
          hrefSegments.sublist(baseSegments.length).join('/');
      if (relativePath.isEmpty) continue;
      // 每次 PROPFIND 都会把「被请求的目录自身」放在第一条，
      // 不跳过的话会把它当成子目录反复递归进去。
      if (relativePath == currentDir) continue;

      final resourceType = _descendant(response, 'resourcetype');
      final isDir = resourceType != null &&
          resourceType.descendants
              .whereType<XmlElement>()
              .any((e) => e.name.local == 'collection');

      final etagRaw = _descendant(response, 'getetag')?.innerText.trim() ?? '';
      final etag = etagRaw.replaceAll('"', '');
      final lastModRaw =
          _descendant(response, 'getlastmodified')?.innerText.trim() ?? '';
      DateTime lastModified;
      try {
        lastModified = HttpDate.parse(lastModRaw);
      } catch (_) {
        lastModified = DateTime.now();
      }

      results.add(_DavEntry(
        path: relativePath,
        isDir: isDir,
        etag: etag,
        lastModified: lastModified,
      ));
    }
    return results;
  }

  Future<_DavEntry?> _stat(String relPath) async {
    final parent = relPath.contains('/')
        ? relPath.substring(0, relPath.lastIndexOf('/'))
        : '';
    try {
      final entries = await _listFolder(parent);
      for (final entry in entries) {
        if (entry.path == relPath) return entry;
      }
    } catch (_) {
      // 拿不到 stat 不影响写回成功，只是 etag 空一次。
    }
    return null;
  }

  Future<void> _ensureFolder(String relFolder) async {
    final segments = relFolder.split('/').where((s) => s.isNotEmpty).toList();
    var current = '';
    for (final segment in segments) {
      current = current.isEmpty ? segment : '$current/$segment';
      final uri = Uri.parse(_absolute(current));
      try {
        final resp = await _client
            .head(uri, headers: _authHeaders)
            .timeout(const Duration(seconds: 15));
        if (resp.statusCode >= 200 && resp.statusCode < 300) continue;
        if (resp.statusCode == 404 || resp.statusCode == 405) {
          final mk = await _client
              .send(http.Request('MKCOL', uri)..headers.addAll(_authHeaders))
              .timeout(const Duration(seconds: 15));
          final mkResp = await http.Response.fromStream(mk);
          if (mkResp.statusCode >= 400 && mkResp.statusCode != 405) {
            throw ApiException(mkResp.statusCode, '创建云盘目录失败');
          }
        }
      } catch (e) {
        if (e is ApiException) rethrow;
      }
    }
  }

  static XmlElement? _descendant(XmlElement parent, String localName) {
    for (final node in parent.descendants.whereType<XmlElement>()) {
      if (node.name.local == localName) return node;
    }
    return null;
  }
}

class _DavEntry {
  final String path;
  final bool isDir;
  final String etag;
  final DateTime lastModified;

  const _DavEntry({
    required this.path,
    required this.isDir,
    required this.etag,
    required this.lastModified,
  });
}
