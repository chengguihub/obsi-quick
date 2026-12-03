import 'dart:async';

import 'package:flutter/material.dart';
import '../models/note.dart';
import '../theme/app_themes.dart';

class SearchSheet extends StatefulWidget {
  final List<NoteCard> allNotes;
  final AppThemeSpec theme;
  final ValueChanged<NoteCard> onSelectNote;

  const SearchSheet({
    super.key,
    required this.allNotes,
    required this.theme,
    required this.onSelectNote,
  });

  @override
  State<SearchSheet> createState() => _SearchSheetState();
}

/// 一条预小写化的检索索引：全库正文只 toLowerCase 一次，之后每按一个键都只做 contains。
class _SearchEntry {
  final NoteCard note;
  final String titleL;
  final String bodyL;

  _SearchEntry(this.note)
      : titleL = note.title.toLowerCase(),
        bodyL = note.body.toLowerCase();
}

class _SearchSheetState extends State<SearchSheet> {
  final TextEditingController _controller = TextEditingController();
  String _selectedCat = '全部';
  String _query = '';
  Timer? _debounce;
  List<_SearchEntry> _index = const [];
  List<String>? _catsCache;

  @override
  void initState() {
    super.initState();
    _index = [for (final n in widget.allNotes) _SearchEntry(n)];
  }

  List<String> get _cats {
    final cached = _catsCache;
    if (cached != null) return cached;
    final counts = <String, int>{};
    for (final n in widget.allNotes) {
      counts[n.folder] = (counts[n.folder] ?? 0) + 1;
    }
    final folders = counts.keys.toList()
      ..sort((a, b) => (counts[b] ?? 0).compareTo(counts[a] ?? 0));
    return _catsCache = ['全部', ...folders];
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  bool _matchesCategory(NoteCard n) {
    if (_selectedCat == '全部') return true;
    return n.folder == _selectedCat;
  }

  List<NoteCard> _runSearch() {
    final q = _query;
    final scored = <({int score, NoteCard note})>[];

    for (final entry in _index) {
      final n = entry.note;
      if (!_matchesCategory(n)) continue;
      if (q.isEmpty) {
        scored.add((score: 0, note: n));
        continue;
      }
      final titleHit = entry.titleL.contains(q);
      final bodyHit = entry.bodyL.contains(q);
      if (!titleHit && !bodyHit) continue;
      final score = (entry.titleL == q ? 20 : 0) +
          (titleHit ? 10 : 0) +
          (bodyHit ? 1 : 0);
      scored.add((score: score, note: n));
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(80).map((e) => e.note).toList();
  }

  @override
  Widget build(BuildContext context) {
    final cats = _cats;
    if (!cats.contains(_selectedCat)) {
      _selectedCat = '全部';
    }
    final results = _runSearch();
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      padding: EdgeInsets.only(bottom: bottomInset),
      decoration: BoxDecoration(
        color: widget.theme.bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: widget.theme.hair)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: alphaColor(widget.theme.muted, 0.4),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: TextField(
              controller: _controller,
              autofocus: true,
              onChanged: (v) {
                // 输入框自身的清除按钮/文字状态要立刻刷新，真正检索延后 180ms。
                setState(() {});
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 180), () {
                  if (!mounted) return;
                  setState(() => _query = v.trim().toLowerCase());
                });
              },
              style: TextStyle(color: widget.theme.ink, fontSize: 15),
              decoration: InputDecoration(
                hintText: '搜索笔记标题或正文（本地毫秒检索）',
                hintStyle: TextStyle(color: widget.theme.muted, fontSize: 14),
                prefixIcon: Icon(Icons.search_rounded, color: widget.theme.muted),
                suffixIcon: _controller.text.isNotEmpty
                    ? IconButton(
                        icon: Icon(Icons.clear_rounded, color: widget.theme.muted),
                        onPressed: () {
                          _controller.clear();
                          _debounce?.cancel();
                          setState(() => _query = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: widget.theme.card,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: widget.theme.hair),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: widget.theme.hair),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: widget.theme.accent),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 36,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: cats.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                final cat = cats[idx];
                final selected = cat == _selectedCat;
                return ChoiceChip(
                  label: Text(cat),
                  selected: selected,
                  onSelected: (_) => setState(() => _selectedCat = cat),
                  selectedColor: alphaColor(widget.theme.accent, 0.22),
                  backgroundColor: widget.theme.card,
                  side: BorderSide(
                    color: selected ? widget.theme.accent : widget.theme.hair,
                  ),
                  labelStyle: TextStyle(
                    color: selected ? widget.theme.accent : widget.theme.muted,
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                  showCheckmark: false,
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '匹配 ${results.length} 条',
                style: TextStyle(color: widget.theme.muted, fontSize: 12),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: results.isEmpty
                ? Center(
                    child: Text(
                      '没有找到匹配的笔记',
                      style: TextStyle(color: widget.theme.muted, fontSize: 14),
                    ),
                  )
                : ListView.separated(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: results.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final note = results[index];
                      return InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onSelectNote(note);
                        },
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: widget.theme.card,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: widget.theme.hair),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: AppThemes.folderColor(note.folder),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    note.folder,
                                    style: TextStyle(
                                      color: widget.theme.muted,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    note.updatedShort,
                                    style: TextStyle(
                                      color: widget.theme.muted,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                note.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: widget.theme.ink,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (note.excerpt.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  note.excerpt,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: widget.theme.muted,
                                    fontSize: 12.5,
                                    height: 1.45,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
