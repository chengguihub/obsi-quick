import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/note.dart';
import '../services/api_service.dart';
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
  late String _scope;
  int _currentIndex = 0;
  bool _showStarPlanet = false;
  bool _syncing = false;
  String? _lastSync;

  ApiService get _api => ApiService(
        baseUrl: widget.storage.baseUrl,
        appToken: widget.storage.appToken,
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scope = widget.storage.scope;
    _lastSync = widget.storage.lastSync;
    _allNotes = widget.storage.loadCachedNotes();
    _graphData = GraphData.fromNotes(_allNotes);

    if (_api.isConfigured) {
      _silentSync();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkUpdateOnStartup();
    });
  }

  Future<void> _checkUpdateOnStartup() async {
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
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _api.isConfigured) {
      _silentSync();
    }
  }

  List<NoteCard> get _deckCards {
    if (_scope == 'featured') {
      final featured = _allNotes.where((n) => n.isFeatured).toList();
      if (featured.isNotEmpty) {
        const rank = {
          '1_我的观点与原则': 0,
          '2_现成话与好比喻': 1,
          '0_收件箱': 2,
          '根目录': 3,
        };
        featured.sort((a, b) {
          final ra = rank[a.folder] ?? 9;
          final rb = rank[b.folder] ?? 9;
          if (ra != rb) return ra.compareTo(rb);
          return b.updated.compareTo(a.updated);
        });
        return featured;
      }
    }
    return _allNotes;
  }

  Future<void> _silentSync({bool manual = false}) async {
    if (_syncing || !_api.isConfigured) return;
    setState(() => _syncing = true);
    try {
      if (manual) {
        await _api.refreshRemote();
      }
      final cards = await _api.fetchAllCards(scope: 'all');
      GraphData graph;
      try {
        graph = await _api.fetchGraph();
      } catch (_) {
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
    final deck = _deckCards;
    var idx = deck.indexWhere((c) => c.id == note.id);
    if (idx < 0 && _scope != 'all') {
      // Note belongs to non-featured folder -> switch to full vault smoothly
      _scope = 'all';
      widget.storage.setScope('all');
      idx = _allNotes.indexWhere((c) => c.id == note.id);
    }
    if (idx >= 0) {
      setState(() {
        _showStarPlanet = false;
        _currentIndex = idx;
      });
    }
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
    if (!_api.isConfigured) {
      _openSettings();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先配置服务端地址')),
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => InboxSheet(
        storage: widget.storage,
        api: _api,
        theme: widget.theme,
        onCreated: (created) {
          _upsertLocalNote(created);
          _jumpToNote(created);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已存入收件箱：${created.title}')),
          );
        },
      ),
    );
  }

  void _openEditor(NoteCard note) {
    if (!_api.isConfigured) {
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
        api: _api,
        theme: widget.theme,
        onSaved: _upsertLocalNote,
        onRequestSync: () => _silentSync(manual: true),
      ),
    );
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          storage: widget.storage,
          currentTheme: widget.theme,
          currentFontSize: widget.fontSize,
          cachedNoteCount: _allNotes.length,
          lastSyncText: _lastSync,
          onThemeChanged: widget.onThemeChanged,
          onFontSizeChanged: widget.onFontSizeChanged,
          onSaveConnection: (url, token) async {
            await widget.storage.setBaseUrl(url);
            await widget.storage.setAppToken(token);
          },
          onManualSync: () => _silentSync(manual: true),
        ),
      ),
    );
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
                // Top segmented progress bar
                if (!_showStarPlanet && deck.isNotEmpty)
                  _SegmentedProgressBar(
                    total: deck.length,
                    current: safeIdx,
                    theme: theme,
                  ),
                // Top title & action bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 10, 4),
                  child: Row(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                _showStarPlanet ? '3D 星图（附属）' : '快曜',
                                style: TextStyle(
                                  color: theme.ink,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (_syncing) ...[
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: theme.accent,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          Text(
                            _showStarPlanet
                                ? '共 ${_graphData.nodes.length} 颗星 · 拖拽旋转 / 双指缩放'
                                : deck.isEmpty
                                    ? '离线就绪'
                                    : '${_scope == "featured" ? "精选" : "全库"} · ${safeIdx + 1} / ${deck.length}',
                            style: TextStyle(
                              color: theme.muted,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: () =>
                            setState(() => _showStarPlanet = !_showStarPlanet),
                        tooltip: _showStarPlanet ? '返回闪卡' : '3D 星图',
                        icon: Icon(
                          _showStarPlanet
                              ? Icons.style_rounded
                              : Icons.public_rounded,
                          color: _showStarPlanet ? theme.accent : theme.ink,
                        ),
                      ),
                      IconButton(
                        onPressed: _openSettings,
                        tooltip: '设置',
                        icon: Icon(Icons.tune_rounded, color: theme.ink),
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
                            assetBaseUrl: _api.isConfigured ? _api.baseUrl : null,
                            onPageChanged: (idx) =>
                                setState(() => _currentIndex = idx),
                            onTapWikilink: _handleWikilinkTap,
                            onEditNote: _openEditor,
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
                scope: _scope,
                showStarPlanet: _showStarPlanet,
                onSearch: _openSearch,
                onToggleScope: () {
                  final nextScope = _scope == 'featured' ? 'all' : 'featured';
                  widget.storage.setScope(nextScope);
                  setState(() {
                    _scope = nextScope;
                    _currentIndex = 0;
                  });
                },
                onToggleMode: () =>
                    setState(() => _showStarPlanet = !_showStarPlanet),
                onAddInbox: _openInbox,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentedProgressBar extends StatelessWidget {
  final int total;
  final int current;
  final AppThemeSpec theme;

  const _SegmentedProgressBar({
    required this.total,
    required this.current,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final segments = math.min(total, 24);
    final activeSeg = total <= 1
        ? 0
        : ((current / (total - 1)) * (segments - 1)).round();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: Row(
        children: List.generate(segments, (i) {
          final filled = i <= activeSeg;
          return Expanded(
            child: Container(
              height: 3,
              margin: EdgeInsets.only(right: i == segments - 1 ? 0 : 3),
              decoration: BoxDecoration(
                color: filled ? theme.accent : alphaColor(theme.muted, 0.22),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          );
        }),
      ),
    );
  }
}

class _BottomPillBar extends StatelessWidget {
  final AppThemeSpec theme;
  final String scope;
  final bool showStarPlanet;
  final VoidCallback onSearch;
  final VoidCallback onToggleScope;
  final VoidCallback onToggleMode;
  final VoidCallback onAddInbox;

  const _BottomPillBar({
    required this.theme,
    required this.scope,
    required this.showStarPlanet,
    required this.onSearch,
    required this.onToggleScope,
    required this.onToggleMode,
    required this.onAddInbox,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 8),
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
              children: [
                _PillAction(
                  icon: Icons.search_rounded,
                  label: '搜索',
                  active: false,
                  theme: theme,
                  onTap: onSearch,
                ),
                _PillAction(
                  icon: Icons.layers_outlined,
                  label: scope == 'featured' ? '精选' : '全库',
                  active: scope == 'all',
                  theme: theme,
                  onTap: onToggleScope,
                ),
                _PillAction(
                  icon: showStarPlanet
                      ? Icons.style_outlined
                      : Icons.auto_awesome_outlined,
                  label: showStarPlanet ? '阅读' : '星图',
                  active: showStarPlanet,
                  theme: theme,
                  onTap: onToggleMode,
                ),
              ],
            ),
          ),
        ),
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 19, color: color),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 13,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
