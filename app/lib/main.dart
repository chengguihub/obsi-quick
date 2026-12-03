import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/home_screen.dart';
import 'services/storage_service.dart';
import 'theme/app_themes.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final storage = await StorageService.create();
  await storage.initCacheDir();
  runApp(ObsiQuickApp(storage: storage));
}

class ObsiQuickApp extends StatefulWidget {
  final StorageService storage;

  const ObsiQuickApp({super.key, required this.storage});

  @override
  State<ObsiQuickApp> createState() => _ObsiQuickAppState();
}

class _ObsiQuickAppState extends State<ObsiQuickApp> {
  late String _themeId;
  late double _fontSize;

  @override
  void initState() {
    super.initState();
    _themeId = widget.storage.themeId;
    _fontSize = widget.storage.fontSize;
  }

  void _updateTheme(String nextId) {
    widget.storage.setThemeId(nextId);
    setState(() => _themeId = nextId);
  }

  void _updateFontSize(double nextSize) {
    widget.storage.setFontSize(nextSize);
    setState(() => _fontSize = nextSize);
  }

  @override
  Widget build(BuildContext context) {
    final themeSpec = AppThemes.byId(_themeId);
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness:
            themeSpec.isDark ? Brightness.light : Brightness.dark,
        systemNavigationBarColor: themeSpec.bg,
        systemNavigationBarIconBrightness:
            themeSpec.isDark ? Brightness.light : Brightness.dark,
      ),
    );

    return MaterialApp(
      title: '快曜',
      debugShowCheckedModeBanner: false,
      theme: themeSpec.toThemeData(),
      home: HomeScreen(
        storage: widget.storage,
        theme: themeSpec,
        fontSize: _fontSize,
        onThemeChanged: _updateTheme,
        onFontSizeChanged: _updateFontSize,
      ),
    );
  }
}
