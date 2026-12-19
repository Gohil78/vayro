import 'package:material_ui/material_ui.dart';

/// Vayro's two themes, matching css/app.css: pure black and off-white.
@immutable
class VayroColors extends ThemeExtension<VayroColors> {
  const VayroColors({
    required this.me,
    required this.meText,
    required this.them,
    required this.themText,
    required this.muted,
    required this.read,
    required this.stroke,
    required this.badge,
    required this.badgeInk,
    required this.danger,
  });

  final Color me, meText, them, themText, muted, read, stroke, badge, badgeInk, danger;

  static const dark = VayroColors(
    me: Color(0xFF2A2A2C),
    meText: Color(0xFFF5F3EE),
    them: Color(0xFF151515),
    themText: Color(0xFFF5F3EE),
    muted: Color(0xFF8D8B87),
    read: Color(0xFF53BDEB),
    stroke: Color(0x17FFFFFF),
    badge: Color(0xFFF5F3EE),
    badgeInk: Color(0xFF000000),
    danger: Color(0xFFFF453A),
  );

  static const light = VayroColors(
    me: Color(0xFF1C1C1E),
    meText: Color(0xFFFAF8F3),
    them: Color(0xFFFFFFFF),
    themText: Color(0xFF111111),
    muted: Color(0xFF6B6862),
    read: Color(0xFF53BDEB),
    stroke: Color(0x14000000),
    badge: Color(0xFF111111),
    badgeInk: Color(0xFFFAF8F3),
    danger: Color(0xFFD92D20),
  );

  @override
  VayroColors copyWith() => this;

  @override
  VayroColors lerp(ThemeExtension<VayroColors>? other, double t) => t < .5 ? this : (other as VayroColors? ?? this);
}

extension VayroColorsX on BuildContext {
  VayroColors get vc => Theme.of(this).extension<VayroColors>() ?? VayroColors.dark;
}

ThemeData _build(Brightness b) {
  final dark = b == Brightness.dark;
  final bg = dark ? const Color(0xFF000000) : const Color(0xFFFAF8F3);
  final text = dark ? const Color(0xFFF5F3EE) : const Color(0xFF111111);
  final surface = dark ? const Color(0xFF121212) : const Color(0xFFFFFFFF);
  final scheme = ColorScheme(
    brightness: b,
    primary: text,
    onPrimary: bg,
    secondary: text,
    onSecondary: bg,
    error: dark ? const Color(0xFFFF453A) : const Color(0xFFD92D20),
    onError: Colors.white,
    surface: bg,
    onSurface: text,
    surfaceContainerHighest: dark ? const Color(0xFF1C1C1E) : const Color(0xFFEFEDE7),
    surfaceContainerHigh: surface,
    surfaceContainer: surface,
    outline: dark ? const Color(0x33FFFFFF) : const Color(0x22000000),
  );
  final vc = dark ? VayroColors.dark : VayroColors.light;
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(backgroundColor: bg, foregroundColor: text, elevation: 0, scrolledUnderElevation: 0, centerTitle: false),
    dividerTheme: DividerThemeData(color: vc.stroke, space: 1, thickness: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      hintStyle: TextStyle(color: vc.muted),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: text, foregroundColor: bg, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
    chipTheme: ChipThemeData(shape: const StadiumBorder(), side: BorderSide(color: vc.stroke)),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: surface, showDragHandle: true),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: text, contentTextStyle: TextStyle(color: bg)),
    extensions: [vc],
  );
}

final vayroDark = _build(Brightness.dark);
final vayroLight = _build(Brightness.light);
