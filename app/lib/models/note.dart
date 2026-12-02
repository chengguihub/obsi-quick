final RegExp _wikilinkRegExp = RegExp(r'(?<!\!)\[\[([^\]]+)\]\]');
final RegExp _embedImageRegExp = RegExp(r'\!\[\[([^\]]+)\]\]');
final RegExp _fencedCodeRegExp = RegExp(r'```[\s\S]*?```');
final RegExp _inlineCodeRegExp = RegExp(r'`[^`\n]+`');

/// Parses `[[wikilink]]` targets from Markdown body.
/// Supports `[[Note]]`, `[[Note|Alias]]`, `[[Note#Heading]]`, and `[[Folder/Note]]`.
/// Ignores image/file embeds (`![[...]]`).
List<String> extractWikilinks(String body) {
  if (body.isEmpty) return const [];
  final seen = <String>{};
  final result = <String>[];
  for (final match in _wikilinkRegExp.allMatches(body)) {
    final inner = match.group(1) ?? '';
    final target = _normalizeLinkTarget(inner);
    if (target.isNotEmpty && seen.add(target)) {
      result.add(target);
    }
  }
  return result;
}

String _normalizeLinkTarget(String rawInner) {
  var target = rawInner.split('|').first.split('#').first.trim();
  if (target.contains('/')) {
    target = target.split('/').last.trim();
  }
  return target;
}

/// Converts Obsidian wikilinks and embeds into standard Markdown links
/// while preserving fenced and inline code blocks.
String preprocessMarkdownForDisplay(String body, {String? assetBaseUrl}) {
  if (body.isEmpty) return '';

  final codeHolders = <String>[];
  var working = body.replaceAllMapped(_fencedCodeRegExp, (m) {
    final token = '\u0000CODEBLOCK_${codeHolders.length}\u0000';
    codeHolders.add(m.group(0)!);
    return token;
  });
  working = working.replaceAllMapped(_inlineCodeRegExp, (m) {
    final token = '\u0000CODEBLOCK_${codeHolders.length}\u0000';
    codeHolders.add(m.group(0)!);
    return token;
  });

  working = working.replaceAllMapped(_embedImageRegExp, (m) {
    final inner = m.group(1) ?? '';
    final parts = inner.split('|');
    final file = parts.first.trim();
    final alt = parts.length > 1 ? parts[1].trim() : file;
    if (assetBaseUrl != null && assetBaseUrl.isNotEmpty) {
      final cleanBase = assetBaseUrl.endsWith('/')
          ? assetBaseUrl.substring(0, assetBaseUrl.length - 1)
          : assetBaseUrl;
      final encoded = file.split('/').map(Uri.encodeComponent).join('/');
      return '![$alt]($cleanBase/api/asset/$encoded)';
    }
    return '[附件: $alt]';
  });

  working = working.replaceAllMapped(_wikilinkRegExp, (m) {
    final inner = m.group(1) ?? '';
    final pipeIdx = inner.indexOf('|');
    final rawTarget = pipeIdx >= 0 ? inner.substring(0, pipeIdx) : inner;
    final alias = pipeIdx >= 0 ? inner.substring(pipeIdx + 1).trim() : '';
    final target = _normalizeLinkTarget(rawTarget);
    if (target.isEmpty) return m.group(0)!;
    final display = alias.isNotEmpty
        ? alias
        : rawTarget.split('#').first.split('/').last.trim();
    final safeDisplay = display.replaceAll('[', r'\[').replaceAll(']', r'\]');
    return '[$safeDisplay](wikilink://${Uri.encodeComponent(target)})';
  });

  for (var i = 0; i < codeHolders.length; i++) {
    working = working.replaceAll('\u0000CODEBLOCK_$i\u0000', codeHolders[i]);
  }
  return working;
}

class NoteCard {
  final String id;
  final String path;
  final String title;
  final String folder;
  final String status;
  final String permanent;
  final String source;
  final String updated;
  final String updatedShort;
  final String etag;
  final String excerpt;
  final String body;
  final String raw;
  final Map<String, String> meta;
  late final List<String> links = extractWikilinks(body);

  NoteCard({
    required this.id,
    required this.path,
    required this.title,
    required this.folder,
    required this.status,
    required this.permanent,
    required this.source,
    required this.updated,
    required this.updatedShort,
    required this.etag,
    required this.excerpt,
    required this.body,
    required this.raw,
    required this.meta,
  });

  bool get isFeatured =>
      (folder == '1_我的观点与原则' ||
          folder == '2_现成话与好比喻' ||
          folder == '0_收件箱' ||
          folder == '根目录') &&
      !title.startsWith('00_更新日志');

  factory NoteCard.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['meta'];
    final parsedMeta = <String, String>{};
    if (rawMeta is Map) {
      for (final entry in rawMeta.entries) {
        if (entry.value != null) {
          parsedMeta[entry.key.toString()] = entry.value.toString();
        }
      }
    }
    return NoteCard(
      id: (json['id'] ?? json['path'] ?? '').toString(),
      path: (json['path'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      folder: (json['folder'] ?? '根目录').toString(),
      status: (json['status'] ?? '笔记').toString(),
      permanent: (json['permanent'] ?? '否').toString(),
      source: (json['source'] ?? '').toString(),
      updated: (json['updated'] ?? '').toString(),
      updatedShort: (json['updated_short'] ?? '').toString(),
      etag: (json['etag'] ?? '').toString(),
      excerpt: (json['excerpt'] ?? '').toString(),
      body: (json['body'] ?? '').toString(),
      raw: (json['raw'] ?? '').toString(),
      meta: parsedMeta,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'path': path,
      'title': title,
      'folder': folder,
      'status': status,
      'permanent': permanent,
      'source': source,
      'updated': updated,
      'updated_short': updatedShort,
      'etag': etag,
      'excerpt': excerpt,
      'body': body,
      'raw': raw,
      'meta': meta,
    };
  }

  NoteCard copyWith({
    String? etag,
    String? body,
    String? raw,
    String? excerpt,
    String? updated,
    String? updatedShort,
  }) {
    return NoteCard(
      id: id,
      path: path,
      title: title,
      folder: folder,
      status: status,
      permanent: permanent,
      source: source,
      updated: updated ?? this.updated,
      updatedShort: updatedShort ?? this.updatedShort,
      etag: etag ?? this.etag,
      excerpt: excerpt ?? this.excerpt,
      body: body ?? this.body,
      raw: raw ?? this.raw,
      meta: meta,
    );
  }
}

class GraphNode {
  final String id;
  final String title;
  final String folder;
  final String status;
  final String updatedShort;
  final List<String> links;

  const GraphNode({
    required this.id,
    required this.title,
    required this.folder,
    required this.status,
    required this.updatedShort,
    required this.links,
  });

  factory GraphNode.fromJson(Map<String, dynamic> json) {
    final rawLinks = json['links'];
    final parsedLinks = rawLinks is List
        ? rawLinks.map((e) => e.toString()).toList()
        : const <String>[];
    return GraphNode(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      folder: (json['folder'] ?? '根目录').toString(),
      status: (json['status'] ?? '笔记').toString(),
      updatedShort: (json['updated_short'] ?? '').toString(),
      links: parsedLinks,
    );
  }
}

class GraphEdge {
  final String source;
  final String target;

  const GraphEdge({required this.source, required this.target});

  factory GraphEdge.fromJson(Map<String, dynamic> json) {
    return GraphEdge(
      source: (json['source'] ?? '').toString(),
      target: (json['target'] ?? '').toString(),
    );
  }
}

class GraphData {
  final List<GraphNode> nodes;
  final List<GraphEdge> edges;

  const GraphData({required this.nodes, required this.edges});

  factory GraphData.fromJson(Map<String, dynamic> json) {
    final rawNodes = json['nodes'] as List? ?? const [];
    final rawEdges = json['edges'] as List? ?? const [];
    return GraphData(
      nodes: rawNodes
          .whereType<Map<String, dynamic>>()
          .map(GraphNode.fromJson)
          .toList(),
      edges: rawEdges
          .whereType<Map<String, dynamic>>()
          .map(GraphEdge.fromJson)
          .toList(),
    );
  }

  factory GraphData.fromNotes(List<NoteCard> notes) {
    final titleToId = <String, String>{};
    final lowerToId = <String, String>{};
    for (final n in notes) {
      titleToId.putIfAbsent(n.title, () => n.id);
      lowerToId.putIfAbsent(n.title.toLowerCase(), () => n.id);
    }

    final nodes = <GraphNode>[];
    final edges = <GraphEdge>[];
    final seenEdges = <String>{};

    for (final n in notes) {
      nodes.add(GraphNode(
        id: n.id,
        title: n.title,
        folder: n.folder,
        status: n.status,
        updatedShort: n.updatedShort,
        links: n.links,
      ));
      for (final linkTitle in n.links) {
        final targetId =
            titleToId[linkTitle] ?? lowerToId[linkTitle.toLowerCase()];
        if (targetId != null && targetId != n.id) {
          final pairKey = '${n.id}\u0000$targetId';
          if (seenEdges.add(pairKey)) {
            edges.add(GraphEdge(source: n.id, target: targetId));
          }
        }
      }
    }

    return GraphData(nodes: nodes, edges: edges);
  }
}
