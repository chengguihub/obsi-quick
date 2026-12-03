import 'dart:typed_data';

import '../models/note.dart';

/// 快曜的「数据来源」类型。
///
/// 设计原则：App 只关心「读得到 Obsidian 的 Markdown、改得回去」，
/// 不关心背后是自建服务端、手机本地文件夹，还是云盘 WebDAV。
enum SourceKind {
  /// 手机本地文件夹里的 Obsidian 库，零服务器、零配置，默认最推荐。
  local,

  /// 云盘 WebDAV（坚果云 / Nextcloud / 群晖 / 阿里云盘 WebDAV 等）。
  webdav,

  /// 自建 FastAPI 服务端（连 S3），功能最全，适合自己在家搭一套。
  server;

  static SourceKind parse(String? raw) {
    switch (raw) {
      case 'local':
        return SourceKind.local;
      case 'webdav':
        return SourceKind.webdav;
      default:
        return SourceKind.server;
    }
  }

  String get storageValue => name;

  String get label {
    switch (this) {
      case SourceKind.server:
        return '服务端';
      case SourceKind.local:
        return '本地文件夹';
      case SourceKind.webdav:
        return '云盘 WebDAV';
    }
  }

  String get hint {
    switch (this) {
      case SourceKind.server:
        return '自建服务端（连 S3），功能最全，适合自己搭一套';
      case SourceKind.local:
        return '直接读手机里的 Obsidian 库，不需要服务器';
      case SourceKind.webdav:
        return '连坚果云 / Nextcloud / 群晖等云盘，手机电脑自动同步';
    }
  }
}

/// 各数据源统一对外接口。
///
/// 上层（首页、设置页、速记、编辑器）只依赖这个接口，
/// 新增一种存储方式时不需要再动 UI 逻辑。
abstract class NoteSource {
  SourceKind get kind;

  /// 是否已配置完毕、可以开始同步。
  bool get isConfigured;

  /// 给人看的来源描述，例如 "本地 · /storage/emulated/0/Documents/我的库"。
  String get description;

  /// 手动刷新远端缓存。本地 / WebDAV 直接重新扫描，服务端会触发一次 S3 增量。
  Future<void> refresh();

  /// 拉取全库卡片；scope 为 `featured` 时只返回精选池（本地/WebDAV 由兴趣目录推算）。
  ///
  /// [previous] 是上一次同步的结果（按路径索引）。本地 / WebDAV 会用它跳过
  /// 没变过的文件：tag 对得上就直接复用上次的解析结果，一次同步从「全库重读」
  /// 变成「只读改过的那几篇」。
  Future<List<NoteCard>> fetchAllCards({
    String scope = 'all',
    Map<String, NoteCard> previous = const {},
  });

  /// 拉取双链关系图。拿不到时上层会退回用本地卡片推导。
  Future<GraphData> fetchGraph();

  /// 写回笔记正文，返回更新后的卡片。
  /// [expectedEtag] 非空时要先校验，内容已被别处改动则抛 ConflictException。
  Future<NoteCard> updateNote({
    required String path,
    required String content,
    String? expectedEtag,
  });

  /// 新建一条速记，默认写入收件箱目录。
  Future<NoteCard> createInbox({
    String? title,
    required String content,
    String? folder,
  });

  /// 按附件名或相对路径读取图片等资产，找不到返回 null。
  Future<Uint8List?> loadAsset(String name);

  /// 释放底层资源（http client 等）。
  void dispose() {}
}

/// 与服务端 `build_note_record()` 对齐的本地解析器。
///
/// 三种数据源都用它把原始 Markdown 变成同一形状的卡片，
/// 这样切换来源后界面、摘要、目录、状态标记完全一致。
class ObsidianNoteBuilder {
  static const int excerptMaxLen = 120;

  /// 拆 frontmatter。只做扁平 key: value 解析，够覆盖 Obsidian 常见写法，
  /// 不引入 yaml 依赖（嵌套结构在手机端笔记里极罕见）。
  static ParsedNote parse(String rawText) {
    var text = rawText;
    if (text.startsWith('\ufeff')) {
      text = text.substring(1);
    }
    if (text.startsWith('---\n') || text.startsWith('---\r\n')) {
      final lines = text.split('\n');
      var endIdx = -1;
      for (var i = 1; i < lines.length; i++) {
        if (lines[i].trim() == '---') {
          endIdx = i;
          break;
        }
      }
      if (endIdx > 0) {
        final meta = <String, String>{};
        for (var i = 1; i < endIdx; i++) {
          final line = lines[i];
          final trimmed = line.trim();
          if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
          final idx = trimmed.indexOf(':');
          if (idx <= 0) continue;
          final key = trimmed.substring(0, idx).trim();
          var value = trimmed.substring(idx + 1).trim();
          if (value.length >= 2 &&
              ((value.startsWith('"') && value.endsWith('"')) ||
                  (value.startsWith("'") && value.endsWith("'")))) {
            value = value.substring(1, value.length - 1);
          }
          if (key.isNotEmpty) meta[key] = value;
        }
        final body = lines.sublist(endIdx + 1).join('\n').replaceFirst(
              RegExp(r'^[\r\n]+'),
              '',
            );
        return ParsedNote(meta: meta, body: body);
      }
    }
    return ParsedNote(meta: const {}, body: text);
  }

  static String makeExcerpt(String body, {int maxLen = excerptMaxLen}) {
    final lines = <String>[];
    var total = 0;
    for (final rawLine in body.split('\n')) {
      var s = rawLine.trim();
      if (s.isEmpty ||
          s.startsWith('#') ||
          s.startsWith('---') ||
          s.startsWith('![[')) {
        continue;
      }
      s = s.replaceAllMapped(RegExp(r'\[\[([^\]]+)\]\]'), (m) => m.group(1)!);
      s = s.replaceAll(RegExp(r'[*_`>]+'), '').trim();
      if (s.isNotEmpty) {
        lines.add(s);
        total += s.length;
      }
      if (total >= maxLen) break;
    }
    final joined = lines.join(' ');
    return joined.length > maxLen ? '${joined.substring(0, maxLen)}…' : joined;
  }

  static String folderOf(String path) {
    final idx = path.indexOf('/');
    if (idx < 0) return '根目录';
    return path.substring(0, idx);
  }

  static String formatDt(DateTime dt) {
    final local = dt.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  static String formatDtShort(DateTime dt) {
    final local = dt.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(local.month)}-${two(local.day)}';
  }

  /// 生成一张卡片。`etag` 由调用方按存储特性给出（本地=大小+时间戳，WebDAV=ETag，服务端=原样）。
  static NoteCard build({
    required String path,
    required String rawText,
    required String etag,
    required DateTime modified,
  }) {
    final parsed = parse(rawText);
    final meta = parsed.meta;
    final body = parsed.body;

    final fileName = path.contains('/') ? path.split('/').last : path;
    final dotIdx = fileName.lastIndexOf('.');
    final title = dotIdx > 0 ? fileName.substring(0, dotIdx) : fileName;
    final folder = folderOf(path);

    var status = (meta['状态'] ?? '').trim();
    if (status.isEmpty) {
      status = folder == '根目录' ? '索引' : '笔记';
    }
    var permanent = (meta['常驻'] ?? '').trim();
    if (permanent.isEmpty) permanent = '否';

    return NoteCard(
      id: path,
      path: path,
      title: title,
      folder: folder,
      status: status,
      permanent: permanent,
      source: (meta['来源'] ?? '').trim(),
      updated: formatDt(modified),
      updatedShort: formatDtShort(modified),
      etag: etag,
      excerpt: makeExcerpt(body),
      body: body,
      raw: rawText,
      meta: meta,
    );
  }

  /// 按 `元数据.常驻 == 是` 或文件名/目录命中关键词推算精选池。
  /// 服务端有 FEATURED_FOLDERS 环境变量；本地/云盘模式退化为「常驻笔记 + 这几个常见目录」。
  static const List<String> defaultFeaturedFolderKeywords = [
    '观点与原则',
    '现成话与好比喻',
    '收件箱',
    'inbox',
  ];

  static bool isFeaturedNote(NoteCard note) {
    if (note.permanent == '是') return true;
    final folder = note.folder.toLowerCase();
    for (final keyword in defaultFeaturedFolderKeywords) {
      if (folder.contains(keyword.toLowerCase())) return true;
    }
    return false;
  }
}

class ParsedNote {
  final Map<String, String> meta;
  final String body;

  const ParsedNote({required this.meta, required this.body});
}

/// 统一的资产读取异常，避免各数据源把 http / io 细节漏到 UI。
class SourceException implements Exception {
  final String message;
  const SourceException(this.message);

  @override
  String toString() => message;
}
