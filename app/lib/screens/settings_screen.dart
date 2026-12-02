import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../services/update_service.dart';
import '../theme/app_themes.dart';

class SettingsScreen extends StatefulWidget {
  final StorageService storage;
  final AppThemeSpec currentTheme;
  final double currentFontSize;
  final int cachedNoteCount;
  final String? lastSyncText;
  final ValueChanged<String> onThemeChanged;
  final ValueChanged<double> onFontSizeChanged;
  final Future<void> Function(String baseUrl, String appToken) onSaveConnection;
  final Future<void> Function() onManualSync;

  const SettingsScreen({
    super.key,
    required this.storage,
    required this.currentTheme,
    required this.currentFontSize,
    required this.cachedNoteCount,
    required this.lastSyncText,
    required this.onThemeChanged,
    required this.onFontSizeChanged,
    required this.onSaveConnection,
    required this.onManualSync,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _urlController;
  late final TextEditingController _tokenController;
  late String _selectedThemeId;
  late double _fontSize;
  bool _obscureToken = true;
  bool _testing = false;
  bool _syncing = false;
  bool _checkingUpdate = false;
  String? _testResult;
  bool _testSuccess = false;
  String? _updateStatus;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.storage.baseUrl);
    _tokenController = TextEditingController(text: widget.storage.appToken);
    _selectedThemeId = widget.currentTheme.id;
    _fontSize = widget.currentFontSize;
  }

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _testConnection() async {
    final url = _urlController.text.trim();
    final token = _tokenController.text.trim();
    if (url.isEmpty) {
      setState(() {
        _testResult = '请先填写服务器地址';
        _testSuccess = false;
      });
      return;
    }

    setState(() {
      _testing = true;
      _testResult = null;
    });

    try {
      final api = ApiService(baseUrl: url, appToken: token);
      final health = await api.checkHealth();
      // Verify token against /api/graph as well so 401 is caught immediately.
      await api.fetchGraph();
      await widget.onSaveConnection(url, token);
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testSuccess = true;
        _testResult =
            '连接成功：共 ${health.mdCount} 篇笔记，上次同步 ${health.lastSync ?? "未知"}';
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testSuccess = false;
        _testResult = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testSuccess = false;
        _testResult = '无法连接到服务器：$e';
      });
    }
  }

  Future<void> _triggerSync() async {
    await widget.onSaveConnection(
      _urlController.text.trim(),
      _tokenController.text.trim(),
    );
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
              if (!context.mounted) return;
              Navigator.of(context).pop();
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
            title: '服务端连接',
            children: [
              TextField(
                controller: _urlController,
                keyboardType: TextInputType.url,
                style: TextStyle(color: theme.ink, fontSize: 14.5),
                decoration: InputDecoration(
                  labelText: '服务器地址',
                  labelStyle: TextStyle(color: theme.muted, fontSize: 13),
                  hintText: 'https://your-domain.example.com',
                  hintStyle: TextStyle(color: alphaColor(theme.muted, 0.6)),
                  filled: true,
                  fillColor: theme.surfaceSub,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _tokenController,
                obscureText: _obscureToken,
                style: TextStyle(color: theme.ink, fontSize: 14.5),
                decoration: InputDecoration(
                  labelText: 'App 访问令牌（APP_API_TOKEN，可选）',
                  labelStyle: TextStyle(color: theme.muted, fontSize: 13),
                  hintText: '与服务端 .env 中 APP_API_TOKEN 一致',
                  hintStyle: TextStyle(color: alphaColor(theme.muted, 0.6)),
                  filled: true,
                  fillColor: theme.surfaceSub,
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureToken
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      color: theme.muted,
                      size: 20,
                    ),
                    onPressed: () =>
                        setState(() => _obscureToken = !_obscureToken),
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              if (_testResult != null) ...[
                const SizedBox(height: 10),
                Text(
                  _testResult!,
                  style: TextStyle(
                    color: _testSuccess
                        ? const Color(0xFF4CAF50)
                        : const Color(0xFFE05A5A),
                    fontSize: 12.5,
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
                        _testing ? '测试中…' : '测试连接',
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
                        _syncing ? '同步中…' : '立即全量同步',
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
            title: '阅读主题（7 款配色）',
            children: [
              Wrap(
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
                      width: (MediaQuery.of(context).size.width - 74) / 2,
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
                              border: Border.all(color: spec.accent, width: 2.5),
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
                  '卡片正文预览：把复杂的思考沉淀为可随时翻阅的知识星图。',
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
