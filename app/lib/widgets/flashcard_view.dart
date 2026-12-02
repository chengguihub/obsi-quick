import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import '../models/note.dart';
import '../theme/app_themes.dart';

/// 超过这个字数的笔记不再一次性排版，改用分块懒加载渲染。
/// 线上库里有 111 万字的《聊天记录整理2》，一次性丢给 flutter_markdown 会把
/// 主线程堵死几十秒，表现为点开就"卡死"。
const int kLongNoteLazyThreshold = 12000;

/// 分块大小（按字符估算），只有滚动到的那几块才会被解析和排版。
const int kLongNoteChunkChars = 4000;

/// 把长 Markdown 按空行切成若干块，代码块（``` / ~~~）内部不切开，
/// 保证每块的语法自成一体，可以单独交给 MarkdownBody 渲染。
List<String> splitMarkdownIntoChunks(
  String source, {
  int maxChars = kLongNoteChunkChars,
}) {
  if (source.isEmpty) return const <String>[];
  final chunks = <String>[];
  final buffer = StringBuffer();
  var bufferLen = 0;
  var inFence = false;

  void flush() {
    final text = buffer.toString().trimRight();
    if (text.trim().isNotEmpty) chunks.add(text);
    buffer.clear();
    bufferLen = 0;
  }

  for (final line in source.split('\n')) {
    final trimmed = line.trimLeft();
    final isFenceLine = trimmed.startsWith('```') || trimmed.startsWith('~~~');
    buffer.writeln(line);
    bufferLen += line.length + 1;
    if (isFenceLine) inFence = !inFence;
    if (inFence) continue;
    if (bufferLen >= maxChars && line.trim().isEmpty) {
      flush();
    } else if (bufferLen >= maxChars * 3) {
      // 整段没有空行的极端情况，硬切一刀，避免出现巨型块。
      flush();
    }
  }
  flush();
  return chunks.isEmpty ? <String>[source] : chunks;
}

/// 预处理结果缓存：PageView 每次重建都会重新走一遍 `preprocessMarkdownForDisplay`，
/// 对几十万字的笔记来说完全是白烧 CPU。
final Map<String, String> _processedMarkdownCache = <String, String>{};

String _cachedPreprocess(NoteCard note, String? assetBaseUrl) {
  final key = '${note.id}|${note.etag}|${assetBaseUrl == null ? 'off' : 'on'}';
  final cached = _processedMarkdownCache[key];
  if (cached != null) return cached;
  final processed = preprocessMarkdownForDisplay(
    note.body,
    assetBaseUrl: assetBaseUrl,
  );
  if (_processedMarkdownCache.length >= 6) {
    _processedMarkdownCache.remove(_processedMarkdownCache.keys.first);
  }
  _processedMarkdownCache[key] = processed;
  return processed;
}

void _openMarkdownLink(
  BuildContext context,
  String? href,
  ValueChanged<String> onTapWikilink,
) {
  if (href == null) return;
  if (href.startsWith('wikilink://')) {
    final target = Uri.decodeComponent(href.substring('wikilink://'.length));
    onTapWikilink(target);
  } else {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('外部链接: $href')),
    );
  }
}

class FlashcardView extends StatefulWidget {
  final List<NoteCard> cards;
  final int currentIndex;
  final AppThemeSpec theme;
  final double fontSize;
  final String? assetBaseUrl;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<String> onTapWikilink;
  final ValueChanged<NoteCard> onEditNote;

  const FlashcardView({
    super.key,
    required this.cards,
    required this.currentIndex,
    required this.theme,
    required this.fontSize,
    required this.assetBaseUrl,
    required this.onPageChanged,
    required this.onTapWikilink,
    required this.onEditNote,
  });

  @override
  State<FlashcardView> createState() => _FlashcardViewState();
}

class _FlashcardViewState extends State<FlashcardView> {
  late PageController _pageController;

  /// 程序化跳页（搜索/双链跳转）会触发一次 onPageChanged，这里把它吞掉，
  /// 否则父级 setState 又反过来打断动画，形成来回抖动。
  bool _ignoreNextPageCallback = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(
      initialPage: widget.currentIndex.clamp(0, (widget.cards.length - 1).clamp(0, 999999)),
      viewportFraction: 0.94,
    );
  }

  @override
  void didUpdateWidget(covariant FlashcardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.cards.isEmpty) return;
    final target = widget.currentIndex.clamp(0, widget.cards.length - 1);
    if (!_pageController.hasClients) return;
    final currentPage = _pageController.page?.round() ?? target;
    if (currentPage == target) return;
    final externalJump = oldWidget.currentIndex != widget.currentIndex ||
        oldWidget.cards.length != widget.cards.length;
    if (!externalJump) return;
    if ((target - currentPage).abs() > 1) {
      // 跨多张一律硬切：animateToPage 会把途经的每一张卡片都实例化一遍，
      // 从第 3 张跳到第 150 张时等于瞬间排版上百篇笔记，必然卡死。
      _ignoreNextPageCallback = true;
      _pageController.jumpToPage(target);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ignoreNextPageCallback = false;
      });
    } else {
      _pageController.animateToPage(
        target,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.cards.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.auto_stories_outlined,
                size: 46,
                color: alphaColor(widget.theme.muted, 0.7),
              ),
              const SizedBox(height: 14),
              Text(
                '暂无可阅读的笔记卡片',
                style: TextStyle(
                  color: widget.theme.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '点击右上角设置连接服务端并同步，或点击右下角 + 记一条速记。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: widget.theme.muted,
                  fontSize: 13.5,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return PageView.builder(
      controller: _pageController,
      physics: const BouncingScrollPhysics(),
      itemCount: widget.cards.length,
      onPageChanged: (index) {
        if (_ignoreNextPageCallback) {
          _ignoreNextPageCallback = false;
          return;
        }
        HapticFeedback.selectionClick();
        widget.onPageChanged(index);
      },
      itemBuilder: (context, index) {
        final note = widget.cards[index];
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: _SingleNoteCard(
            note: note,
            theme: widget.theme,
            fontSize: widget.fontSize,
            assetBaseUrl: widget.assetBaseUrl,
            onTapWikilink: widget.onTapWikilink,
            onEdit: () => widget.onEditNote(note),
          ),
        );
      },
    );
  }
}

class _SingleNoteCard extends StatelessWidget {
  final NoteCard note;
  final AppThemeSpec theme;
  final double fontSize;
  final String? assetBaseUrl;
  final ValueChanged<String> onTapWikilink;
  final VoidCallback onEdit;

  const _SingleNoteCard({
    required this.note,
    required this.theme,
    required this.fontSize,
    required this.assetBaseUrl,
    required this.onTapWikilink,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final folderColor = AppThemes.folderColor(note.folder);
    final processedBody = _cachedPreprocess(note, assetBaseUrl);

    final mdStyle = MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
      p: TextStyle(
        color: theme.body,
        fontSize: fontSize,
        height: 1.78,
      ),
      h1: TextStyle(
        color: theme.ink,
        fontSize: fontSize + 5,
        fontWeight: FontWeight.w700,
        height: 1.4,
      ),
      h2: TextStyle(
        color: theme.ink,
        fontSize: fontSize + 3,
        fontWeight: FontWeight.w600,
        height: 1.45,
      ),
      h3: TextStyle(
        color: theme.ink,
        fontSize: fontSize + 1.5,
        fontWeight: FontWeight.w600,
        height: 1.45,
      ),
      strong: TextStyle(
        color: theme.ink,
        fontWeight: FontWeight.w700,
      ),
      em: TextStyle(
        color: theme.body,
        fontStyle: FontStyle.italic,
      ),
      a: TextStyle(
        color: theme.accent,
        decoration: TextDecoration.underline,
        decorationColor: alphaColor(theme.accent, 0.45),
      ),
      blockquote: TextStyle(
        color: theme.body,
        fontSize: fontSize - 0.5,
        height: 1.7,
      ),
      blockquoteDecoration: BoxDecoration(
        color: theme.quoteBg,
        borderRadius: BorderRadius.circular(10),
        border: Border(
          left: BorderSide(color: theme.accent, width: 3),
        ),
      ),
      blockquotePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      code: TextStyle(
        color: theme.ink,
        backgroundColor: theme.codeBg,
        fontSize: fontSize - 1.5,
        fontFamily: 'monospace',
      ),
      codeblockDecoration: BoxDecoration(
        color: theme.codeBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.hair),
      ),
      codeblockPadding: const EdgeInsets.all(12),
      listBullet: TextStyle(color: theme.accent, fontSize: fontSize),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.hair, width: 1)),
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: theme.card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: theme.hair, width: 1),
        boxShadow: [
          BoxShadow(
            color: alphaColor(Colors.black, theme.isDark ? 0.36 : 0.08),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: alphaColor(folderColor, 0.14),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: alphaColor(folderColor, 0.32),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: folderColor,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  note.folder,
                                  style: TextStyle(
                                    color: theme.ink,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (note.updatedShort.isNotEmpty)
                            Text(
                              note.updatedShort,
                              style: TextStyle(
                                color: theme.muted,
                                fontSize: 12,
                              ),
                            ),
                          const Spacer(),
                          IconButton(
                            onPressed: onEdit,
                            icon: Icon(
                              Icons.edit_note_rounded,
                              color: theme.muted,
                              size: 22,
                            ),
                            tooltip: '编辑笔记',
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        note.title,
                        style: TextStyle(
                          color: theme.ink,
                          fontSize: fontSize + 4,
                          fontWeight: FontWeight.w700,
                          height: 1.32,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, thickness: 1, color: theme.hair),
                Expanded(
                  child: processedBody.trim().isEmpty
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 48),
                          child: Text(
                            '（这篇笔记暂时没有正文内容）',
                            style: TextStyle(
                              color: theme.muted,
                              fontSize: fontSize,
                            ),
                          ),
                        )
                      : processedBody.length > kLongNoteLazyThreshold
                          ? _LazyMarkdownBody(
                              data: processedBody,
                              styleSheet: mdStyle,
                              onTapWikilink: onTapWikilink,
                            )
                          : SingleChildScrollView(
                              physics: const BouncingScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(20, 16, 20, 48),
                              child: MarkdownBody(
                                data: processedBody,
                                selectable: true,
                                styleSheet: mdStyle,
                                onTapLink: (text, href, title) =>
                                    _openMarkdownLink(context, href, onTapWikilink),
                              ),
                            ),
                ),
              ],
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 36,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        alphaColor(theme.card, 0.0),
                        theme.card,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 长文正文的分块懒加载容器：只有滚动进屏幕的块才会被解析排版。
class _LazyMarkdownBody extends StatefulWidget {
  final String data;
  final MarkdownStyleSheet styleSheet;
  final ValueChanged<String> onTapWikilink;

  const _LazyMarkdownBody({
    required this.data,
    required this.styleSheet,
    required this.onTapWikilink,
  });

  @override
  State<_LazyMarkdownBody> createState() => _LazyMarkdownBodyState();
}

class _LazyMarkdownBodyState extends State<_LazyMarkdownBody> {
  late List<String> _chunks;

  @override
  void initState() {
    super.initState();
    _chunks = splitMarkdownIntoChunks(widget.data);
  }

  @override
  void didUpdateWidget(covariant _LazyMarkdownBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) {
      _chunks = splitMarkdownIntoChunks(widget.data);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 48),
      itemCount: _chunks.length,
      itemBuilder: (context, index) {
        return MarkdownBody(
          data: _chunks[index],
          selectable: true,
          styleSheet: widget.styleSheet,
          onTapLink: (text, href, title) =>
              _openMarkdownLink(context, href, widget.onTapWikilink),
        );
      },
    );
  }
}
