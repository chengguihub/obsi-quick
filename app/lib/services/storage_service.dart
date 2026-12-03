import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/note.dart';
import '../theme/app_themes.dart';
import 'api_service.dart';
import 'local_folder_source.dart';
import 'note_source.dart';
import 'webdav_source.dart';

class StorageService {
  static const String _keySourceKind = 'obsi_quick_source_kind';
  static const String _keyLocalRoot = 'obsi_quick_local_root';
  static const String _keyWebdavUrl = 'obsi_quick_webdav_url';
  static const String _keyWebdavUser = 'obsi_quick_webdav_user';
  static const String _keyWebdavPassword = 'obsi_quick_webdav_password';
  static const String _keyBaseUrl = 'obsi_quick_base_url';
  static const String _keyAppToken = 'obsi_quick_app_token';
  static const String _keyThemeId = 'obsi_quick_theme_id';
  static const String _keyFontSize = 'obsi_quick_font_size';
  static const String _keyScope = 'obsi_quick_scope';
  static const String _keyFeaturedIds = 'obsi_quick_featured_ids';
  static const String _keyNotesCache = 'obsi_quick_notes_cache_v1';
  static const String _keyLastSync = 'obsi_quick_last_sync';
  static const String _keyInboxDraftTitle = 'obsi_quick_inbox_draft_title';
  static const String _keyInboxDraftContent = 'obsi_quick_inbox_draft_content';
  static const String _noteDraftPrefix = 'obsi_quick_note_draft_';
  static const String _keySkipUpdatePromptAt = 'obsi_quick_skip_update_prompt_at';
  static const String _keyBottomBarItems = 'obsi_quick_bottom_bar_items';
  static const String _keyHomePinned = 'obsi_quick_home_pinned';
  static const String _keyShowQuickAdd = 'obsi_quick_show_quick_add';
  static const String _keyInboxFolder = 'obsi_quick_inbox_folder';
  static const String _keySelectedFolder = 'obsi_quick_selected_folder';
  static const String _keyAllowRandomScope = 'obsi_quick_allow_random_scope';
  static const String _keyLastNoteId = 'obsi_quick_last_note_id';

  /// 同步按钮已固定在首页右上角，不再占用底部快捷栏，
  /// 因此 'sync' 已从可选列表移除（旧版本已保存的 'sync' 会在读取时被自动过滤）。
  /// v1.3.3 起底栏默认带「首页」：滑到第 80 张后一键回到第一张。
  static const List<String> defaultBottomBarItems = [
    'home',
    'search',
    'folders',
  ];

  static const List<String> allBottomBarActionIds = [
    'home',
    'search',
    'folders',
    'graph',
    'random',
    'theme',
  ];

  final SharedPreferences _prefs;

  StorageService(this._prefs);

  /// 笔记缓存落盘位置。放在 App 私有目录里，不再塞进 SharedPreferences：
  /// 一个几千篇的库光正文就有好几 MB，而 Android 的 SharedPreferences 是
  /// 启动时整个 XML 读进内存、每次写入整文件重写，库一大就会拖慢启动和同步。
  File? _notesCacheFile;
  List<NoteCard>? _notesMemCache;

  static Future<StorageService> create() async {
    final prefs = await SharedPreferences.getInstance();
    return StorageService(prefs);
  }

  /// 把笔记缓存定位到 App 私有目录。
  ///
  /// 必须由 `main()` 在真实运行时调用一次，不能放进 `create()`：
  /// 单元测试跑在 FakeAsync 里，path_provider 的平台通道没有 mock，
  /// 那个 Future 永远不返回，会把整个测试挂死。
  Future<void> initCacheDir() async {
    try {
      final dir = await getApplicationSupportDirectory();
      _notesCacheFile = File('${dir.path}/notes_cache.json');
    } catch (_) {
      // 拿不到私有目录（极端情况）就退回 SharedPreferences，功能不受影响。
      _notesCacheFile = null;
    }
  }

  String get baseUrl => _prefs.getString(_keyBaseUrl) ?? '';
  Future<void> setBaseUrl(String value) =>
      _prefs.setString(_keyBaseUrl, value.trim());

  /// 当前数据来源：服务端 / 本地文件夹 / 云盘 WebDAV。
  /// 老用户没有这个键，默认仍是服务端，行为不变。
  SourceKind get sourceKind =>
      SourceKind.parse(_prefs.getString(_keySourceKind));
  Future<void> setSourceKind(SourceKind kind) =>
      _prefs.setString(_keySourceKind, kind.storageValue);

  String get localRoot => _prefs.getString(_keyLocalRoot) ?? '';
  Future<void> setLocalRoot(String value) =>
      _prefs.setString(_keyLocalRoot, value.trim());

  String get webdavUrl => _prefs.getString(_keyWebdavUrl) ?? '';
  Future<void> setWebdavUrl(String value) =>
      _prefs.setString(_keyWebdavUrl, value.trim());

  String get webdavUser => _prefs.getString(_keyWebdavUser) ?? '';
  Future<void> setWebdavUser(String value) =>
      _prefs.setString(_keyWebdavUser, value.trim());

  /// 说明：密码只能存在本机 SharedPreferences 里，App 未做额外加密。
  /// 只建议填网盘的「应用专用密码」（坚果云等支持），不要用主账号密码。
  String get webdavPassword => _prefs.getString(_keyWebdavPassword) ?? '';
  Future<void> setWebdavPassword(String value) =>
      _prefs.setString(_keyWebdavPassword, value);

  /// 按当前配置造一个数据源实例。调用方负责在页面销毁时 dispose。
  NoteSource buildSource() {
    switch (sourceKind) {
      case SourceKind.local:
        return LocalFolderSource(
          rootPath: localRoot,
          inboxFolder: inboxFolder,
        );
      case SourceKind.webdav:
        return WebDavSource(
          baseUrl: webdavUrl,
          username: webdavUser,
          password: webdavPassword,
          inboxFolder: inboxFolder,
        );
      case SourceKind.server:
        return ApiService(baseUrl: baseUrl, appToken: appToken);
    }
  }

  /// 切换数据源时清掉旧缓存，避免把上一个库的笔记当成新库的内容展示。
  Future<void> clearNotesCache() async {
    _notesMemCache = null;
    final file = _notesCacheFile;
    if (file != null) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // 删不掉也不该拦住切换来源，下次同步会直接覆盖。
      }
    }
    await _prefs.remove(_keyNotesCache);
    await _prefs.remove(_keyFeaturedIds);
    await _prefs.remove(_keyLastSync);
    await _prefs.remove(_keySelectedFolder);
  }

  String get appToken => _prefs.getString(_keyAppToken) ?? '';
  Future<void> setAppToken(String value) =>
      _prefs.setString(_keyAppToken, value.trim());

  String get themeId =>
      _prefs.getString(_keyThemeId) ?? AppThemes.defaultThemeId;
  Future<void> setThemeId(String value) => _prefs.setString(_keyThemeId, value);

  double get fontSize =>
      (_prefs.getDouble(_keyFontSize) ?? 16.0).clamp(14.0, 22.0);
  Future<void> setFontSize(double value) =>
      _prefs.setDouble(_keyFontSize, value.clamp(14.0, 22.0));

  /// 'featured' = 服务端 FEATURED_FOLDERS 划出的精选池，'all' = 全库，
  /// 'random' = 全库打乱顺序（切进随机档时重洗一次，同一次停留里顺序不变）。
  /// 默认给 all：v1.2.0 期间精选切换被删过，老用户升级后不该突然只剩十几篇。
  String get scope {
    switch (_prefs.getString(_keyScope)) {
      case 'featured':
        return 'featured';
      case 'random':
        return 'random';
      default:
        return 'all';
    }
  }

  Future<void> setScope(String value) => _prefs.setString(
        _keyScope,
        value == 'featured' || value == 'random' ? value : 'all',
      );

  /// 左上角标签「精选 → 全部 → 随机」循环里是否包含随机档（设置里可关）。
  bool get allowRandomScope => _prefs.getBool(_keyAllowRandomScope) ?? true;

  Future<void> setAllowRandomScope(bool value) =>
      _prefs.setBool(_keyAllowRandomScope, value);

  /// 上次读到的那篇笔记 id：冷启动时按它回到原位，而不是永远回第一张。
  String? get lastNoteId {
    final raw = _prefs.getString(_keyLastNoteId);
    if (raw == null || raw.isEmpty) return null;
    return raw;
  }

  Future<void> setLastNoteId(String? id) async {
    if (id == null || id.isEmpty) {
      await _prefs.remove(_keyLastNoteId);
    } else {
      await _prefs.setString(_keyLastNoteId, id);
    }
  }

  /// 精选池里那些笔记的 id（由服务端 /api/cards?scope=featured 决定，用于离线筛选）。
  List<String> get featuredIds =>
      _prefs.getStringList(_keyFeaturedIds) ?? const <String>[];
  Future<void> setFeaturedIds(List<String> ids) =>
      _prefs.setStringList(_keyFeaturedIds, ids);

  String? get lastSync => _prefs.getString(_keyLastSync);
  Future<void> setLastSync(String value) =>
      _prefs.setString(_keyLastSync, value);

  List<NoteCard> loadCachedNotes() {
    final memo = _notesMemCache;
    if (memo != null) return memo;

    final file = _notesCacheFile;
    if (file != null && file.existsSync()) {
      try {
        final raw = file.readAsStringSync();
        final parsed = _decodeNotes(raw);
        if (parsed != null) {
          _notesMemCache = parsed;
          return parsed;
        }
      } catch (_) {
        // 缓存文件损坏就当没有，下面走老格式或空列表，不影响启动。
      }
    }

    // 老版本把整库塞在 SharedPreferences 里，读到就顺手迁到文件并清掉旧键。
    final legacy = _prefs.getString(_keyNotesCache);
    if (legacy != null && legacy.isNotEmpty) {
      final parsed = _decodeNotes(legacy);
      if (parsed != null) {
        _notesMemCache = parsed;
        if (file != null) {
          try {
            file.writeAsStringSync(legacy, flush: true);
            _prefs.remove(_keyNotesCache);
          } catch (_) {
            // 迁移失败就继续用旧键，下次启动再试。
          }
        }
        return parsed;
      }
    }
    return const <NoteCard>[];
  }

  List<NoteCard>? _decodeNotes(String raw) {
    if (raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(NoteCard.fromJson)
            .toList();
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<void> saveCachedNotes(List<NoteCard> notes) async {
    _notesMemCache = notes;
    final file = _notesCacheFile;
    if (file == null) {
      final encoded = jsonEncode(notes.map((e) => e.toJson()).toList());
      await _prefs.setString(_keyNotesCache, encoded);
      return;
    }
    // 先写临时文件再改名，写入中途被杀进程也不会留下半个 JSON。
    final tmp = File('${file.path}.tmp');
    try {
      await tmp.writeAsString(
        jsonEncode(notes.map((e) => e.toJson()).toList()),
        flush: true,
      );
      await tmp.rename(file.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }

  String get inboxDraftTitle => _prefs.getString(_keyInboxDraftTitle) ?? '';
  String get inboxDraftContent => _prefs.getString(_keyInboxDraftContent) ?? '';

  Future<void> saveInboxDraft({
    required String title,
    required String content,
  }) async {
    await _prefs.setString(_keyInboxDraftTitle, title);
    await _prefs.setString(_keyInboxDraftContent, content);
  }

  Future<void> clearInboxDraft() async {
    await _prefs.remove(_keyInboxDraftTitle);
    await _prefs.remove(_keyInboxDraftContent);
  }

  String? loadNoteDraft(String path) =>
      _prefs.getString('$_noteDraftPrefix$path');

  Future<void> saveNoteDraft(String path, String rawContent) =>
      _prefs.setString('$_noteDraftPrefix$path', rawContent);

  Future<void> clearNoteDraft(String path) =>
      _prefs.remove('$_noteDraftPrefix$path');

  int get lastUpdatePromptDismissedAt =>
      _prefs.getInt(_keySkipUpdatePromptAt) ?? 0;

  Future<void> setLastUpdatePromptDismissedAt(int epochMillis) =>
      _prefs.setInt(_keySkipUpdatePromptAt, epochMillis);

  List<String> get bottomBarItems {
    final raw = _prefs.getStringList(_keyBottomBarItems);
    if (raw == null) return List<String>.from(defaultBottomBarItems);
    var valid =
        raw.where((id) => allBottomBarActionIds.contains(id)).toList();
    if (valid.isEmpty) return List<String>.from(defaultBottomBarItems);
    // v1.3.3 新增「首页」：老用户存下的底栏配置里没有它，升级后一次性补到最前面。
    // 补过一次就落标记，用户之后自己删掉不会再被反复加回来。
    if (_prefs.getBool(_keyHomePinned) != true) {
      if (!valid.contains('home')) {
        valid = ['home', ...valid];
      }
      _prefs.setBool(_keyHomePinned, true);
      _prefs.setStringList(_keyBottomBarItems, valid);
    }
    return valid;
  }

  Future<void> setBottomBarItems(List<String> items) async {
    final valid =
        items.where((id) => allBottomBarActionIds.contains(id)).toList();
    await _prefs.setBool(_keyHomePinned, true);
    await _prefs.setStringList(
      _keyBottomBarItems,
      valid.isEmpty ? defaultBottomBarItems : valid,
    );
  }

  bool get showQuickAddButton => _prefs.getBool(_keyShowQuickAdd) ?? true;

  Future<void> setShowQuickAddButton(bool value) =>
      _prefs.setBool(_keyShowQuickAdd, value);

  String get inboxFolder {
    final raw = (_prefs.getString(_keyInboxFolder) ?? 'Inbox').trim();
    final cleaned = raw.replaceAll(RegExp(r'^/+|/+$'), '');
    return cleaned.isEmpty ? 'Inbox' : cleaned;
  }

  Future<void> setInboxFolder(String value) {
    final cleaned = value.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    return _prefs.setString(
      _keyInboxFolder,
      cleaned.isEmpty ? 'Inbox' : cleaned,
    );
  }

  String get selectedFolder => _prefs.getString(_keySelectedFolder) ?? '全部';

  Future<void> setSelectedFolder(String value) =>
      _prefs.setString(_keySelectedFolder, value);
}
