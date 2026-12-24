import 'package:material_ui/material_ui.dart';

/// Vayro's two themes, WhatsApp colours (1.0.12), matching css/app.css.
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
    required this.accent,
    required this.accentInk,
    required this.chatBg,
    required this.chipOn,
    required this.chipOnText,
    required this.chipOff,
    required this.field,
  });

  final Color me, meText, them, themText, muted, read, stroke, badge, badgeInk, danger;

  /// WhatsApp green (FAB, switches, links), the chat wallpaper colour, the
  /// filter chips and the search field.
  final Color accent, accentInk, chatBg, chipOn, chipOnText, chipOff, field;

  static const dark = VayroColors(
    me: Color(0xFF005C4B),
    meText: Color(0xFFE9EDEF),
    them: Color(0xFF202C33),
    themText: Color(0xFFE9EDEF),
    muted: Color(0xFF8696A0),
    read: Color(0xFF53BDEB),
    stroke: Color(0x1FFFFFFF),
    badge: Color(0xFF21C063),
    badgeInk: Color(0xFF111B21),
    danger: Color(0xFFF15C6D),
    accent: Color(0xFF21C063),
    accentInk: Color(0xFF111B21),
    chatBg: Color(0xFF0B141A),
    chipOn: Color(0xFF103529),
    chipOnText: Color(0xFFD9FDD3),
    chipOff: Color(0xFF202C33),
    field: Color(0xFF202C33),
  );

  static const light = VayroColors(
    me: Color(0xFFD9FDD3),
    meText: Color(0xFF111B21),
    them: Color(0xFFFFFFFF),
    themText: Color(0xFF111B21),
    muted: Color(0xFF667781),
    read: Color(0xFF53BDEB),
    stroke: Color(0x1A0B141A),
    badge: Color(0xFF25D366),
    badgeInk: Color(0xFFFFFFFF),
    danger: Color(0xFFEA0038),
    accent: Color(0xFF1DAA61),
    accentInk: Color(0xFFFFFFFF),
    chatBg: Color(0xFFEFEAE2),
    chipOn: Color(0xFFD9FDD3),
    chipOnText: Color(0xFF15603E),
    chipOff: Color(0xFFF0F2F5),
    field: Color(0xFFF0F2F5),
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
  final vc = dark ? VayroColors.dark : VayroColors.light;
  final bg = dark ? const Color(0xFF0B141A) : const Color(0xFFFFFFFF);
  final text = dark ? const Color(0xFFE9EDEF) : const Color(0xFF111B21);
  final surface = dark ? const Color(0xFF111B21) : const Color(0xFFFFFFFF);
  final scheme = ColorScheme(
    brightness: b,
    primary: vc.accent,
    onPrimary: vc.accentInk,
    secondary: vc.accent,
    onSecondary: vc.accentInk,
    error: vc.danger,
    onError: Colors.white,
    surface: bg,
    onSurface: text,
    onSurfaceVariant: vc.muted,
    surfaceContainerHighest: vc.field,
    surfaceContainerHigh: dark ? const Color(0xFF1F2C34) : const Color(0xFFFFFFFF),
    surfaceContainer: surface,
    outline: vc.stroke,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: text,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(color: text, fontSize: 20, fontWeight: FontWeight.w500),
    ),
    dividerTheme: DividerThemeData(color: vc.stroke, space: 1, thickness: 1),
    listTileTheme: ListTileThemeData(iconColor: vc.muted, subtitleTextStyle: TextStyle(color: vc.muted, fontSize: 14)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: vc.field,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      hintStyle: TextStyle(color: vc.muted),
      prefixIconColor: vc.muted,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: vc.accent,
        foregroundColor: vc.accentInk,
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: vc.accent)),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? vc.accentInk : null),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? vc.accent : null),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: vc.accent),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: vc.accent,
      foregroundColor: vc.accentInk,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide.none,
      backgroundColor: vc.chipOff,
      selectedColor: vc.chipOn,
      labelStyle: TextStyle(color: vc.muted, fontWeight: FontWeight.w500, fontSize: 14),
      secondaryLabelStyle: TextStyle(color: vc.chipOnText, fontWeight: FontWeight.w500, fontSize: 14),
      padding: const EdgeInsets.symmetric(horizontal: 4),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: surface, showDragHandle: true),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFFE9EDEF) : const Color(0xFF323739),
      contentTextStyle: TextStyle(color: dark ? const Color(0xFF111B21) : Colors.white),
    ),
    extensions: [vc],
  );
}

final vayroDark = _build(Brightness.dark);
final vayroLight = _build(Brightness.light);

/// A FilledButton that sits in a row (ListTile trailing, a header next to a
/// title). The theme's FilledButton is full width (minimumSize
/// Size.fromHeight(48)); used as a ListTile trailing that took the whole row
/// and squeezed the title to one letter per line ("Add members" vertical).
ButtonStyle compactFilledStyle() => FilledButton.styleFrom(
      minimumSize: const Size(72, 40),
      padding: const EdgeInsets.symmetric(horizontal: 18),
      visualDensity: VisualDensity.compact,
    );
