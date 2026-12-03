import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/note.dart';
import '../services/note_source.dart';
import '../services/storage_service.dart';
import '../services/update_service.dart';
import '../theme/app_themes.dart';
import '../widgets/flashcard_view.dart';
import '../widgets/inbox_sheet.dart';
import '../widgets/note_editor_sheet.dart';
import '../widgets/search_sheet.dart';
import '../widgets/star_planet_view.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  final StorageService storage;
  final AppThemeSpec theme;
  final double fontSize;
  final ValueChanged<String> onThemeChanged;
  final ValueChanged<double> onFontSizeChanged;

  const HomeScreen({
    super.key,
    required this.storage,
    required this.theme,
    required this.fontSize,
    required this.onThemeChanged,
    required this.onFontSizeChanged,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  List<NoteCard> _allNotes = [];
  GraphData _graphData = const GraphData(nodes: [], edges: []);
  late String _selectedFolder;
  late String _scope;
  late bool _allowRandomScope;
  List<String> _featuredIds = const [];
  late List<String> _bottomBarItems;
  late bool _showQuickAdd;
  int _currentIndex = 0;
  int _randomSeed = 1;
  Timer? _positionTimer;
  String? _pendingNoteId;
  bool _showStarPlanet = false;
  bool _syncing = false;
  String? _lastSync;

  late NoteSource _source;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _source = widget.storage.buildSource();
    _selectedFolder = widget.storage.selectedFolder;
    _scope = widget.storage.scope;
    _allowRandomScope = widget.storage.allowRandomScope;
    if (!_allowRandomScope && _scope == 'random') {
      // 设置里关掉了随机档，残留的 random 状态回落成全库，避免无路可退。
      _scope = 'all';
      widget.storage.setScope('all');
    }
    _randomSeed = DateTime.now().millisecondsSinceEpoch % 1000000 + 1;
    _featuredIds = widget.storage.featuredIds;
    _bottomBarItems = widget.storage.bottomBarItems;
    _showQuickAdd = widget.storage.showQuickAddButton;
    _lastSync = widget.storage.lastSync;
    _allNotes = widget.storage.loadCachedNotes();
    _graphData = GraphData.fromNotes(_allNotes);

    // 回到上次读到的那一篇（离线缓存已在手，直接定位）。
    final restoreId = widget.storage.lastNoteId;
    if (restoreId != null) {
      final deck = _deckCards;
      final idx = deck.indexWhere((n) => n.id == restoreId);
      if (idx > 0) _currentIndex = idx;
    }

    if (_source.isConfigured) {
      _silentSync();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkUpdateOnStartup();
    });
  }

  Future<void> _checkUpdateOnStartup() async {
    // 版本更新走自建服务端的中转接口；本地 / 云盘模式没有服务端，直接跳过。
    if (widget.storage.sourceKind != SourceKind.server) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastDismissed = widget.storage.lastUpdatePromptDismissedAt;
    if (nowMs - lastDismissed < const Duration(hours: 24).inMilliseconds) {
      return;
    }
    try {
      final info = await UpdateService.checkForUpdate(
        serverBaseUrl: widget.storage.baseUrl,
        appToken: widget.storage.appToken,
      );
      if (info == null || !mounted) return;
      await UpdateService.promptAndInstallUpdate(
        context: context,
        info: info,
        theme: widget.theme,
        serverBaseUrl: widget.storage.baseUrl,
        appToken: widget.storage.appToken,
        onDismissed: () {
          widget.storage.setLastUpdatePromptDismissedAt(
            DateTime.now().millisecondsSinceEpoch,
          );
        },
      );
    } catch (_) {
      // Startup check stays silent on offline / network errors.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _source.dispose();
    // 还没落盘的阅读位置在退出前补写一次，否则「翻完立刻杀进程」会丢。
    _positionTimer?.cancel();
    final pending = _pendingNoteId;
    if (pending != null && pending.isNotEmpty) {
      widget.storage.setLastNoteId(pending);
    }
    super.dispose();
  }

  /// 记住当前翻到的笔记（防抖 600ms，避免每翻一页都写一次磁盘）。
  void _schedulePositionSave() {
    final deck = _deckCards;
    if (deck.isEmpty) return;
    final idx = _currentIndex.clamp(0, deck.length - 1);
    _pendingNoteId = deck[idx].id;
    _positionTimer?.cancel();
    _positionTimer = Timer(const Duration(milliseconds: 600), () {
      final id = _pendingNoteId;
      if (id != null && id.isNotEmpty) {
        widget.storage.setLastNoteId(id);
      }
    });
  }

  void _onPageChanged(int idx) {
    setState(() => _currentIndex = idx);
    _schedulePositionSave();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _source.isConfigured) {
      _silentSync();
    }
  }

  Map<String, int> get _folderCounts {
    final counts = <String, int>{};
    for (final n in _allNotes) {
      counts[n.folder] = (counts[n.folder] ?? 0) + 1;
    }
    return counts;
  }

  List<String> get _availableFolders {
    final counts = _folderCounts;
    final list = counts.keys.toList()
      ..sort((a, b) => (counts[b] ?? 0).compareTo(counts[a] ?? 0));
    return list;
  }

  List<NoteCard> get _featuredNotes {
    if (_featuredIds.isEmpty) return _allNotes;
    final ids = _featuredIds.toSet();
    final picked = _allNotes.where((n) => ids.contains(n.id)).toList();
    return picked.isEmpty ? _allNotes : picked;
  }

  /// 顶栏副标题里"当前在看什么"的文字：精选 / 全部 / 随机 / 某个目录。
  String get _scopeLabel => switch (_scope) {
        'featured' => '精选',
        'random' => '随机',
        _ => _selectedFolder == '全部' ? '全部' : _selectedFolder,
      };

  /// 全库洗牌：种子固定在 `_randomSeed`，所以一次停留内顺序是稳定的，
  /// 翻到第 N 张再切走切回来还是原来那张；重新切进随机档才会再洗一次。
  List<NoteCard> _shuffled(List<NoteCard> source) {
    final list = List<NoteCard>.from(source);
    if (list.length > 1) list.shuffle(math.Random(_randomSeed));
    return list;
  }

  List<NoteCard> get _deckCards {
    final base = switch (_scope) {
      'featured' => _featuredNotes,
      'random' => _shuffled(_allNotes),
      _ => _allNotes,
    };
    if (_selectedFolder == '全部') {
      return base;
    }
    final filtered = base.where((n) => n.folder == _selectedFolder).toList();
    return filtered.isNotEmpty ? filtered : base;
  }

  /// 左上角标签循环：全部 → 精选 → 随机（随机档可在设置里关掉，关掉就是全部 ⇄ 精选）。
  /// 从默认的「全部」点第一下进「精选」，和 v1.3.1 的手感保持一致。
  void _toggleScope() {
    final order = _allowRandomScope
        ? const <String>['all', 'featured', 'random']
        : const <String>['all', 'featured'];
    final current = order.indexOf(_scope);
    final next = order[(current + 1) % order.length];
    if (next == 'random') {
      // 每次切进随机档都重洗一次，否则「随机」看起来毫无变化。
      _randomSeed = DateTime.now().millisecondsSinceEpoch % 1000000 + 1;
    }
    final count = next == 'featured' ? _featuredNotes.length : _allNotes.length;
    HapticFeedback.selectionClick();
    widget.storage.setScope(next);
    widget.storage.setSelectedFolder('全部');
    setState(() {
      _scope = next;
      _selectedFolder = '全部';
      _currentIndex = 0;
      _showStarPlanet = false;
    });
    _schedulePositionSave();
    final message = switch (next) {
      'featured' => '已切到精选：$count 篇',
      'random' => '已切到随机：$count 篇，顺序已打乱',
      _ => '已切到全部：$count 篇',
    };
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 1200),
        ),
      );
  }

  Future<void> _silentSync({bool manual = false}) async {
    if (_syncing || !_source.isConfigured) return;
    setState(() => _syncing = true);
    try {
      if (manual) {
        await _source.refresh();
      }
      // 把上一次同步的结果给数据源做增量比对，没改过的笔记不再重读 / 重下。
      final previous = <String, NoteCard>{
        for (final card in _allNotes) card.path: card,
      };
      final cards = await _source.fetchAllCards(
        scope: 'all',
        previous: previous,
      );
      var featuredIds = _featuredIds;
      try {
        if (widget.storage.sourceKind == SourceKind.server) {
          // 服务端按 FEATURED_FOLDERS 划精选池，只能再问一次。
          final featured = await _source.fetchAllCards(scope: 'featured');
          featuredIds = featured.map((c) => c.id).toList();
        } else {
          // 本地文件夹 / WebDAV 的精选规则是本地算的，直接从已经读到的全库里筛，
          // 否则等于把整个库再扫一遍、云盘再下一遍，同步时间直接翻倍。
          featuredIds = cards
              .where(ObsidianNoteBuilder.isFeaturedNote)
              .map((c) => c.id)
              .toList();
        }
        await widget.storage.setFeaturedIds(featuredIds);
      } catch (_) {
        // keep previous featured set
      }
      GraphData graph;
      if (widget.storage.sourceKind == SourceKind.server) {
        try {
          graph = await _source.fetchGraph();
        } catch (_) {
          graph = GraphData.fromNotes(cards);
        }
      } else {
        // 本地 / WebDAV 的 fetchGraph 内部就是把全库再读一遍，纯浪费；
        // 直接用刚拿到的 cards 建图，结果完全一样。
        graph = GraphData.fromNotes(cards);
      }

      final now = DateTime.now();
      final ts =
          '${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

      await widget.storage.saveCachedNotes(cards);
      await widget.storage.setLastSync(ts);

      if (!mounted) return;
      setState(() {
        _allNotes = cards;
        _graphData = graph;
        _featuredIds = featuredIds;
        _lastSync = ts;
        if (_currentIndex >= _deckCards.length) {
          _currentIndex = math.max(0, _deckCards.length - 1);
        }
      });
    } catch (e) {
      if (manual && mounted) {
        rethrow;
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _jumpToNote(NoteCard note) {
    var deck = _deckCards;
    var idx = deck.indexWhere((c) => c.id == note.id);
    if (idx < 0) {
      // 搜索 / 双链 / 速记命中的笔记可能不在当前「精选 + 某目录」的范围里，
      // 这时直接把范围放宽到全库全部目录，否则点了没任何反应（看起来像卡死）。
      if (_scope != 'all' || _selectedFolder != '全部') {
        widget.storage.setScope('all');
        widget.storage.setSelectedFolder('全部');
        setState(() {
          _scope = 'all';
          _selectedFolder = '全部';
        });
      }
      deck = _deckCards;
      idx = deck.indexWhere((c) => c.id == note.id);
    }
    if (idx < 0) return;
    setState(() {
      _showStarPlanet = false;
      _currentIndex = idx;
    });
    _schedulePositionSave();
  }

  void _handleWikilinkTap(String targetTitle) {
    final lower = targetTitle.toLowerCase();
    NoteCard? target;
    for (final n in _allNotes) {
      if (n.title == targetTitle) {
        target = n;
        break;
      }
    }
    target ??= _allNotes.cast<NoteCard?>().firstWhere(
          (n) => n!.title.toLowerCase() == lower,
          orElse: () => null,
        );

    if (target != null) {
      _jumpToNote(target);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('未找到双链笔记：《$targetTitle》')),
      );
    }
  }

  void _upsertLocalNote(NoteCard updated) {
    final next = List<NoteCard>.from(_allNotes);
    final idx = next.indexWhere((n) => n.id == updated.id);
    if (idx >= 0) {
      next[idx] = updated;
    } else {
      next.insert(0, updated);
    }
    widget.storage.saveCachedNotes(next);
    setState(() {
      _allNotes = next;
      _graphData = GraphData.fromNotes(next);
    });
  }

  void _openSearch() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SearchSheet(
        allNotes: _allNotes,
        theme: widget.theme,
        onSelectNote: _jumpToNote,
      ),
    );
  }

  void _openInbox() {
    if (!_source.isConfigured) {
      _openSettings();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先配置数据来源')),
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => InboxSheet(
        storage: widget.storage,
        api: _source,
        theme: widget.theme,
        availableFolders: _availableFolders,
        onCreated: (created) {
          _upsertLocalNote(created);
          _jumpToNote(created);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已保存：${created.title}')),
          );
        },
      ),
    );
  }

  void _openEditor(NoteCard note) {
    if (!_source.isConfigured) {
      _openSettings();
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => NoteEditorSheet(
        note: note,
        storage: widget.storage,
        api: _source,
        theme: widget.theme,
        onSaved: _upsertLocalNote,
        onRequestSync: () => _silentSync(manual: true),
      ),
    );
  }

  void _openFoldersSheet() {
    final counts = _folderCounts;
    final folders = ['全部', ..._availableFolders];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.65,
        ),
        decoration: BoxDecoration(
          color: widget.theme.bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: widget.theme.hair)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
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
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
              child: Row(
                children: [
                  Text(
                    '切换浏览目录',
                    style: TextStyle(
                      color: widget.theme.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '共 ${_allNotes.length} 篇',
                    style: TextStyle(color: widget.theme.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                itemCount: folders.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, idx) {
                  final f = folders[idx];
                  final count = f == '全部' ? _allNotes.length : (counts[f] ?? 0);
                  final selected = _selectedFolder == f ||
                      (f == '全部' &&
                          !counts.containsKey(_selectedFolder));
                  return InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () {
                      widget.storage.setSelectedFolder(f);
                      widget.storage.setScope('all');
                      setState(() {
                        _selectedFolder = f;
                        _scope = 'all';
                        _showStarPlanet = false;
                        _currentIndex = 0;
                      });
                      _schedulePositionSave();
                      Navigator.of(ctx).pop();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: widget.theme.card,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selected
                              ? widget.theme.accent
                              : widget.theme.hair,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: f == '全部'
                                  ? widget.theme.accent
                                  : AppThemes.folderColor(f),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              f == '全部' ? '全部笔记' : f,
                              style: TextStyle(
                                color: selected
                                    ? widget.theme.accent
                                    : widget.theme.ink,
                                fontSize: 14.5,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          Text(
                            '$count 篇',
                            style: TextStyle(
                              color: widget.theme.muted,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 底部「首页」：不管翻到第几百张、也不管是不是停在 3D 星图，一键回到第一张卡片。
  void _goHome() {
    HapticFeedback.selectionClick();
    setState(() {
      _showStarPlanet = false;
      _currentIndex = 0;
    });
    _schedulePositionSave();
  }

  void _jumpRandomNote() {
    final deck = _deckCards;
    if (deck.isEmpty) return;
    HapticFeedback.selectionClick();
    var nextIdx = math.Random().nextInt(deck.length);
    if (deck.length > 1 && nextIdx == _currentIndex) {
      nextIdx = (nextIdx + 1) % deck.length;
    }
    setState(() {
      _showStarPlanet = false;
      _currentIndex = nextIdx;
    });
    _schedulePositionSave();
  }

  void _cycleTheme() {
    final list = AppThemes.all;
    final idx = list.indexWhere((t) => t.id == widget.theme.id);
    final next = list[(idx + 1) % list.length];
    HapticFeedback.selectionClick();
    widget.onThemeChanged(next.id);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已切换主题：${next.name}'),
          duration: const Duration(milliseconds: 1100),
        ),
      );
  }

  Future<void> _handleSyncTap() async {
    if (!_source.isConfigured) {
      await _openSettings();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先配置数据来源')),
      );
      return;
    }
    HapticFeedback.selectionClick();
    try {
      await _silentSync(manual: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('同步完成：共 ${_allNotes.length} 篇笔记')),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('同步失败：$e')));
    }
  }

  /// 设置页保存了新的数据源配置后，重建数据源实例；
  /// 来源真的换了就清掉旧库缓存，避免把上一个库的笔记当成新库内容。
  Future<void> _reloadSource({bool autoSync = true}) async {
    final next = widget.storage.buildSource();
    final changed = next.kind != _source.kind ||
        next.description != _source.description;
    _source.dispose();
    _source = next;
    if (!changed) return;
    await widget.storage.clearNotesCache();
    if (!mounted) return;
    setState(() {
      _allNotes = [];
      _graphData = const GraphData(nodes: [], edges: []);
      _featuredIds = const [];
      _lastSync = null;
      _currentIndex = 0;
      _selectedFolder = '全部';
      _scope = 'all';
    });
    if (autoSync && _source.isConfigured) {
      await _silentSync();
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          storage: widget.storage,
          currentTheme: widget.theme,
          currentFontSize: widget.fontSize,
          cachedNoteCount: _allNotes.length,
          lastSyncText: _lastSync,
          availableFolders: _availableFolders,
          onThemeChanged: widget.onThemeChanged,
          onFontSizeChanged: widget.onFontSizeChanged,
          onSaveConnection: (url, token) async {
            await widget.storage.setBaseUrl(url);
            await widget.storage.setAppToken(token);
          },
          onSourceChanged: _reloadSource,
          onManualSync: () => _silentSync(manual: true),
          onPreferencesChanged: () {
            if (!mounted) return;
            setState(() {
              _bottomBarItems = widget.storage.bottomBarItems;
              _showQuickAdd = widget.storage.showQuickAddButton;
              _allowRandomScope = widget.storage.allowRandomScope;
              if (!_allowRandomScope && _scope == 'random') {
                _scope = 'all';
                widget.storage.setScope('all');
                _currentIndex = 0;
              }
            });
          },
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _bottomBarItems = widget.storage.bottomBarItems;
      _showQuickAdd = widget.storage.showQuickAddButton;
      _allowRandomScope = widget.storage.allowRandomScope;
      if (!_allowRandomScope && _scope == 'random') {
        _scope = 'all';
        widget.storage.setScope('all');
        _currentIndex = 0;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final deck = _deckCards;
    final safeIdx = deck.isEmpty ? 0 : _currentIndex.clamp(0, deck.length - 1);
    final currentNote = deck.isEmpty ? null : deck[safeIdx];
    final theme = widget.theme;

    return Scaffold(
      backgroundColor: theme.bg,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                // Top title & action bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 8, 4),
                  child: Row(
                    children: [
                      // 3D 星图是全屏换页，左上角必须有明确的返回箭头，
                      // 只靠右上角那颗图标会让第一次进来的人以为退不出去。
                      if (_showStarPlanet) ...[
                        _TopIconButton(
                          key: const Key('star-back'),
                          onPressed: () =>
                              setState(() => _showStarPlanet = false),
                          tooltip: '返回卡片',
                          icon: Icons.arrow_back_rounded,
                          color: theme.ink,
                        ),
                        const SizedBox(width: 2),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    _showStarPlanet ? '3D 星图' : '快曜',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: theme.ink,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (!_showStarPlanet) ...[
                                  const SizedBox(width: 8),
                                  _ScopeChip(
                                    key: const Key('scope-toggle'),
                                    theme: theme,
                                    scope: _scope,
                                    onTap: _toggleScope,
                                  ),
                                ],
                              ],
                            ),
                            Text(
                              _showStarPlanet
                                  ? '共 ${_graphData.nodes.length} 颗星 · 拖拽旋转 / 双指缩放'
                                  : deck.isEmpty
                                      ? '离线就绪'
                                      : '$_scopeLabel · ${safeIdx + 1} / ${deck.length}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: theme.muted,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      _TopSyncButton(
                        theme: theme,
                        syncing: _syncing,
                        lastSync: _lastSync,
                        configured: _source.isConfigured,
                        onTap: _handleSyncTap,
                      ),
                      _TopIconButton(
                        onPressed: () =>
                            setState(() => _showStarPlanet = !_showStarPlanet),
                        tooltip: _showStarPlanet ? '返回闪卡' : '3D 星图',
                        icon: _showStarPlanet
                            ? Icons.style_rounded
                            : Icons.public_rounded,
                        color: _showStarPlanet ? theme.accent : theme.ink,
                      ),
                      _TopIconButton(
                        onPressed: _openSettings,
                        tooltip: '设置',
                        icon: Icons.tune_rounded,
                        color: theme.ink,
                      ),
                    ],
                  ),
                ),
                // Main view: Flashcards or 3D Star Planet
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 74),
                    child: _showStarPlanet
                        ? StarPlanetView(
                            allNotes: _allNotes,
                            graphData: _graphData,
                            currentNote: currentNote,
                            theme: theme,
                            onOpenNote: _jumpToNote,
                          )
                        : FlashcardView(
                            cards: deck,
                            currentIndex: safeIdx,
                            theme: theme,
                            fontSize: widget.fontSize,
                            assetLoader: _source.isConfigured ? _source.loadAsset : null,
                            onPageChanged: _onPageChanged,
                            onTapWikilink: _handleWikilinkTap,
                            onEditNote: _openEditor,
                            onConfigureSource: _openSettings,
                          ),
                  ),
                ),
              ],
            ),
            // Floating bottom pill bar
            Positioned(
              left: 16,
              right: 16,
              bottom: 12,
              child: _BottomPillBar(
                theme: theme,
                items: _bottomBarItems,
                selectedFolder: _selectedFolder,
                showStarPlanet: _showStarPlanet,
                showQuickAdd: _showQuickAdd,
                onAction: (actionId) async {
                  switch (actionId) {
                    case 'home':
                      _goHome();
                      break;
                    case 'search':
                      _openSearch();
                      break;
                    case 'folders':
                      _openFoldersSheet();
                      break;
                    case 'graph':
                      setState(() => _showStarPlanet = !_showStarPlanet);
                      break;
                    case 'random':
                      _jumpRandomNote();
                      break;
                    case 'theme':
                      _cycleTheme();
                      break;
                  }
                },
                onAddInbox: _openInbox,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BottomPillBar extends StatelessWidget {
  final AppThemeSpec theme;
  final List<String> items;
  final String selectedFolder;
  final bool showStarPlanet;
  final bool showQuickAdd;
  final ValueChanged<String> onAction;
  final VoidCallback onAddInbox;

  const _BottomPillBar({
    required this.theme,
    required this.items,
    required this.selectedFolder,
    required this.showStarPlanet,
    required this.showQuickAdd,
    required this.onAction,
    required this.onAddInbox,
  });

  Widget _buildItem(String id) {
    switch (id) {
      case 'home':
        return _PillAction(
          icon: Icons.home_rounded,
          label: '首页',
          active: false,
          theme: theme,
          onTap: () => onAction(id),
        );
      case 'search':
        return _PillAction(
          icon: Icons.search_rounded,
          label: '搜索',
          active: false,
          theme: theme,
          onTap: () => onAction(id),
        );
      case 'folders':
        final folderLabel = selectedFolder == '全部'
            ? '目录'
            : (selectedFolder.length > 5
                ? '${selectedFolder.substring(0, 5)}…'
                : selectedFolder);
        return _PillAction(
          icon: Icons.folder_outlined,
          label: folderLabel,
          active: selectedFolder != '全部',
          theme: theme,
          onTap: () => onAction(id),
        );
      case 'graph':
        return _PillAction(
          icon: showStarPlanet
              ? Icons.style_outlined
              : Icons.auto_awesome_outlined,
          label: showStarPlanet ? '阅读' : '星图',
          active: showStarPlanet,
          theme: theme,
          onTap: () => onAction(id),
        );
      case 'random':
        return _PillAction(
          icon: Icons.shuffle_rounded,
          label: '漫游',
          active: false,
          theme: theme,
          onTap: () => onAction(id),
        );
      case 'theme':
        return _PillAction(
          icon: Icons.palette_outlined,
          label: '主题',
          active: false,
          theme: theme,
          onTap: () => onAction(id),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: alphaColor(theme.card, 0.94),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: theme.hair),
              boxShadow: [
                BoxShadow(
                  color: alphaColor(Colors.black, theme.isDark ? 0.45 : 0.12),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: items.map(_buildItem).toList(),
            ),
          ),
        ),
        if (showQuickAdd) ...[
          const SizedBox(width: 10),
          Material(
            color: theme.accent,
            shape: const CircleBorder(),
            elevation: 6,
            child: InkWell(
              onTap: onAddInbox,
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 52,
                height: 52,
                child: Icon(
                  Icons.add_rounded,
                  size: 28,
                  color: theme.isDark ? const Color(0xFF111111) : Colors.white,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 左上角范围切换标签：精选 → 全部 → 随机（随机档可在设置里关掉）。
class _ScopeChip extends StatelessWidget {
  final AppThemeSpec theme;
  final String scope;
  final VoidCallback onTap;

  const _ScopeChip({
    super.key,
    required this.theme,
    required this.scope,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final featured = scope == 'featured';
    final random = scope == 'random';
    final label = featured ? '精选' : (random ? '随机' : '全部');
    final color = featured || random ? theme.accent : theme.muted;
    final icon = random ? Icons.shuffle_rounded : Icons.swap_horiz_rounded;
    final tooltip = switch (scope) {
      'featured' => '当前只看精选池，点击切到全库随机',
      'random' => '当前是全库随机顺序，点击切回全部笔记',
      _ => '当前看全部笔记，点击切到精选池',
    };
    return Tooltip(
      message: tooltip,
      child: Material(
        color: featured || random
            ? alphaColor(theme.accent, theme.isDark ? 0.18 : 0.12)
            : theme.surfaceSub,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(icon, size: 13, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TopIconButton extends StatelessWidget {
  final VoidCallback onPressed;
  final String tooltip;
  final IconData icon;
  final Color color;

  const _TopIconButton({
    super.key,
    required this.onPressed,
    required this.tooltip,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 38, height: 40),
      padding: EdgeInsets.zero,
      icon: Icon(icon, size: 21, color: color),
    );
  }
}

/// 同步按钮（原底部快捷栏「同步」）现在固定在首页右上角：
/// 点击手动全量同步，同步中显示转圈，从未同步成功时带一个小圆点提示。
class _TopSyncButton extends StatelessWidget {
  final AppThemeSpec theme;
  final bool syncing;
  final String? lastSync;
  final bool configured;
  final VoidCallback onTap;

  const _TopSyncButton({
    required this.theme,
    required this.syncing,
    required this.lastSync,
    required this.configured,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final neverSynced = configured && lastSync == null;
    final message = syncing
        ? '正在同步…'
        : !configured
            ? '未连接服务端，点击去设置'
            : lastSync == null
                ? '点击同步（尚未同步过）'
                : '点击同步（上次 $lastSync）';

    return Tooltip(
      message: message,
      child: InkResponse(
        onTap: syncing ? null : onTap,
        radius: 22,
        child: SizedBox(
          width: 38,
          height: 40,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (syncing)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: theme.accent,
                  ),
                )
              else
                Icon(
                  configured
                      ? Icons.cloud_sync_outlined
                      : Icons.cloud_off_outlined,
                  size: 21,
                  color: configured ? theme.ink : theme.muted,
                ),
              if (neverSynced)
                Positioned(
                  right: 7,
                  top: 9,
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: theme.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PillAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final AppThemeSpec theme;
  final VoidCallback onTap;

  const _PillAction({
    required this.icon,
    required this.label,
    required this.active,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? theme.accent : theme.ink;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
