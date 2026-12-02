import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/note.dart';
import '../theme/app_themes.dart';

class StorageService {
  static const String _keyBaseUrl = 'obsidian_star_base_url';
  static const String _keyAppToken = 'obsidian_star_app_token';
  static const String _keyThemeId = 'obsidian_star_theme_id';
  static const String _keyFontSize = 'obsidian_star_font_size';
  static const String _keyScope = 'obsidian_star_scope';
  static const String _keyNotesCache = 'obsidian_star_notes_cache_v1';
  static const String _keyLastSync = 'obsidian_star_last_sync';
  static const String _keyInboxDraftTitle = 'obsidian_star_inbox_draft_title';
  static const String _keyInboxDraftContent = 'obsidian_star_inbox_draft_content';
  static const String _noteDraftPrefix = 'obsidian_star_note_draft_';

  final SharedPreferences _prefs;

  StorageService(this._prefs);

  static Future<StorageService> create() async {
    final prefs = await SharedPreferences.getInstance();
    return StorageService(prefs);
  }

  String get baseUrl => _prefs.getString(_keyBaseUrl) ?? '';
  Future<void> setBaseUrl(String value) =>
      _prefs.setString(_keyBaseUrl, value.trim());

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

  String get scope => _prefs.getString(_keyScope) ?? 'featured';
  Future<void> setScope(String value) => _prefs.setString(_keyScope, value);

  String? get lastSync => _prefs.getString(_keyLastSync);
  Future<void> setLastSync(String value) =>
      _prefs.setString(_keyLastSync, value);

  List<NoteCard> loadCachedNotes() {
    final raw = _prefs.getString(_keyNotesCache);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(NoteCard.fromJson)
            .toList();
      }
    } catch (_) {
      return [];
    }
    return [];
  }

  Future<void> saveCachedNotes(List<NoteCard> notes) async {
    final encoded = jsonEncode(notes.map((e) => e.toJson()).toList());
    await _prefs.setString(_keyNotesCache, encoded);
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
}
