import 'package:flutter/material.dart';
import '../models/note.dart';
import '../services/api_service.dart';
import '../services/note_source.dart';
import '../services/storage_service.dart';
import '../theme/app_themes.dart';

class InboxSheet extends StatefulWidget {
  final StorageService storage;
  final NoteSource api;
  final AppThemeSpec theme;
  final List<String> availableFolders;
  final ValueChanged<NoteCard> onCreated;

  const InboxSheet({
    super.key,
    required this.storage,
    required this.api,
    required this.theme,
    this.availableFolders = const [],
    required this.onCreated,
  });

  @override
  State<InboxSheet> createState() => _InboxSheetState();
}

class _InboxSheetState extends State<InboxSheet> {
  late final TextEditingController _titleController;
  late final TextEditingController _contentController;
  late String _targetFolder;
  bool _submitting = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _titleController =
        TextEditingController(text: widget.storage.inboxDraftTitle);
    _contentController =
        TextEditingController(text: widget.storage.inboxDraftContent);
    _targetFolder = widget.storage.inboxFolder;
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
        folder: _targetFolder,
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

  Future<void> _pickFolder() async {
    final controller = TextEditingController(text: _targetFolder);
    final candidates = <String>{
      _targetFolder,
      ...widget.availableFolders.where((f) => f != '根目录'),
    }.toList();

    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: widget.theme.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          '选择速记保存目录',
          style: TextStyle(
            color: widget.theme.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: controller,
              style: TextStyle(color: widget.theme.ink, fontSize: 14),
              decoration: InputDecoration(
                labelText: '目录名',
                labelStyle: TextStyle(color: widget.theme.muted, fontSize: 12.5),
                filled: true,
                fillColor: widget.theme.surfaceSub,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            if (candidates.isNotEmpty) ...[
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 160),
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: candidates.map((f) {
                      return ActionChip(
                        label: Text(
                          f,
                          style: TextStyle(color: widget.theme.ink, fontSize: 12),
                        ),
                        backgroundColor: widget.theme.surfaceSub,
                        side: BorderSide(color: widget.theme.hair),
                        onPressed: () => Navigator.of(ctx).pop(f),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('取消', style: TextStyle(color: widget.theme.muted)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: widget.theme.accent,
              foregroundColor:
                  widget.theme.isDark ? const Color(0xFF111111) : Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (picked != null && picked.isNotEmpty && mounted) {
      final cleaned = picked.replaceAll(RegExp(r'^/+|/+$'), '');
      if (cleaned.isNotEmpty) {
        setState(() => _targetFolder = cleaned);
        await widget.storage.setInboxFolder(cleaned);
      }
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
                '闪念速记',
                style: TextStyle(
                  color: widget.theme.ink,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                borderRadius: BorderRadius.circular(99),
                onTap: _pickFolder,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: widget.theme.surfaceSub,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: widget.theme.hair),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.folder_outlined,
                          size: 13, color: widget.theme.accent),
                      const SizedBox(width: 4),
                      Text(
                        _targetFolder,
                        style: TextStyle(
                          color: widget.theme.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(Icons.expand_more_rounded,
                          size: 14, color: widget.theme.muted),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '草稿已保护',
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
                : Text(
                    '保存到 $_targetFolder',
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600),
                  ),
          ),
        ],
      ),
    );
  }
}
