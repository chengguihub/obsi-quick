import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../models/note.dart';
import 'api_service.dart' show ApiException, ConflictException;
import 'note_source.dart';

/// 直接读手机本地文件夹里的 Obsidian 库。
///
/// 这是给「没有服务器、也不想折腾」的人准备的最低门槛方式：
/// 手机上下载一个库、在 App 里选中这个文件夹，就能秒开、秒搜、速记。
/// 手机与电脑之间的同步交给 Syncthing / 坚果云客户端等现成工具。
class LocalFolderSource implements NoteSource {
  final String rootPath;
  final String inboxFolder;
  final List<String> excludedPrefixes;

  Map<String, String>? _assetIndex;

  LocalFolderSource({
    required this.rootPath,
    this.inboxFolder = 'Inbox',
    this.excludedPrefixes = const [
      '.obsidian/',
      '.obsidian-mcp/',
      '.trash/',
      '.git/',
    ],
  });

  @override
  SourceKind get kind => SourceKind.local;

  @override
  bool get isConfigured {
    if (rootPath.trim().isEmpty) return false;
    try {
      return Directory(rootPath).existsSync();
    } catch (_) {
      return false;
    }
  }

  @override
  String get description => isConfigured ? rootPath : '未选择笔记库文件夹';

  @override
  void dispose() {
    _assetIndex = null;
  }

  @override
  Future<void> refresh() async {
    // 本地库没有远端缓存，重新扫描即可，这里什么都不用做。
    _assetIndex = null;
  }

  @override
  Future<List<NoteCard>> fetchAllCards({
    String scope = 'all',
    Map<String, NoteCard> previous = const {},
  }) async {
    if (!isConfigured) {
      throw const SourceException('还没有选择笔记库文件夹');
    }
    final root = rootPath;
    final excluded = excludedPrefixes;
    // 上次同步的结果按路径带进 isolate：文件大小和修改时间都没变就
    // 直接复用上次的解析结果，不用把整库重新读一遍。
    final known = <String, Map<String, dynamic>>{
      for (final entry in previous.entries)
        if (entry.value.etag.isNotEmpty && entry.value.body.isNotEmpty)
          entry.key: entry.value.toJson(),
    };
    final List<Map<String, dynamic>> raw;
    try {
      raw = await Isolate.run(() => scanVaultSync(root, excluded, known));
    } on FileSystemException catch (e) {
      throw SourceException('读取文件夹失败：${e.osError?.message ?? e.message}');
    }
    final cards = raw.map(NoteCard.fromJson).toList();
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
    final file = File('$rootPath/$path');
    if (!file.existsSync()) {
      throw const ApiException(404, '笔记已被移动或删除');
    }
    if (expectedEtag != null && expectedEtag.isNotEmpty) {
      final stat = file.statSync();
      final currentEtag = _etagOf(stat);
      if (currentEtag != expectedEtag) {
        throw const ConflictException('这篇笔记在别处被改过了，请先同步再编辑');
      }
    }
    await file.writeAsString(content, flush: true);
    final stat = file.statSync();
    return ObsidianNoteBuilder.build(
      path: path,
      rawText: content,
      etag: _etagOf(stat),
      modified: stat.modified,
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
    final dir = Directory('$rootPath/$targetFolder');
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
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
    final file = File('$rootPath/$relPath');
    if (file.existsSync()) {
      throw const ApiException(409, '同名速记已存在，请换个标题');
    }
    await file.writeAsString(content, flush: true);
    final stat = file.statSync();
    return ObsidianNoteBuilder.build(
      path: relPath,
      rawText: content,
      etag: _etagOf(stat),
      modified: stat.modified,
    );
  }

  @override
  Future<Uint8List?> loadAsset(String name) async {
    final index = await _ensureAssetIndex();
    for (final candidate in _assetCandidates(name)) {
      final direct = File('$rootPath/$candidate');
      try {
        if (direct.existsSync()) {
          return await direct.readAsBytes();
        }
      } catch (_) {
        continue;
      }
      final base =
          candidate.contains('/') ? candidate.split('/').last : candidate;
      final hit = index[base.toLowerCase()];
      if (hit != null) {
        try {
          return await File(hit).readAsBytes();
        } catch (_) {
          continue;
        }
      }
    }
    return null;
  }

  /// 不同 Markdown 解析器对链接的编码处理不一致，可能多解一层 %。
  /// 这里把「原样 / 解码一次 / 解码两次」都试一下，避免中文文件名读不到。
  static List<String> _assetCandidates(String name) {
    final cleaned = name.startsWith('/') ? name.substring(1) : name;
    final result = <String>[cleaned];
    for (var i = 0; i < 2; i++) {
      final prev = result.last;
      if (!prev.contains('%')) break;
      try {
        final decoded = Uri.decodeComponent(prev);
        if (decoded == prev) break;
        result.add(decoded);
      } catch (_) {
        break;
      }
    }
    return result;
  }

  Future<Map<String, String>> _ensureAssetIndex() async {
    final cached = _assetIndex;
    if (cached != null) return cached;
    final root = rootPath;
    final excluded = excludedPrefixes;
    try {
      final map = await Isolate.run(() => indexAssetsSync(root, excluded));
      _assetIndex = map;
      return map;
    } catch (_) {
      _assetIndex = const {};
      return const {};
    }
  }

  static String _etagOf(FileStat stat) =>
      '${stat.size}-${stat.modified.millisecondsSinceEpoch}';
}

const Set<String> _skippedFileExt = {
  '.md',
  '.canvas',
  '.base',
  '.tmp',
  '.part',
};

bool _isExcluded(String relPath, List<String> excluded) {
  final lower = relPath.toLowerCase();
  for (final prefix in excluded) {
    if (lower.startsWith(prefix.toLowerCase())) return true;
    if (lower.contains('/${prefix.toLowerCase()}')) return true;
  }
  return false;
}

/// 在后台 isolate 里递归扫库，返回可直接交给 `NoteCard.fromJson` 的 Map。
///
/// 顶层函数：`Isolate.run` 只能捕获可发送的局部变量，不能带上 `this`。
List<Map<String, dynamic>> scanVaultSync(
  String rootPath,
  List<String> excludedPrefixes, [
  Map<String, Map<String, dynamic>> knownCards = const {},
]) {
  final root = Directory(rootPath);
  if (!root.existsSync()) {
    throw FileSystemException('笔记库文件夹不存在', rootPath);
  }
  final result = <Map<String, dynamic>>[];

  for (final entity in root.listSync(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final absPath = entity.path.replaceAll('\\', '/');
    final relPath = absPath.substring(rootPath.replaceAll('\\', '/').length + 1);
    if (relPath.isEmpty) continue;
    if (!relPath.toLowerCase().endsWith('.md')) continue;
    if (_isExcluded(relPath, excludedPrefixes)) continue;
    // Obsidian 的隐藏目录（.obsidian / .trash 等）一律不收。
    if (relPath.split('/').any((seg) => seg.startsWith('.'))) continue;

    try {
      final stat = entity.statSync();
      if (stat.size == 0) continue;
      final etag = '${stat.size}-${stat.modified.millisecondsSinceEpoch}';
      // 大小 + 修改时间都没变，说明这篇没动过，上次解析好的结果直接拿来用。
      final cached = knownCards[relPath];
      if (cached != null && cached['etag'] == etag) {
        result.add(cached);
        continue;
      }
      final rawText = entity.readAsStringSync();
      final note = ObsidianNoteBuilder.build(
        path: relPath,
        rawText: rawText,
        etag: etag,
        modified: stat.modified,
      );
      result.add(note.toJson());
    } catch (_) {
      // 单篇读不出来（编码异常 / 权限不足）不该拖垮整个库。
      continue;
    }
  }

  result.sort((a, b) {
    final fa = (a['folder'] ?? '').toString();
    final fb = (b['folder'] ?? '').toString();
    if (fa != fb) return fa.compareTo(fb);
    return (a['title'] ?? '').toString().compareTo((b['title'] ?? '').toString());
  });
  return result;
}

/// 建立「文件名小写 → 绝对路径」的资产索引，供图片按 `![[图片.png]]` 反查。
Map<String, String> indexAssetsSync(
  String rootPath,
  List<String> excludedPrefixes,
) {
  final root = Directory(rootPath);
  if (!root.existsSync()) return const {};
  final map = <String, String>{};
  for (final entity in root.listSync(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final absPath = entity.path.replaceAll('\\', '/');
    final relPath = absPath.substring(rootPath.replaceAll('\\', '/').length + 1);
    if (relPath.isEmpty) continue;
    if (_isExcluded(relPath, excludedPrefixes)) continue;
    if (relPath.split('/').any((seg) => seg.startsWith('.'))) continue;
    final dot = relPath.lastIndexOf('.');
    final ext = dot >= 0 ? relPath.substring(dot).toLowerCase() : '';
    if (_skippedFileExt.contains(ext)) continue;
    final base = relPath.split('/').last.toLowerCase();
    map.putIfAbsent(base, () => entity.path);
  }
  return map;
}
