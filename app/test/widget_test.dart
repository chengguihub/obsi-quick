import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:obsi_quick/main.dart';
import 'package:obsi_quick/models/note.dart';
import 'package:obsi_quick/services/storage_service.dart';
import 'package:obsi_quick/services/update_service.dart';
import 'package:obsi_quick/theme/app_themes.dart';
import 'package:obsi_quick/widgets/flashcard_view.dart';
import 'package:obsi_quick/widgets/star_planet_view.dart';

/// 承载 FlashcardView 的测试外壳，用按钮把 currentIndex 推到远处，
/// 模拟「搜索命中第 N 条后跳转」的场景。
class _FlashcardHarness extends StatefulWidget {
  final List<NoteCard> notes;

  const _FlashcardHarness({required this.notes});

  @override
  State<_FlashcardHarness> createState() => _FlashcardHarnessState();
}

class _FlashcardHarnessState extends State<_FlashcardHarness> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: FlashcardView(
              cards: widget.notes,
              currentIndex: _index,
              theme: AppThemes.byId(AppThemes.defaultThemeId),
              fontSize: 16,
              onPageChanged: (i) => setState(() => _index = i),
              onTapWikilink: (_) {},
              onEditNote: (_) {},
            ),
          ),
          TextButton(
            onPressed: () => setState(() => _index = 35),
            child: const Text('跳到35'),
          ),
        ],
      ),
    );
  }
}

NoteCard _makeNote(String id, String title, String folder, String body) {
  return NoteCard(
    id: id,
    path: id,
    title: title,
    folder: folder,
    status: '笔记',
    permanent: '否',
    source: '',
    updated: '2026-12-02 10:00',
    updatedShort: '12-02',
    etag: 'etag-$title',
    excerpt: body,
    body: body,
    raw: body,
    meta: const {},
  );
}

void main() {
  test('extractWikilinks parses standard, alias, heading, and folder links', () {
    const sample = '''
正文引用 [[第一原则]]、[[表达技巧|好技巧]]、[[深度工作#心流]]、[[Inbox/灵感记录]]。
忽略图片嵌入 ![[cover.png]] 和重复 [[第一原则]]。
''';
    final links = extractWikilinks(sample);
    expect(links, ['第一原则', '表达技巧', '深度工作', '灵感记录']);
  });

  test('preprocessMarkdownForDisplay converts wikilinks outside code blocks', () {
    const sample = '参考 [[我的原则|原则]]，代码 `[[保持原样]]`。';
    final out = preprocessMarkdownForDisplay(sample);
    expect(out, contains('[原则](wikilink://'));
    expect(out, contains('`[[保持原样]]`'));
  });

  test('AppThemes defines 7 distinct themes and folder colors', () {
    expect(AppThemes.all.length, 7);
    final ids = AppThemes.all.map((t) => t.id).toSet();
    expect(ids.length, 7);
    expect(AppThemes.byId('obsidian-own').isDark, isTrue);
    expect(AppThemes.byId('xuanzhi').isDark, isFalse);
    expect(AppThemes.folderColor('Inbox'), isNotNull);
  });

  test('StarSphereMath builds valid 3D sphere layout and perspective projection', () {
    final n1 = _makeNote('a.md', '第一原则', 'Notes', '关联 [[示例笔记]]');
    final n2 = _makeNote('b.md', '示例笔记', 'Quotes', '基础内容');
    final graph = GraphData.fromNotes([n1, n2]);

    expect(graph.nodes.length, 2);
    expect(graph.edges.length, 1);

    final points = StarSphereMath.buildSphereLayout(graph.nodes, graph.edges);
    expect(points.length, 2);
    for (final p in points) {
      final norm = p.x * p.x + p.y * p.y + p.z * p.z;
      expect(norm, greaterThan(0.5));
      expect(norm, lessThan(1.4));
    }

    final projected = StarSphereMath.projectPoint(
      star: points.first,
      yaw: 0.4,
      pitch: 0.2,
      canvasSize: const Size(400, 600),
      zoom: 1.0,
    );
    expect(projected.screenX.isFinite, isTrue);
    expect(projected.screenY.isFinite, isTrue);
    expect(projected.radius, greaterThan(0));
  });

  testWidgets('StarPlanetView renders 3D canvas and switches modes', (tester) async {
    final notes = [
      _makeNote('a.md', '第一原则', 'Notes', '关联 [[示例笔记]]'),
      _makeNote('b.md', '示例笔记', 'Quotes', '孤立节点测试'),
      _makeNote('c.md', '未连线笔记', 'Inbox', '没有双链'),
    ];
    final graph = GraphData.fromNotes(notes);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StarPlanetView(
            allNotes: notes,
            graphData: graph,
            currentNote: notes.first,
            theme: AppThemes.byId(AppThemes.defaultThemeId),
            onOpenNote: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('已链接'), findsOneWidget);
    expect(find.text('全库星球'), findsOneWidget);
    expect(find.text('当前局部'), findsOneWidget);

    await tester.tap(find.text('全库星球'));
    await tester.pump();
    expect(find.text('3星 · 1线'), findsOneWidget);
  });

  testWidgets('ObsiQuickApp boots cleanly with mocked storage', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();

    await tester.pumpWidget(ObsiQuickApp(storage: storage));
    await tester.pump();

    expect(find.text('快曜'), findsOneWidget);
    expect(find.text('暂无可阅读的笔记卡片'), findsOneWidget);
    expect(find.text('搜索'), findsOneWidget);
    expect(find.text('目录'), findsOneWidget);
    // v1.3.3：底部栏默认带「首页」，滑远了一键回到第一张。
    expect(find.text('首页'), findsOneWidget);
    // 同步按钮已移到右上角：底部栏不再有「同步」文字，顶栏出现云同步图标。
    expect(find.text('同步'), findsNothing);
    expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
    // 左上角范围切换默认全部。
    expect(find.byKey(const Key('scope-toggle')), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
  });

  testWidgets('scope chip cycles 全部 → 精选 → 随机', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    await tester.pumpWidget(ObsiQuickApp(storage: storage));
    await tester.pump();

    // 初始 = 全部，点一下进精选
    await tester.tap(find.byKey(const Key('scope-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();
    expect(find.text('精选'), findsOneWidget);
    expect(storage.scope, 'featured');

    // 再点进随机
    await tester.tap(find.byKey(const Key('scope-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();
    expect(find.text('随机'), findsOneWidget);
    expect(storage.scope, 'random');

    // 第三下回到全部（循环闭合）
    await tester.tap(find.byKey(const Key('scope-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();
    expect(find.text('全部'), findsOneWidget);
    expect(storage.scope, 'all');
  });

  testWidgets('random scope keeps card order stable while staying in it',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    final notes = List<NoteCard>.generate(
      20,
      (i) => _makeNote('n$i.md', '笔记$i', 'Notes', '正文内容 $i'),
    );
    await storage.saveCachedNotes(notes);
    await storage.setScope('random');

    await tester.pumpWidget(ObsiQuickApp(storage: storage));
    await tester.pump();

    // 随机档下标在副标题里，顺序一旦定下就不该因为重建而跳变。
    expect(find.textContaining('随机 · 1 / 20'), findsOneWidget);
    expect(storage.scope, 'random');
  });

  testWidgets('star map has an explicit back button at top-left',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    await storage.saveCachedNotes([
      _makeNote('a.md', '第一原则', 'Notes', '关联 [[示例笔记]]'),
      _makeNote('b.md', '示例笔记', 'Quotes', '基础内容'),
    ]);

    await tester.pumpWidget(ObsiQuickApp(storage: storage));
    await tester.pump();

    expect(find.byKey(const Key('star-back')), findsNothing);
    await tester.tap(find.byIcon(Icons.public_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('3D 星图'), findsOneWidget);
    expect(find.byKey(const Key('star-back')), findsOneWidget);

    await tester.tap(find.byKey(const Key('star-back')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('star-back')), findsNothing);
  });

  testWidgets('bottom bar 首页 jumps back to the first card', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    await storage.saveCachedNotes([
      _makeNote('a.md', '第一篇', 'Notes', '第一篇正文'),
      _makeNote('b.md', '第二篇', 'Notes', '第二篇正文'),
    ]);

    await tester.pumpWidget(ObsiQuickApp(storage: storage));
    await tester.pump();
    expect(find.text('第一篇'), findsOneWidget);

    // 用搜索跳到第二篇
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '第二篇');
    await tester.pumpAndSettle();
    await tester.tap(find.text('第二篇').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('2 / 2'), findsOneWidget);

    // 点底部「首页」回到第一张
    await tester.tap(find.text('首页'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('1 / 2'), findsOneWidget);
    expect(find.text('第一篇'), findsOneWidget);
  });

  test('scope defaults to all and featured ids persist', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    expect(storage.scope, 'all');
    expect(storage.featuredIds, isEmpty);
    expect(storage.allowRandomScope, isTrue);

    await storage.setScope('featured');
    await storage.setFeaturedIds(['a.md', 'b.md']);
    expect(storage.scope, 'featured');
    expect(storage.featuredIds, ['a.md', 'b.md']);

    await storage.setScope('random');
    expect(storage.scope, 'random');

    await storage.setScope('bogus');
    expect(storage.scope, 'all');

    await storage.setAllowRandomScope(false);
    expect(storage.allowRandomScope, isFalse);
  });

  test('StorageService persists customizable bottom bar and inbox folder', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    expect(storage.bottomBarItems, ['home', 'search', 'folders']);
    expect(storage.inboxFolder, 'Inbox');
    expect(storage.showQuickAddButton, isTrue);

    await storage.setBottomBarItems(['folders', 'graph', 'theme']);
    await storage.setInboxFolder('QuickNotes');
    await storage.setShowQuickAddButton(false);

    expect(storage.bottomBarItems, ['folders', 'graph', 'theme']);
    expect(storage.inboxFolder, 'QuickNotes');
    expect(storage.showQuickAddButton, isFalse);
  });

  test('legacy bottom bar migrates sync away and pins 首页 once', () async {
    SharedPreferences.setMockInitialValues({
      'obsi_quick_bottom_bar_items': <String>[
        'search',
        'folders',
        'sync',
      ],
    });
    final storage = await StorageService.create();
    // 老配置没有「首页」→ 升级后补到最前面；'sync' 已被移除。
    expect(storage.bottomBarItems, ['home', 'search', 'folders']);
    expect(StorageService.allBottomBarActionIds.contains('sync'), isFalse);

    // 补过一次之后，用户自己删掉「首页」不会被反复加回来。
    await storage.setBottomBarItems(['search']);
    expect(storage.bottomBarItems, ['search']);

    // 只剩 sync 一项的旧配置会回落到默认项，避免出现空底栏。
    SharedPreferences.setMockInitialValues({
      'obsi_quick_bottom_bar_items': <String>['sync'],
    });
    final onlySync = await StorageService.create();
    expect(onlySync.bottomBarItems, ['home', 'search', 'folders']);
  });

  test('isNewerVersion compares semantic version tags accurately', () {
    expect(isNewerVersion('1.1.0', '1.0.0'), isTrue);
    expect(isNewerVersion('v1.2.0', '1.1.0'), isTrue);
    expect(isNewerVersion('1.1.1', '1.1.0'), isTrue);
    expect(isNewerVersion('1.1.0', '1.1.0'), isFalse);
    expect(isNewerVersion('1.0.9', '1.1.0'), isFalse);
  });

  test('splitMarkdownIntoChunks keeps fences intact and bounds chunk size', () {
    final buffer = StringBuffer();
    for (var i = 0; i < 400; i++) {
      buffer.writeln('## 小节 $i');
      buffer.writeln('这是第 $i 段正文，用来占位并撑大体积。' * 6);
      buffer.writeln();
      if (i == 50) {
        buffer.writeln('```dart');
        buffer.writeln('void main() {}');
        buffer.writeln();
        buffer.writeln('// 代码块里的空行不能把块切开');
        buffer.writeln('```');
        buffer.writeln();
      }
    }
    final chunks = splitMarkdownIntoChunks(buffer.toString());

    expect(chunks.length, greaterThan(3));
    // 任何一块都不会无限膨胀，最长不超过硬切阈值。
    for (final chunk in chunks) {
      expect(chunk.length, lessThanOrEqualTo(kLongNoteChunkChars * 3));
    }
    // 代码块必须完整落在同一块里。
    final fenced = chunks.where((c) => c.contains('```dart')).toList();
    expect(fenced.length, 1);
    expect(fenced.first.contains('void main() {}'), isTrue);
    expect(fenced.first.contains('代码块里的空行不能把块切开'), isTrue);
    // 内容不丢。
    final joined = chunks.join('\n');
    expect(joined.contains('## 小节 0'), isTrue);
    expect(joined.contains('## 小节 399'), isTrue);
  });

  testWidgets('far jump renders target card in a single frame (no long animation)',
      (tester) async {
    final notes = List<NoteCard>.generate(
      40,
      (i) => _makeNote('n$i.md', '笔记$i', 'Notes', '正文内容 $i'),
    );

    await tester.pumpWidget(
      MaterialApp(home: _FlashcardHarness(notes: notes)),
    );
    await tester.pump();
    expect(find.text('笔记0'), findsOneWidget);
    expect(find.text('笔记35'), findsNothing);

    await tester.tap(find.text('跳到35'));
    // 只推进一帧：跨多页走的是 jumpToPage，不需要 280ms 的翻页动画。
    await tester.pump();
    await tester.pump();

    expect(find.text('笔记35'), findsOneWidget);
    // 途经的中间卡片不应该被渲染出来（渲染了就等于排版了上百篇笔记）。
    expect(find.text('笔记20'), findsNothing);
  });

  testWidgets('long note body falls back to chunked lazy rendering', (tester) async {
    final longBody = List<String>.generate(
      1200,
      (i) => '## 段落 $i\n\n这是很长的一段正文内容，用来验证分块渲染，并且把体积撑到阈值以上。',
    ).join('\n\n');
    final notes = [
      _makeNote('long.md', '超长笔记', '90_旧库归档', longBody),
    ];

    await tester.pumpWidget(
      MaterialApp(home: _FlashcardHarness(notes: notes)),
    );
    await tester.pump();
    await tester.pump();

    expect(longBody.length, greaterThan(kLongNoteLazyThreshold));
    expect(find.text('超长笔记'), findsOneWidget);
    // 首屏只渲染前几块，后面的段落不应该一次性全部建出来。
    expect(find.text('段落 0'), findsOneWidget);
    expect(find.text('段落 1199'), findsNothing);
  });

  test('last read note id persists and clears', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    expect(storage.lastNoteId, isNull);

    await storage.setLastNoteId('b.md');
    expect(storage.lastNoteId, 'b.md');

    await storage.setLastNoteId('');
    expect(storage.lastNoteId, isNull);
  });

  testWidgets('cold start restores the last read note', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    await storage.saveCachedNotes([
      _makeNote('a.md', '第一篇', 'Notes', '第一篇正文'),
      _makeNote('b.md', '第二篇', 'Notes', '第二篇正文'),
      _makeNote('c.md', '第三篇', 'Notes', '第三篇正文'),
    ]);
    await storage.setLastNoteId('c.md');

    await tester.pumpWidget(ObsiQuickApp(storage: storage));
    await tester.pump();

    // 上次停在第三篇，冷启动就该回到第三篇，而不是永远从第一张开始。
    expect(find.text('第三篇'), findsOneWidget);
    expect(find.textContaining('3 / 3'), findsOneWidget);
  });

  testWidgets('search index filters by title and body after debounce',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    await storage.saveCachedNotes([
      _makeNote('a.md', '苹果笔记', 'Notes', '正文里有香蕉'),
      _makeNote('b.md', '无关标题', 'Notes', '这里提到香蕉一次'),
      _makeNote('c.md', '另一篇', 'Notes', '完全无关内容'),
    ]);

    await tester.pumpWidget(ObsiQuickApp(storage: storage));
    await tester.pump();
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '香蕉');
    // 防抖 180ms，等它真正触发一次检索。
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    expect(find.textContaining('匹配 2 条'), findsOneWidget);
    expect(find.text('另一篇'), findsNothing);
  });

  testWidgets('search hit outside featured scope widens to full library',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    final notes = [
      _makeNote('a.md', '精选一', '1_我的观点与原则', '这句话在精选池里'),
      _makeNote('b.md', '全库二', '90_旧库归档', '这句只在全库里'),
    ];
    await storage.saveCachedNotes(notes);
    await storage.setScope('featured');
    await storage.setFeaturedIds(['a.md']);

    await tester.pumpWidget(ObsiQuickApp(storage: storage));
    await tester.pump();
    expect(find.text('精选一'), findsOneWidget);

    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '只在全库');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全库二').last);
    await tester.pumpAndSettle();

    // 跳转前自动把范围放宽到全库 + 全部目录，否则点了没有任何反应。
    expect(storage.scope, 'all');
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('全库二'), findsWidgets);
  });
}
