import 'dart:io';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../theme/app_themes.dart';

/// 手机本地目录选择器。
///
/// 没有用第三方文件选择器，原因是 Android 11+ 的 SAF 返回的是 content:// 虚拟路径，
/// 拿不到真实可读写的目录；而快曜需要长期直接读写整个 Obsidian 库。
/// 这里改用「所有文件访问权限 + 直接列目录」，路径真实、读写稳定，代价是首次要授权一次。
class FolderPickerSheet extends StatefulWidget {
  final AppThemeSpec theme;
  final String initialPath;

  const FolderPickerSheet({
    super.key,
    required this.theme,
    this.initialPath = '',
  });

  /// 打开选择器，返回选中的绝对路径；用户取消返回 null。
  static Future<String?> show(BuildContext context, AppThemeSpec theme,
      {String initialPath = ''}) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => FolderPickerSheet(theme: theme, initialPath: initialPath),
    );
  }

  @override
  State<FolderPickerSheet> createState() => _FolderPickerSheetState();
}

class _FolderPickerSheetState extends State<FolderPickerSheet> {
  String _current = '';
  List<_DirInfo> _dirs = const [];
  bool _denied = false;
  bool _loading = true;
  bool _checkingPermission = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final granted = await _ensurePermission();
    if (!mounted) return;
    if (!granted) {
      setState(() {
        _checkingPermission = false;
        _denied = true;
        _loading = false;
      });
      return;
    }
    var start = widget.initialPath.trim();
    if (start.isEmpty || !Directory(start).existsSync()) {
      start = await _guessStartDir();
    }
    if (!mounted) return;
    setState(() {
      _checkingPermission = false;
      _denied = false;
    });
    _open(start);
  }

  Future<bool> _ensurePermission() async {
    try {
      if (await Permission.manageExternalStorage.isGranted) return true;
      final status = await Permission.manageExternalStorage.request();
      if (status.isGranted) return true;
      // 部分系统只给了存储权限也能读公共目录，再兜一层。
      if (await Permission.storage.isGranted) return true;
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<String> _guessStartDir() async {
    const candidates = [
      '/storage/emulated/0/Documents',
      '/storage/emulated/0/Download',
      '/storage/emulated/0',
      '/sdcard',
    ];
    for (final path in candidates) {
      try {
        if (Directory(path).existsSync()) return path;
      } catch (_) {
        continue;
      }
    }
    return '/';
  }

  void _open(String path) {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final dir = Directory(path);
      final entries = <_DirInfo>[];
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        if (name.startsWith('.')) continue;
        // 目录标记与 .md 计数只算一次，避免列表滚动时反复 stat 卡顿。
        var isVault = false;
        var mdCount = 0;
        try {
          isVault = Directory('${entity.path}/.obsidian').existsSync();
        } catch (_) {
          isVault = false;
        }
        try {
          for (final child in Directory(entity.path).listSync(followLinks: false)) {
            if (child is File && child.path.toLowerCase().endsWith('.md')) {
              mdCount++;
            }
          }
        } catch (_) {
          mdCount = 0;
        }
        entries.add(_DirInfo(
          path: entity.path,
          name: name,
          isVault: isVault,
          mdCount: mdCount,
        ));
      }
      entries.sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
      setState(() {
        _current = path;
        _dirs = entries;
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = '打不开这个文件夹（可能没有访问权限）';
        _loading = false;
      });
    }
  }

  String get _parent {
    final normalized = _current.replaceAll('\\', '/');
    if (normalized.isEmpty || normalized == '/') return '/';
    final idx = normalized.lastIndexOf('/');
    if (idx <= 0) return '/';
    return normalized.substring(0, idx);
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.82,
      ),
      decoration: BoxDecoration(
        color: theme.bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: alphaColor(theme.muted, 0.35),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
            child: Row(
              children: [
                Icon(Icons.folder_open_rounded, size: 18, color: theme.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '选择 Obsidian 笔记库文件夹',
                    style: TextStyle(
                      color: theme.ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_checkingPermission)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else if (_denied)
            _permissionBlock(theme)
          else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '上一级',
                    onPressed: _current == '/' || _current.isEmpty
                        ? null
                        : () => _open(_parent),
                    icon: Icon(Icons.arrow_upward_rounded,
                        size: 18, color: theme.muted),
                  ),
                  Expanded(
                    child: Text(
                      _current,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: theme.muted, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 30),
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
                child: Text(
                  _error!,
                  style: TextStyle(color: const Color(0xFFE05A5A), fontSize: 13),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: _dirs.length,
                  itemBuilder: (context, index) {
                    final dir = _dirs[index];
                    final name = dir.name;
                    final isVault = dir.isVault;
                    final mdCount = dir.mdCount;
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        isVault ? Icons.auto_stories_rounded : Icons.folder_outlined,
                        size: 20,
                        color: isVault ? theme.accent : theme.muted,
                      ),
                      title: Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: theme.ink, fontSize: 14),
                            ),
                          ),
                          if (isVault) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: alphaColor(theme.accent, 0.16),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Obsidian 库',
                                style: TextStyle(
                                  color: theme.accent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      subtitle: mdCount > 0
                          ? Text(
                              '本层 $mdCount 篇 .md',
                              style: TextStyle(color: theme.muted, fontSize: 11),
                            )
                          : null,
                      trailing: Icon(Icons.chevron_right_rounded,
                          size: 18, color: theme.muted),
                      onTap: () => _open(dir.path),
                    );
                  },
                ),
              ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: theme.hair),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text('取消',
                            style: TextStyle(color: theme.ink, fontSize: 13.5)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed: _current.isEmpty
                            ? null
                            : () => Navigator.of(context).pop(_current),
                        style: FilledButton.styleFrom(
                          backgroundColor: theme.accent,
                          foregroundColor:
                              theme.isDark ? const Color(0xFF111111) : Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('用这个文件夹',
                            style: TextStyle(fontSize: 13.5)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _permissionBlock(AppThemeSpec theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '需要「所有文件访问权限」才能直接读你的笔记库',
            style: TextStyle(
              color: theme.ink,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '快曜不是通过系统文件选择器拿一个临时地址，而是长期直接读写整个库，'
            '所以需要这个权限。授权后回到这里就能选文件夹了。',
            style: TextStyle(color: theme.muted, fontSize: 12.5, height: 1.6),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () async {
                await openAppSettings();
                if (!mounted) return;
                final granted = await _ensurePermission();
                if (!mounted) return;
                if (granted) {
                  _bootstrap();
                } else {
                  setState(() {});
                }
              },
              style: FilledButton.styleFrom(
                backgroundColor: theme.accent,
                foregroundColor:
                    theme.isDark ? const Color(0xFF111111) : Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('去授权', style: TextStyle(fontSize: 13.5)),
            ),
          ),
        ],
      ),
    );
  }
}

class _DirInfo {
  final String path;
  final String name;
  final bool isVault;
  final int mdCount;

  const _DirInfo({
    required this.path,
    required this.name,
    required this.isVault,
    required this.mdCount,
  });
}
