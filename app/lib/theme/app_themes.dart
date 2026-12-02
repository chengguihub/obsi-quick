import 'package:flutter/material.dart';

/// Safe opacity helper avoiding deprecated `Color.withOpacity` across Flutter versions.
Color alphaColor(Color color, double opacity) {
  final alpha = (opacity.clamp(0.0, 1.0) * 255).round();
  return color.withAlpha(alpha);
}

class AppThemeSpec {
  final String id;
  final String name;
  final String subtitle;
  final bool isDark;
  final Color bg;
  final Color card;
  final Color surfaceSub;
  final Color ink;
  final Color body;
  final Color muted;
  final Color accent;
  final Color hair;
  final Color quoteBg;
  final Color codeBg;

  const AppThemeSpec({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.isDark,
    required this.bg,
    required this.card,
    required this.surfaceSub,
    required this.ink,
    required this.body,
    required this.muted,
    required this.accent,
    required this.hair,
    required this.quoteBg,
    required this.codeBg,
  });

  ThemeData toThemeData() {
    final brightness = isDark ? Brightness.dark : Brightness.light;
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: isDark ? const Color(0xFF111111) : Colors.white,
      secondary: accent,
      onSecondary: isDark ? const Color(0xFF111111) : Colors.white,
      error: const Color(0xFFDC4C4C),
      onError: Colors.white,
      surface: card,
      onSurface: ink,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: bg,
      cardColor: card,
      dividerColor: hair,
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceSub,
        contentTextStyle: TextStyle(color: ink, fontSize: 13.5),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}

class AppThemes {
  static const String defaultThemeId = 'obsidian-own';

  static const List<AppThemeSpec> all = [
    AppThemeSpec(
      id: 'obsidian-own',
      name: 'Obsidian 同款',
      subtitle: '暖炭沙金 · 默认质感',
      isDark: true,
      bg: Color(0xFF1F1F1F),
      card: Color(0xFF252525),
      surfaceSub: Color(0xFF2C2C2C),
      ink: Color(0xFFDED8D0),
      body: Color(0xFFD6D2CC),
      muted: Color(0xFF8E8A82),
      accent: Color(0xFF9C8862),
      hair: Color(0xFF404040),
      quoteBg: Color(0xFF2B2A28),
      codeBg: Color(0xFF2F2D2A),
    ),
    AppThemeSpec(
      id: 'ios-light',
      name: '清透白',
      subtitle: '明亮极简 · 日间阅读',
      isDark: false,
      bg: Color(0xFFF7F7F8),
      card: Color(0xFFFFFFFF),
      surfaceSub: Color(0xFFECEEF2),
      ink: Color(0xFF1C1C1E),
      body: Color(0xFF2C3340),
      muted: Color(0xFF868E9B),
      accent: Color(0xFF007AFF),
      hair: Color(0xFFE5E7EB),
      quoteBg: Color(0xFFF4F8FF),
      codeBg: Color(0xFFF3F4F6),
    ),
    AppThemeSpec(
      id: 'xuanzhi',
      name: '日常宣纸',
      subtitle: '温润护眼 · 纸书体验',
      isDark: false,
      bg: Color(0xFFF4EFE4),
      card: Color(0xFFFFFCF6),
      surfaceSub: Color(0xFFECE5D3),
      ink: Color(0xFF221F1B),
      body: Color(0xFF3A3630),
      muted: Color(0xFF7C7466),
      accent: Color(0xFFB23A2B),
      hair: Color(0xFFE6DEC9),
      quoteBg: Color(0xFFF7F1E1),
      codeBg: Color(0xFFEFE9D8),
    ),
    AppThemeSpec(
      id: 'eink-gray',
      name: '墨水暖灰',
      subtitle: '低对比度 · 久读不累',
      isDark: false,
      bg: Color(0xFFEAE6DF),
      card: Color(0xFFF6F3EC),
      surfaceSub: Color(0xFFDCD8CE),
      ink: Color(0xFF26231F),
      body: Color(0xFF312E2A),
      muted: Color(0xFF6C6962),
      accent: Color(0xFF5C6F68),
      hair: Color(0xFFD6D0C4),
      quoteBg: Color(0xFFECE9E0),
      codeBg: Color(0xFFE5E1D7),
    ),
    AppThemeSpec(
      id: 'warm-dark',
      name: '深夜暖炭',
      subtitle: '琥珀微光 · 睡前阅读',
      isDark: true,
      bg: Color(0xFF181715),
      card: Color(0xFF22201D),
      surfaceSub: Color(0xFF2C2925),
      ink: Color(0xFFE5DFD3),
      body: Color(0xFFCBC5B8),
      muted: Color(0xFF8C877C),
      accent: Color(0xFFD0A86D),
      hair: Color(0xFF34312C),
      quoteBg: Color(0xFF2A2620),
      codeBg: Color(0xFF2B2824),
    ),
    AppThemeSpec(
      id: 'pine-dark',
      name: '深夜松针',
      subtitle: '林间幽绿 · 专注思考',
      isDark: true,
      bg: Color(0xFF111815),
      card: Color(0xFF18231E),
      surfaceSub: Color(0xFF22302A),
      ink: Color(0xFFDCE6DF),
      body: Color(0xFFB7C9BF),
      muted: Color(0xFF7F968A),
      accent: Color(0xFF6FB38E),
      hair: Color(0xFF273830),
      quoteBg: Color(0xFF1C2B24),
      codeBg: Color(0xFF1F2D27),
    ),
    AppThemeSpec(
      id: 'oled-dark',
      name: 'OLED 纯黑',
      subtitle: '极致省电 · 暗夜星海',
      isDark: true,
      bg: Color(0xFF000000),
      card: Color(0xFF111111),
      surfaceSub: Color(0xFF1C1D22),
      ink: Color(0xFFE8E8EA),
      body: Color(0xFFD1D5DB),
      muted: Color(0xFF8E939E),
      accent: Color(0xFF64D2FF),
      hair: Color(0xFF24252B),
      quoteBg: Color(0xFF141B24),
      codeBg: Color(0xFF1A1C23),
    ),
  ];

  static AppThemeSpec byId(String id) {
    for (final t in all) {
      if (t.id == id) return t;
    }
    return all.first;
  }

  /// Semantic star cluster palette for 3D Star Planet folders.
  static const Map<String, Color> _folderColors = {
    '1_我的观点与原则': Color(0xFFE0B36B),
    '2_现成话与好比喻': Color(0xFF6BC5A8),
    '0_收件箱': Color(0xFF64B5F6),
    '根目录': Color(0xFFD487E8),
    '90_旧库归档': Color(0xFF8C929E),
  };

  static const List<Color> _fallbackPalette = [
    Color(0xFFF09872),
    Color(0xFF81D4FA),
    Color(0xFFA5D6A7),
    Color(0xFFCE93D8),
    Color(0xFFFFD54F),
    Color(0xFF80CBC4),
  ];

  static Color folderColor(String folder) {
    final fixed = _folderColors[folder];
    if (fixed != null) return fixed;
    final hash = folder.codeUnits.fold<int>(0, (acc, c) => (acc * 31 + c) & 0x7fffffff);
    return _fallbackPalette[hash % _fallbackPalette.length];
  }
}
