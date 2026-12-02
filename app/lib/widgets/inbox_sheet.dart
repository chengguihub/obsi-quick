import 'package:flutter/material.dart';
import '../models/note.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../theme/app_themes.dart';

class InboxSheet extends StatefulWidget {
  final StorageService storage;
  final ApiService api;
  final AppThemeSpec theme;
  final ValueChanged<NoteCard> onCreated;

  const InboxSheet({
    super.key,
    required this.storage,
    required this.api,
    required this.theme,
    required this.onCreated,
  });

  @override
  State<InboxSheet> createState() => _InboxSheetState();
}

class _InboxSheetState extends State<InboxSheet> {
  late final TextEditingController _titleController;
  late final TextEditingController _contentController;
  bool _submitting = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _titleController =
        TextEditingController(text: widget.storage.inboxDraftTitle);
    _contentController =
        TextEditingController(text: widget.storage.inboxDraftContent);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _contentController.dispose();
    super.dispose();
  }

  void _persistDraft() {
    widget.storage.saveInboxDraft(
      title: _titleController.text,
      content: _contentController.text,
    );
  }

  Future<void> _submit() async {
    final content = _contentController.text.trim();
    if (content.isEmpty) {
      setState(() => _errorText = '内容不能为空');
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });

    try {
      final created = await widget.api.createInbox(
        title: _titleController.text.trim(),
        content: content,
      );
      await widget.storage.clearInboxDraft();
      if (!mounted) return;
      widget.onCreated(created);
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = '发送失败，草稿已自动保留在本地：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(18, 12, 18, 20 + bottomInset),
      decoration: BoxDecoration(
        color: widget.theme.bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: widget.theme.hair)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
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
          const SizedBox(height: 14),
          Row(
            children: [
              Text(
                '闪念速记 → 0_收件箱',
                style: TextStyle(
                  color: widget.theme.ink,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                '本地草稿实时保护',
                style: TextStyle(color: widget.theme.muted, fontSize: 11.5),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _titleController,
            onChanged: (_) => _persistDraft(),
            style: TextStyle(color: widget.theme.ink, fontSize: 15),
            decoration: InputDecoration(
              hintText: '标题（可选，留空自动提取首行）',
              hintStyle: TextStyle(color: widget.theme.muted, fontSize: 13.5),
              filled: true,
              fillColor: widget.theme.card,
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
          const SizedBox(height: 10),
          TextField(
            controller: _contentController,
            autofocus: true,
            minLines: 5,
            maxLines: 10,
            onChanged: (_) => _persistDraft(),
            style: TextStyle(
              color: widget.theme.body,
              fontSize: 15,
              height: 1.6,
            ),
            decoration: InputDecoration(
              hintText: '记下此刻的想法、金句或 [[双链笔记]]…',
              hintStyle: TextStyle(color: widget.theme.muted, fontSize: 14),
              filled: true,
              fillColor: widget.theme.card,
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
          if (_errorText != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorText!,
              style: const TextStyle(color: Color(0xFFE05A5A), fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _submitting ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: widget.theme.accent,
              foregroundColor:
                  widget.theme.isDark ? const Color(0xFF111111) : Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: _submitting
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text(
                    '保存到收件箱',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
          ),
        ],
      ),
    );
  }
}
