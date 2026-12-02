import 'dart:async';
import 'package:flutter/material.dart';
import '../models/note.dart';
import '../services/api_service.dart';
import '../services/note_source.dart';
import '../services/storage_service.dart';
import '../theme/app_themes.dart';

class NoteEditorSheet extends StatefulWidget {
  final NoteCard note;
  final StorageService storage;
  final NoteSource api;
  final AppThemeSpec theme;
  final ValueChanged<NoteCard> onSaved;
  final VoidCallback onRequestSync;

  const NoteEditorSheet({
    super.key,
    required this.note,
    required this.storage,
    required this.api,
    required this.theme,
    required this.onSaved,
    required this.onRequestSync,
  });

  @override
  State<NoteEditorSheet> createState() => _NoteEditorSheetState();
}

class _NoteEditorSheetState extends State<NoteEditorSheet> {
  late final TextEditingController _controller;
  Timer? _debounce;
  String _currentEtag = '';
  bool _saving = false;
  bool _hasConflict = false;
  String _statusText = '已同步';
  String _lastSavedText = '';

  @override
  void initState() {
    super.initState();
    _currentEtag = widget.note.etag;
    final serverRaw =
        widget.note.raw.isNotEmpty ? widget.note.raw : widget.note.body;
    _lastSavedText = serverRaw;
    final localDraft = widget.storage.loadNoteDraft(widget.note.path);
    final initial =
        (localDraft != null && localDraft != serverRaw) ? localDraft : serverRaw;
    _controller = TextEditingController(text: initial);
    if (localDraft != null && localDraft != serverRaw) {
      _statusText = '已恢复本地未保存草稿';
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    widget.storage.saveNoteDraft(widget.note.path, value);
    setState(() {
      _statusText = '编辑中（2秒后自动保存）…';
      _hasConflict = false;
    });
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), _saveToServer);
  }

  Future<void> _saveToServer({bool forceOverwrite = false}) async {
    final text = _controller.text;
    if (!forceOverwrite && text == _lastSavedText) {
      if (mounted) setState(() => _statusText = '已同步');
      return;
    }

    setState(() {
      _saving = true;
      _statusText = '正在保存…';
    });

    try {
      final updated = await widget.api.updateNote(
        path: widget.note.path,
        content: text,
        expectedEtag: forceOverwrite ? null : _currentEtag,
      );
      _currentEtag = updated.etag;
      _lastSavedText = text;
      await widget.storage.clearNoteDraft(widget.note.path);
      if (!mounted) return;
      widget.onSaved(updated);
      setState(() {
        _saving = false;
        _hasConflict = false;
        _statusText = '已保存至远端';
      });
    } on ConflictException {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _hasConflict = true;
        _statusText = '检测到版本冲突（电脑端刚修改过）';
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _statusText = '保存失败（草稿已保留）：${e.message}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _statusText = '离线保护中（草稿已存本地）';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + bottomInset),
      decoration: BoxDecoration(
        color: widget.theme.bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: widget.theme.hair)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: alphaColor(widget.theme.muted, 0.4),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.note.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.theme.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _statusText,
                      style: TextStyle(
                        color: _hasConflict
                            ? const Color(0xFFE58E3C)
                            : widget.theme.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _saving ? null : () => _saveToServer(),
                child: Text(
                  _saving ? '保存中…' : '立即保存',
                  style: TextStyle(
                    color: widget.theme.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.close_rounded, color: widget.theme.muted),
              ),
            ],
          ),
          if (_hasConflict) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: alphaColor(const Color(0xFFE58E3C), 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: alphaColor(const Color(0xFFE58E3C), 0.45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '409 写入冲突：这篇笔记在电脑端有更新，直接保存会覆盖远端内容。',
                    style: TextStyle(
                      color: widget.theme.ink,
                      fontSize: 12.5,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      OutlinedButton(
                        onPressed: () {
                          widget.onRequestSync();
                          Navigator.of(context).pop();
                        },
                        child: const Text('去刷新远端', style: TextStyle(fontSize: 12)),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () => _saveToServer(forceOverwrite: true),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFE58E3C),
                        ),
                        child: const Text('强制覆盖远端', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          Expanded(
            child: TextField(
              controller: _controller,
              onChanged: _onChanged,
              expands: true,
              maxLines: null,
              minLines: null,
              textAlignVertical: TextAlignVertical.top,
              style: TextStyle(
                color: widget.theme.body,
                fontSize: 15,
                height: 1.65,
              ),
              decoration: InputDecoration(
                filled: true,
                fillColor: widget.theme.card,
                contentPadding: const EdgeInsets.all(14),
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
        ],
      ),
    );
  }
}
