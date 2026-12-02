import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:obsi_quick/main.dart';
import 'package:obsi_quick/models/note.dart';
import 'package:obsi_quick/services/storage_service.dart';
import 'package:obsi_quick/services/update_service.dart';
import 'package:obsi_quick/theme/app_themes.dart';
import 'package:obsi_quick/widgets/star_planet_view.dart';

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
    // 同步按钮已移到右上角：底部栏不再有「同步」文字，顶栏出现云同步图标。
    expect(find.text('同步'), findsNothing);
    expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
    // 左上角恢复「精选 / 全部」范围切换，默认全部。
    expect(find.byKey(const Key('scope-toggle')), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
  });

  testWidgets('scope chip toggles between 精选 and 全部', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    await tester.pumpWidget(ObsiQuickApp(storage: storage));
    await tester.pump();

    await tester.tap(find.byKey(const Key('scope-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();

    expect(find.text('精选'), findsOneWidget);
    expect(find.text('全部'), findsNothing);
    expect(storage.scope, 'featured');
  });

  test('scope defaults to all and featured ids persist', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    expect(storage.scope, 'all');
    expect(storage.featuredIds, isEmpty);

    await storage.setScope('featured');
    await storage.setFeaturedIds(['a.md', 'b.md']);
    expect(storage.scope, 'featured');
    expect(storage.featuredIds, ['a.md', 'b.md']);

    await storage.setScope('bogus');
    expect(storage.scope, 'all');
  });

  test('StorageService persists customizable bottom bar and inbox folder', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = await StorageService.create();
    expect(storage.bottomBarItems, ['search', 'folders']);
    expect(storage.inboxFolder, 'Inbox');
    expect(storage.showQuickAddButton, isTrue);

    await storage.setBottomBarItems(['folders', 'graph', 'theme']);
    await storage.setInboxFolder('QuickNotes');
    await storage.setShowQuickAddButton(false);

    expect(storage.bottomBarItems, ['folders', 'graph', 'theme']);
    expect(storage.inboxFolder, 'QuickNotes');
    expect(storage.showQuickAddButton, isFalse);
  });

  test('legacy bottom bar with sync migrates to top-bar-only sync', () async {
    SharedPreferences.setMockInitialValues({
      'obsi_quick_bottom_bar_items': <String>[
        'search',
        'folders',
        'sync',
      ],
    });
    final storage = await StorageService.create();
    expect(storage.bottomBarItems, ['search', 'folders']);
    expect(StorageService.allBottomBarActionIds.contains('sync'), isFalse);

    // 只剩 sync 一项的旧配置会回落到默认项，避免出现空底栏。
    SharedPreferences.setMockInitialValues({
      'obsi_quick_bottom_bar_items': <String>['sync'],
    });
    final onlySync = await StorageService.create();
    expect(onlySync.bottomBarItems, ['search', 'folders']);
  });

  test('isNewerVersion compares semantic version tags accurately', () {
    expect(isNewerVersion('1.1.0', '1.0.0'), isTrue);
    expect(isNewerVersion('v1.2.0', '1.1.0'), isTrue);
    expect(isNewerVersion('1.1.1', '1.1.0'), isTrue);
    expect(isNewerVersion('1.1.0', '1.1.0'), isFalse);
    expect(isNewerVersion('1.0.9', '1.1.0'), isFalse);
  });
}
