import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../services/local_folder_source.dart';
import '../services/note_source.dart';
import '../services/storage_service.dart';
import '../services/update_service.dart';
import '../services/webdav_source.dart';
import '../theme/app_themes.dart';
import '../widgets/folder_picker.dart';

class SettingsScreen extends StatefulWidget {
  final StorageService storage;
  final AppThemeSpec currentTheme;
  final double currentFontSize;
  final int cachedNoteCount;
  final String? lastSyncText;
  final List<String> availableFolders;
  final ValueChanged<String> onThemeChanged;
  final ValueChanged<double> onFontSizeChanged;
  final Future<void> Function(String baseUrl, String appToken) onSaveConnection;
  final Future<void> Function() onManualSync;
  final Future<void> Function({bool autoSync})? onSourceChanged;
  final VoidCallback? onPreferencesChanged;

  const SettingsScreen({
    super.key,
    required this.storage,
    required this.currentTheme,
    required this.currentFontSize,
    required this.cachedNoteCount,
    required this.lastSyncText,
    this.availableFolders = const [],
    required this.onThemeChanged,
    required this.onFontSizeChanged,
    required this.onSaveConnection,
    required this.onManualSync,
    this.onSourceChanged,
    this.onPreferencesChanged,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _urlController;
  late final TextEditingController _tokenController;
  late final TextEditingController _inboxFolderController;
  late final TextEditingController _webdavUrlController;
  late final TextEditingController _webdavUserController;
  late final TextEditingController _webdavPasswordController;
  late SourceKind _sourceKind;
  late String _localRoot;
  bool _obscureWebdavPassword = true;
  late String _selectedThemeId;
  late double _fontSize;
  late List<String> _bottomBarItems;
  late bool _showQuickAdd;
  late bool _allowRandomScope;
  bool _obscureToken = true;
  bool _testing = false;
  bool _syncing = false;
  bool _checkingUpdate = false;
  String? _testResult;
  bool _testSuccess = false;
  String? _updateStatus;

  static const Map<String, ({String label, IconData icon})> _actionMetas = {
    'home': (label: '首页', icon: Icons.home_outlined),
    'search': (label: '搜索', icon: Icons.search_rounded),
    'folders': (label: '目录', icon: Icons.folder_outlined),
    'graph': (label: '3D 星图', icon: Icons.auto_awesome_outlined),
    'random': (label: '漫游', icon: Icons.shuffle_rounded),
    'theme': (label: '主题', icon: Icons.palette_outlined),
  };

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.storage.baseUrl);
    _tokenController = TextEditingController(text: widget.storage.appToken);
    _inboxFolderController =
        TextEditingController(text: widget.storage.inboxFolder);
    _webdavUrlController =
        TextEditingController(text: widget.storage.webdavUrl);
    _webdavUserController =
        TextEditingController(text: widget.storage.webdavUser);
    _webdavPasswordController =
        TextEditingController(text: widget.storage.webdavPassword);
    _sourceKind = widget.storage.sourceKind;
    _localRoot = widget.storage.localRoot;
    _selectedThemeId = widget.currentTheme.id;
    _fontSize = widget.currentFontSize;
    _bottomBarItems = List<String>.from(widget.storage.bottomBarItems);
    _showQuickAdd = widget.storage.showQuickAddButton;
    _allowRandomScope = widget.storage.allowRandomScope;
  }

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    _inboxFolderController.dispose();
    _webdavUrlController.dispose();
    _webdavUserController.dispose();
    _webdavPasswordController.dispose();
    super.dispose();
  }

  Future<void> _persistSourceConfig() async {
    await widget.storage.setSourceKind(_sourceKind);
    await widget.storage.setLocalRoot(_localRoot);
    await widget.storage.setWebdavUrl(_webdavUrlController.text.trim());
    await widget.storage.setWebdavUser(_webdavUserController.text.trim());
    await widget.storage.setWebdavPassword(_webdavPasswordController.text);
  }

  void _selectSource(SourceKind kind) {
    if (kind == _sourceKind) return;
    setState(() {
      _sourceKind = kind;
      _testResult = null;
      _testSuccess = false;
    });
  }

  Future<void> _pickFolder() async {
    final theme = AppThemes.byId(_selectedThemeId);
    final picked = await FolderPickerSheet.show(
      context,
      theme,
      initialPath: _localRoot,
    );
    if (picked == null || picked.isEmpty) return;
    setState(() {
      _localRoot = picked;
      _testResult = null;
    });
  }

  Future<void> _testConnection() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });

    try {
      switch (_sourceKind) {
        case SourceKind.server:
          final url = _urlController.text.trim();
          if (url.isEmpty) {
            setState(() {
              _testSuccess = false;
              _testResult = '请先填写服务器地址';
            });
            return;
          }
          final token = _tokenController.text.trim();
          final api = ApiService(baseUrl: url, appToken: token);
          try {
            final health = await api.checkHealth();
            await api.fetchGraph();
            await widget.onSaveConnection(url, token);
            if (!mounted) return;
            setState(() {
              _testSuccess = true;
              _testResult =
                  '连接成功：共 ${health.mdCount} 篇笔记，上次同步 ${health.lastSync ?? "未知"}';
            });
          } finally {
            api.dispose();
          }
          break;

        case SourceKind.local:
          if (_localRoot.isEmpty) {
            setState(() {
              _testSuccess = false;
              _testResult = '请先选择笔记库文件夹';
            });
            return;
          }
          final source = LocalFolderSource(rootPath: _localRoot);
          final cards = await source.fetchAllCards();
          await widget.storage.setLocalRoot(_localRoot);
          if (!mounted) return;
          setState(() {
            _testSuccess = true;
            _testResult = '读取成功：这个文件夹里有 ${cards.length} 篇 .md 笔记';
          });
          break;

        case SourceKind.webdav:
          final url = _webdavUrlController.text.trim();
          if (url.isEmpty) {
            setState(() {
              _testSuccess = false;
              _testResult = '请先填写 WebDAV 地址';
            });
            return;
          }
          final dav = WebDavSource(
            baseUrl: url,
            username: _webdavUserController.text.trim(),
            password: _webdavPasswordController.text,
          );
          try {
            final count = await dav.testConnection();
            await _persistSourceConfig();
            if (!mounted) return;
            setState(() {
              _testSuccess = true;
              _testResult = '连接成功：根目录下 $count 项';
            });
          } finally {
            dav.dispose();
          }
          break;
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _testSuccess = false;
        _testResult = e.message;
      });
    } on SourceException catch (e) {
      if (!mounted) return;
      setState(() {
        _testSuccess = false;
        _testResult = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testSuccess = false;
        _testResult = '连接失败：$e';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _triggerSync() async {
    await widget.onSaveConnection(
      _urlController.text.trim(),
      _tokenController.text.trim(),
    );
    await _persistSourceConfig();
    await widget.storage
        .setInboxFolder(_inboxFolderController.text.trim());
    // autoSync: false —— 下面马上就是我们自己那次同步，别让它先跑一遍。
    await widget.onSourceChanged?.call(autoSync: false);
    setState(() => _syncing = true);
    try {
      await widget.onManualSync();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('全量同步完成')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('同步失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _checkForUpdate() async {
    if (_checkingUpdate) return;
    setState(() {
      _checkingUpdate = true;
      _updateStatus = null;
    });
    final theme = AppThemes.byId(_selectedThemeId);
    final url = _urlController.text.trim();
    final token = _tokenController.text.trim();
    try {
      final info = await UpdateService.checkForUpdate(
        serverBaseUrl: url,
        appToken: token,
      );
      if (!mounted) return;
      setState(() => _checkingUpdate = false);
      if (info == null) {
        setState(() => _updateStatus = '当前已是最新版本（v$kAppVersion）');
        return;
      }
      setState(() => _updateStatus = '发现新版本 v${info.version}');
      await UpdateService.promptAndInstallUpdate(
        context: context,
        info: info,
        theme: theme,
        serverBaseUrl: url,
        appToken: token,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checkingUpdate = false;
        _updateStatus = '检查更新失败：$e';
      });
    }
  }

  Future<void> _saveBottomBarItems(List<String> next) async {
    setState(() => _bottomBarItems = next);
    await widget.storage.setBottomBarItems(next);
    widget.onPreferencesChanged?.call();
  }

  Future<void> _moveAction(int idx, int delta) async {
    final target = idx + delta;
    if (target < 0 || target >= _bottomBarItems.length) return;
    final next = List<String>.from(_bottomBarItems);
    final item = next.removeAt(idx);
    next.insert(target, item);
    await _saveBottomBarItems(next);
  }

  Future<void> _removeAction(String id) async {
    if (_bottomBarItems.length <= 1) return;
    final next = List<String>.from(_bottomBarItems)..remove(id);
    await _saveBottomBarItems(next);
  }

  Future<void> _addAction(String id) async {
    if (_bottomBarItems.contains(id)) return;
    if (_bottomBarItems.length >= 4) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('底部快捷栏最多保留 4 个按钮，请先移除一个')),
        );
      return;
    }
    final next = List<String>.from(_bottomBarItems)..add(id);
    await _saveBottomBarItems(next);
  }

  Widget _sourceOptionTile(AppThemeSpec theme, SourceKind kind) {
    final selected = _sourceKind == kind;
    final IconData icon;
    switch (kind) {
      case SourceKind.local:
        icon = Icons.folder_special_outlined;
        break;
      case SourceKind.webdav:
        icon = Icons.cloud_outlined;
        break;
      case SourceKind.server:
        icon = Icons.dns_outlined;
        break;
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectSource(kind),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? alphaColor(theme.accent, 0.10) : theme.surfaceSub,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? theme.accent : theme.hair,
            width: selected ? 1.3 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 19, color: selected ? theme.accent : theme.muted),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        kind.label,
                        style: TextStyle(
                          color: theme.ink,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (kind == SourceKind.local) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: alphaColor(theme.accent, 0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '最简单',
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
                  const SizedBox(height: 2),
                  Text(
                    kind.hint,
                    style: TextStyle(
                      color: theme.muted,
                      fontSize: 11.5,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
              size: 18,
              color: selected ? theme.accent : theme.muted,
            ),
          ],
        ),
      ),
    );
  }

  Widget _field({
    required AppThemeSpec theme,
    required TextEditingController controller,
    required String label,
    String? hint,
    bool obscure = false,
    Widget? suffix,
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      style: TextStyle(color: theme.ink, fontSize: 14.5),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: theme.muted, fontSize: 13),
        hintText: hint,
        hintStyle: TextStyle(color: alphaColor(theme.muted, 0.6)),
        filled: true,
        fillColor: theme.surfaceSub,
        suffixIcon: suffix,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  List<Widget> _serverForm(AppThemeSpec theme) {
    return [
      _field(
        theme: theme,
        controller: _urlController,
        label: '服务器地址',
        hint: 'https://your-domain.example.com',
        keyboardType: TextInputType.url,
      ),
      const SizedBox(height: 10),
      _field(
        theme: theme,
        controller: _tokenController,
        label: 'App 访问令牌（可选）',
        hint: '与服务端 .env 的 APP_API_TOKEN 一致',
        obscure: _obscureToken,
        suffix: IconButton(
          icon: Icon(
            _obscureToken
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            color: theme.muted,
            size: 20,
          ),
          onPressed: () => setState(() => _obscureToken = !_obscureToken),
        ),
      ),
    ];
  }

  List<Widget> _localForm(AppThemeSpec theme) {
    final configured = _localRoot.isNotEmpty;
    return [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.surfaceSub,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: theme.hair),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.folder_outlined, size: 16, color: theme.accent),
                const SizedBox(width: 6),
                Text(
                  '笔记库文件夹',
                  style: TextStyle(
                    color: theme.ink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              configured ? _localRoot : '还没有选择文件夹',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: configured ? theme.body : theme.muted,
                fontSize: 12,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _pickFolder,
                icon: Icon(Icons.folder_open_rounded,
                    size: 17, color: theme.accent),
                label: Text(
                  configured ? '重新选择文件夹' : '选择文件夹',
                  style: TextStyle(color: theme.ink, fontSize: 13),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: theme.hair),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      Text(
        '手机与电脑之间怎么同步由你决定（Syncthing、坚果云客户端、数据线拷贝都行），快曜只负责读写这个文件夹。',
        style: TextStyle(
          color: alphaColor(theme.muted, 0.95),
          fontSize: 11.5,
          height: 1.55,
        ),
      ),
    ];
  }

  List<Widget> _webdavForm(AppThemeSpec theme) {
    return [
      _field(
        theme: theme,
        controller: _webdavUrlController,
        label: 'WebDAV 地址（指向笔记库目录）',
        hint: 'https://dav.jianguoyun.com/dav/我的库',
        keyboardType: TextInputType.url,
      ),
      const SizedBox(height: 10),
      _field(
        theme: theme,
        controller: _webdavUserController,
        label: '账号',
        hint: '坚果云填登录邮箱',
      ),
      const SizedBox(height: 10),
      _field(
        theme: theme,
        controller: _webdavPasswordController,
        label: '密码 / 应用密码',
        obscure: _obscureWebdavPassword,
        suffix: IconButton(
          icon: Icon(
            _obscureWebdavPassword
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            color: theme.muted,
            size: 20,
          ),
          onPressed: () =>
              setState(() => _obscureWebdavPassword = !_obscureWebdavPassword),
        ),
      ),
      const SizedBox(height: 8),
      Text(
        '坚果云：设置 → 安全选项 → 添加应用密码，用应用密码而不是登录密码；地址末尾记得带上你的笔记文件夹名。',
        style: TextStyle(
          color: alphaColor(theme.muted, 0.95),
          fontSize: 11.5,
          height: 1.55,
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppThemes.byId(_selectedThemeId);

    return Scaffold(
      backgroundColor: theme.bg,
      appBar: AppBar(
        backgroundColor: theme.bg,
        foregroundColor: theme.ink,
        title: const Text(
          '设置与同步',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await widget.onSaveConnection(
                _urlController.text.trim(),
                _tokenController.text.trim(),
              );
              await _persistSourceConfig();
              await widget.storage
                  .setInboxFolder(_inboxFolderController.text.trim());
              widget.onPreferencesChanged?.call();
              if (!context.mounted) return;
              Navigator.of(context).pop();
              // 来源换了就重建数据源并重新同步，先关页面再跑，避免卡在设置页。
              widget.onSourceChanged?.call(autoSync: true);
            },
            child: Text(
              '完成',
              style: TextStyle(
                color: theme.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          _SectionCard(
            theme: theme,
            title: '数据来源',
            children: [
              Text(
                '快曜只负责读你的 Obsidian Markdown。挑最省事的那种就行，三种方式功能完全一样。',
                style: TextStyle(
                  color: theme.muted,
                  fontSize: 12.5,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 10),
              ...SourceKind.values
                  .map((kind) => _sourceOptionTile(theme, kind)),
              const SizedBox(height: 12),
              if (_sourceKind == SourceKind.local) ..._localForm(theme),
              if (_sourceKind == SourceKind.webdav) ..._webdavForm(theme),
              if (_sourceKind == SourceKind.server) ..._serverForm(theme),
              if (_testResult != null) ...[
                const SizedBox(height: 10),
                Text(
                  _testResult!,
                  style: TextStyle(
                    color: _testSuccess
                        ? const Color(0xFF4CAF50)
                        : const Color(0xFFE05A5A),
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _testing ? null : _testConnection,
                      icon: _testing
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(Icons.wifi_tethering_rounded,
                              size: 18, color: theme.accent),
                      label: Text(
                        _testing ? '检查中…' : '测试读取',
                        style: TextStyle(color: theme.ink, fontSize: 13.5),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: theme.hair),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _syncing ? null : _triggerSync,
                      icon: _syncing
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync_rounded, size: 18),
                      label: Text(
                        _syncing ? '同步中…' : '立即同步',
                        style: const TextStyle(fontSize: 13.5),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: theme.accent,
                        foregroundColor: theme.isDark
                            ? const Color(0xFF111111)
                            : Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                '本地缓存：${widget.cachedNoteCount} 篇笔记 · 上次同步：${widget.lastSyncText ?? "尚未同步"}',
                style: TextStyle(color: theme.muted, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _SectionCard(
            theme: theme,
            title: '底部快捷栏与目录设置',
            children: [
              Text(
                '已启用的底部按钮（1～4 个，可调整顺序）',
                style: TextStyle(color: theme.muted, fontSize: 12.5),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(Icons.cloud_sync_outlined,
                      size: 14, color: alphaColor(theme.muted, 0.9)),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '同步按钮已移到首页右上角（云朵图标），底部栏不再占用位置',
                      style: TextStyle(
                        color: alphaColor(theme.muted, 0.9),
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ...List.generate(_bottomBarItems.length, (i) {
                final id = _bottomBarItems[i];
                final meta = _actionMetas[id] ??
                    (label: id, icon: Icons.circle_outlined);
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: theme.surfaceSub,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(meta.icon, size: 18, color: theme.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          meta.label,
                          style: TextStyle(
                            color: theme.ink,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: '上移',
                        onPressed: i == 0 ? null : () => _moveAction(i, -1),
                        icon: Icon(
                          Icons.arrow_upward_rounded,
                          size: 18,
                          color: i == 0
                              ? alphaColor(theme.muted, 0.3)
                              : theme.muted,
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: '下移',
                        onPressed: i == _bottomBarItems.length - 1
                            ? null
                            : () => _moveAction(i, 1),
                        icon: Icon(
                          Icons.arrow_downward_rounded,
                          size: 18,
                          color: i == _bottomBarItems.length - 1
                              ? alphaColor(theme.muted, 0.3)
                              : theme.muted,
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: '移除',
                        onPressed: _bottomBarItems.length <= 1
                            ? null
                            : () => _removeAction(id),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: _bottomBarItems.length <= 1
                              ? alphaColor(theme.muted, 0.3)
                              : theme.muted,
                        ),
                      ),
                    ],
                  ),
                );
              }),
              if (StorageService.allBottomBarActionIds
                  .any((id) => !_bottomBarItems.contains(id))) ...[
                const SizedBox(height: 6),
                Text(
                  '点选添加更多功能到底部栏：',
                  style: TextStyle(color: theme.muted, fontSize: 12),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: StorageService.allBottomBarActionIds
                      .where((id) => !_bottomBarItems.contains(id))
                      .map((id) {
                    final meta = _actionMetas[id]!;
                    return ActionChip(
                      avatar: Icon(meta.icon, size: 15, color: theme.accent),
                      label: Text(
                        meta.label,
                        style: TextStyle(color: theme.ink, fontSize: 12.5),
                      ),
                      backgroundColor: theme.surfaceSub,
                      side: BorderSide(color: theme.hair),
                      onPressed: () => _addAction(id),
                    );
                  }).toList(),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '显示右下角「+」速记按钮',
                      style: TextStyle(color: theme.ink, fontSize: 13.5),
                    ),
                  ),
                  Switch(
                    value: _showQuickAdd,
                    activeThumbColor: theme.accent,
                    onChanged: (v) async {
                      setState(() => _showQuickAdd = v);
                      await widget.storage.setShowQuickAddButton(v);
                      widget.onPreferencesChanged?.call();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _inboxFolderController,
                onChanged: (v) {
                  widget.storage.setInboxFolder(v);
                },
                style: TextStyle(color: theme.ink, fontSize: 14),
                decoration: InputDecoration(
                  labelText: '默认速记保存目录',
                  labelStyle: TextStyle(color: theme.muted, fontSize: 13),
                  hintText: 'Inbox',
                  hintStyle: TextStyle(color: alphaColor(theme.muted, 0.6)),
                  filled: true,
                  fillColor: theme.surfaceSub,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              if (widget.availableFolders.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: widget.availableFolders
                      .where((f) => f != '根目录')
                      .take(8)
                      .map((f) {
                    return ActionChip(
                      label: Text(
                        f,
                        style: TextStyle(color: theme.muted, fontSize: 11.5),
                      ),
                      backgroundColor: theme.surfaceSub,
                      side: BorderSide(color: theme.hair),
                      onPressed: () {
                        _inboxFolderController.text = f;
                        widget.storage.setInboxFolder(f);
                      },
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          _SectionCard(
            theme: theme,
            title: '左上角范围切换',
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '循环里包含「随机」',
                          style: TextStyle(color: theme.ink, fontSize: 13.5),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '打开：点左上角标签按 全部 → 精选 → 随机 轮换，随机档会把全库顺序打乱；'
                          '关闭：只在 全部 ⇄ 精选 之间切。',
                          style: TextStyle(
                            color: alphaColor(theme.muted, 0.9),
                            fontSize: 11.5,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _allowRandomScope,
                    activeThumbColor: theme.accent,
                    onChanged: (v) async {
                      setState(() => _allowRandomScope = v);
                      await widget.storage.setAllowRandomScope(v);
                      if (!v && widget.storage.scope == 'random') {
                        await widget.storage.setScope('all');
                      }
                      widget.onPreferencesChanged?.call();
                    },
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          _SectionCard(
            theme: theme,
            title: '阅读主题（7 款配色）',
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final cardWidth = (constraints.maxWidth - 10) / 2;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: AppThemes.all.map((spec) {
                      final selected = spec.id == _selectedThemeId;
                      return InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          setState(() => _selectedThemeId = spec.id);
                          widget.onThemeChanged(spec.id);
                        },
                        child: Container(
                          width: cardWidth,
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: spec.bg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: selected ? spec.accent : theme.hair,
                              width: selected ? 2 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: spec.card,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: spec.accent,
                                    width: 2.5,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      spec.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: spec.ink,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      spec.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: spec.muted,
                                        fontSize: 10.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          _SectionCard(
            theme: theme,
            title: '正文字号：${_fontSize.round()} px',
            children: [
              Slider(
                value: _fontSize,
                min: 14,
                max: 22,
                divisions: 8,
                activeColor: theme.accent,
                inactiveColor: theme.surfaceSub,
                label: '${_fontSize.round()} px',
                onChanged: (v) {
                  setState(() => _fontSize = v);
                  widget.onFontSizeChanged(v);
                },
              ),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.surfaceSub,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '卡片正文预览：把复杂的思考沉淀为可随时翻阅的随身卡片。',
                  style: TextStyle(
                    color: theme.body,
                    fontSize: _fontSize,
                    height: 1.65,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _SectionCard(
            theme: theme,
            title: '软件版本与在线更新',
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '当前版本：v$kAppVersion',
                          style: TextStyle(
                            color: theme.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _updateStatus ?? '支持直连 GitHub 或经自建服务端中转更新',
                          style: TextStyle(color: theme.muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: _checkingUpdate ? null : _checkForUpdate,
                    icon: _checkingUpdate
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            Icons.system_update_rounded,
                            size: 18,
                            color: theme.accent,
                          ),
                    label: Text(
                      _checkingUpdate ? '检查中…' : '检查更新',
                      style: TextStyle(color: theme.ink, fontSize: 13.5),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: theme.hair),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final AppThemeSpec theme;
  final String title;
  final List<Widget> children;

  const _SectionCard({
    required this.theme,
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.hair),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: theme.ink,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }
}
