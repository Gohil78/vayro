import 'package:material_ui/material_ui.dart';

/// Vayro's two themes. 1.0.18: the soft (neumorphic) design: one warm grey
/// page colour, raised and pressed-in surfaces made of two shadows, and a
/// coral accent (#F04E3E), light and dark.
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
    required this.hi,
    required this.lo,
    required this.glass,
    required this.text,
  });

  final Color me, meText, them, themText, muted, read, stroke, badge, badgeInk, danger;

  /// WhatsApp green (FAB, switches, links), the chat wallpaper colour, the
  /// filter chips and the search field.
  final Color accent, accentInk, chatBg, chipOn, chipOnText, chipOff, field;

  /// Soft shadows (hi: light, lo: shade), glass tint, body text.
  final Color hi, lo, glass, text;

  /// Soft (neumorphic) surface: the page colour and its two shadows
  /// (hi = light from the top left, lo = shade to the bottom right), and the
  /// tint of the glass tab bar. Values from the 1.0.18 reference design.
  Color get bg => chatBg;

  static const dark = VayroColors(
    me: Color(0xFF1E1F23),
    meText: Color(0xFFF1F1F2),
    them: Color(0xFF1E1F23),
    themText: Color(0xFFF1F1F2),
    muted: Color(0xFF8D8E95),
    read: Color(0xFF2F9BFF),
    stroke: Color(0x1FFFFFFF),
    badge: Color(0xFFF04E3E),
    badgeInk: Color(0xFFFFFFFF),
    danger: Color(0xFFFF6B5E),
    accent: Color(0xFFF04E3E),
    accentInk: Color(0xFFFFFFFF),
    chatBg: Color(0xFF1E1F23),
    chipOn: Color(0xFF1E1F23),
    chipOnText: Color(0xFFF04E3E),
    chipOff: Color(0xFF1E1F23),
    field: Color(0xFF1E1F23),
    hi: Color(0xFF292B30),
    lo: Color(0xFF121316),
    glass: Color(0x14FFFFFF),
    text: Color(0xFFF1F1F2),
  );

  static const light = VayroColors(
    me: Color(0xFFE8E6E3),
    meText: Color(0xFF232326),
    them: Color(0xFFE8E6E3),
    themText: Color(0xFF232326),
    muted: Color(0xFF7D7B77),
    read: Color(0xFF2F9BFF),
    stroke: Color(0x1F000000),
    badge: Color(0xFFF04E3E),
    badgeInk: Color(0xFFFFFFFF),
    danger: Color(0xFFD93A2B),
    accent: Color(0xFFF04E3E),
    accentInk: Color(0xFFFFFFFF),
    chatBg: Color(0xFFE8E6E3),
    chipOn: Color(0xFFE8E6E3),
    chipOnText: Color(0xFFF04E3E),
    chipOff: Color(0xFFE8E6E3),
    field: Color(0xFFE8E6E3),
    hi: Color(0xFFFFFFFF),
    lo: Color(0xFFC6C3BF),
    glass: Color(0x59FFFFFF),
    text: Color(0xFF232326),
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
  final bg = vc.bg;
  final text = vc.text;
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
    surfaceContainerHighest: bg,
    surfaceContainerHigh: bg,
    surfaceContainer: bg,
    surfaceContainerLow: bg,
    surfaceContainerLowest: bg,
    surfaceTint: Colors.transparent,
    outline: vc.stroke,
    outlineVariant: vc.stroke,
  );
  final raised = SoftRaisedBorder(hi: vc.hi, lo: vc.lo, radius: 20);
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    canvasColor: bg,
    cardColor: bg,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: text,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: TextStyle(color: text, fontSize: 20, fontWeight: FontWeight.w700),
    ),
    cardTheme: CardThemeData(color: bg, elevation: 0, surfaceTintColor: Colors.transparent, shape: raised, margin: const EdgeInsets.fromLTRB(18, 6, 18, 13)),
    dialogTheme: DialogThemeData(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: SoftRaisedBorder(hi: vc.hi, lo: vc.lo, radius: 26),
      titleTextStyle: TextStyle(color: text, fontSize: 20, fontWeight: FontWeight.w700),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: SoftRaisedBorder(hi: vc.hi, lo: vc.lo, radius: 20),
    ),
    menuTheme: MenuThemeData(style: MenuStyle(backgroundColor: WidgetStatePropertyAll(bg), surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent))),
    // Every AppBar's back / close button is a round raised button (CSS `.btn`).
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => _SoftRoundIcon(icon: Icons.arrow_back_rounded, vc: vc),
      closeButtonIconBuilder: (_) => _SoftRoundIcon(icon: Icons.close_rounded, vc: vc),
    ),
    dividerTheme: DividerThemeData(color: vc.stroke, space: 1, thickness: 1),
    listTileTheme: ListTileThemeData(iconColor: vc.muted, subtitleTextStyle: TextStyle(color: vc.muted, fontSize: 14)),
    // Text fields are pressed into the page (inset shadows), like the reference.
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: bg,
      border: SoftInsetBorder(hi: vc.hi, lo: vc.lo),
      enabledBorder: SoftInsetBorder(hi: vc.hi, lo: vc.lo),
      focusedBorder: SoftInsetBorder(hi: vc.hi, lo: vc.lo, ring: vc.accent.withValues(alpha: .55)),
      errorBorder: SoftInsetBorder(hi: vc.hi, lo: vc.lo, ring: vc.danger),
      focusedErrorBorder: SoftInsetBorder(hi: vc.hi, lo: vc.lo, ring: vc.danger),
      disabledBorder: SoftInsetBorder(hi: vc.hi, lo: vc.lo),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      hintStyle: TextStyle(color: vc.muted),
      labelStyle: TextStyle(color: vc.muted),
      prefixIconColor: vc.muted,
      suffixIconColor: vc.muted,
    ),
    textSelectionTheme: TextSelectionThemeData(cursorColor: vc.accent, selectionHandleColor: vc.accent, selectionColor: vc.accent.withValues(alpha: .3)),
    // Main buttons are raised soft pills with coral text ("Continue →").
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: vc.accent,
        disabledBackgroundColor: bg,
        disabledForegroundColor: vc.muted,
        elevation: 0,
        minimumSize: const Size.fromHeight(50),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        shape: SoftRaisedBorder(hi: vc.hi, lo: vc.lo, radius: 25),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: vc.accent,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
        shape: SoftRaisedBorder(hi: vc.hi, lo: vc.lo, radius: 25),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: text,
        side: BorderSide(color: vc.stroke),
        shape: const StadiumBorder(),
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: vc.accent, textStyle: const TextStyle(fontWeight: FontWeight.w600))),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: text)),
    iconTheme: IconThemeData(color: text),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : vc.muted),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? vc.accent : bg),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.transparent : vc.lo),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? vc.accent : Colors.transparent),
      checkColor: const WidgetStatePropertyAll(Colors.white),
      side: BorderSide(color: vc.muted, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
    ),
    radioTheme: RadioThemeData(fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? vc.accent : vc.muted)),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: vc.accent, linearTrackColor: vc.lo, circularTrackColor: Colors.transparent),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: bg,
      foregroundColor: vc.accent,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      shape: SoftRaisedBorder(hi: vc.hi, lo: vc.lo, radius: 28),
    ),
    chipTheme: ChipThemeData(
      shape: SoftRaisedBorder(hi: vc.hi, lo: vc.lo, radius: 16),
      side: BorderSide.none,
      backgroundColor: bg,
      selectedColor: vc.chipOn,
      labelStyle: TextStyle(color: text, fontWeight: FontWeight.w500, fontSize: 13),
      secondaryLabelStyle: TextStyle(color: vc.chipOnText, fontWeight: FontWeight.w700, fontSize: 13),
      padding: const EdgeInsets.symmetric(horizontal: 6),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: bg,
        selectedBackgroundColor: bg,
        selectedForegroundColor: text,
        foregroundColor: vc.muted,
        side: BorderSide(color: vc.stroke),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: bg,
      showDragHandle: true,
      dragHandleColor: vc.lo,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    ),
    tooltipTheme: TooltipThemeData(decoration: BoxDecoration(color: text.withValues(alpha: .9), borderRadius: BorderRadius.circular(10)), textStyle: TextStyle(color: bg)),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFFF1F1F2) : const Color(0xFF232326),
      contentTextStyle: TextStyle(color: dark ? const Color(0xFF232326) : Colors.white),
      actionTextColor: vc.accent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    extensions: [vc],
  );
}

class _SoftRoundIcon extends StatelessWidget {
  const _SoftRoundIcon({required this.icon, required this.vc});
  final IconData icon;
  final VayroColors vc;
  @override
  Widget build(BuildContext context) => Container(
        width: 38,
        height: 38,
        decoration: ShapeDecoration(color: vc.bg, shape: SoftRaisedBorder(hi: vc.hi, lo: vc.lo, radius: 19, distance: 4, blur: 10)),
        child: Icon(icon, size: 19, color: vc.text),
      );
}

/// A shape that draws the soft "raised" look outside itself: a shade to the
/// bottom right and a light to the top left (CSS `.up`). Used for buttons,
/// cards, dialogs and menus; the Material inside paints the page colour.
class SoftRaisedBorder extends OutlinedBorder {
  const SoftRaisedBorder({required this.hi, required this.lo, this.radius = 20, this.distance = 5, this.blur = 12, super.side});
  final Color hi, lo;
  final double radius, distance, blur;

  RRect _rrect(Rect rect) => RRect.fromRectAndRadius(rect, Radius.circular(radius.clamp(0, rect.shortestSide / 2).toDouble()));

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.strokeInset);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => Path()..addRRect(_rrect(rect).deflate(side.strokeInset));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => Path()..addRRect(_rrect(rect));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (rect.isEmpty) return;
    final shape = _rrect(rect);
    canvas.save();
    canvas.clipPath(Path.combine(PathOperation.difference, Path()..addRect(rect.inflate(distance + blur * 2)), Path()..addRRect(shape)));
    final sigma = blur * .5;
    canvas.drawRRect(shape.shift(Offset(distance, distance)), Paint()
      ..color = lo
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma));
    canvas.drawRRect(shape.shift(Offset(-distance, -distance)), Paint()
      ..color = hi
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma));
    canvas.restore();
    if (side.style != BorderStyle.none && side.width > 0) canvas.drawRRect(shape.deflate(side.strokeInset / 2), side.toPaint());
  }

  @override
  SoftRaisedBorder copyWith({BorderSide? side, double? radius}) => SoftRaisedBorder(hi: hi, lo: lo, radius: radius ?? this.radius, distance: distance, blur: blur, side: side ?? this.side);

  @override
  ShapeBorder scale(double t) => SoftRaisedBorder(hi: hi, lo: lo, radius: radius * t, distance: distance * t, blur: blur * t, side: side.scale(t));

  @override
  bool operator ==(Object other) => other is SoftRaisedBorder && other.hi == hi && other.lo == lo && other.radius == radius && other.side == side && other.distance == distance;

  @override
  int get hashCode => Object.hash(hi, lo, radius, side, distance);
}

/// The border of a text field pressed into the page (CSS `.in`): inner
/// shade at the top left, inner light at the bottom right, fully rounded.
class SoftInsetBorder extends InputBorder {
  const SoftInsetBorder({required this.hi, required this.lo, this.radius = 23, this.ring});
  final Color hi, lo;
  final double radius;

  /// A thin coloured ring (focus, error).
  final Color? ring;

  RRect _rrect(Rect rect) => RRect.fromRectAndRadius(rect, Radius.circular(radius.clamp(0, rect.shortestSide / 2).toDouble()));

  @override
  bool get isOutline => false;

  @override
  InputBorder copyWith({BorderSide? borderSide}) => this;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => Path()..addRRect(_rrect(rect));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => Path()..addRRect(_rrect(rect));

  @override
  void paint(Canvas canvas, Rect rect, {double? gapStart, double gapExtent = 0.0, double gapPercentage = 0.0, TextDirection? textDirection}) {
    if (rect.isEmpty) return;
    paintSoftInset(canvas, _rrect(rect), hi: hi, lo: lo);
    if (ring != null) {
      canvas.drawRRect(_rrect(rect).deflate(.75), Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = ring!);
    }
  }

  @override
  ShapeBorder scale(double t) => SoftInsetBorder(hi: hi, lo: lo, radius: radius * t, ring: ring);

  @override
  bool operator ==(Object other) => other is SoftInsetBorder && other.hi == hi && other.lo == lo && other.radius == radius && other.ring == ring;

  @override
  int get hashCode => Object.hash(hi, lo, radius, ring);
}

/// Inner shadows of a pressed-in surface: shade 3,3 and light -3,-3, blur 7.
void paintSoftInset(Canvas canvas, RRect shape, {required Color hi, required Color lo, double distance = 3, double blur = 7}) {
  canvas.save();
  canvas.clipRRect(shape);
  void shade(Color color, Offset offset) {
    final ring = Path.combine(PathOperation.difference, Path()..addRect(shape.outerRect.inflate(30)), Path()..addRRect(shape.shift(offset)));
    canvas.drawPath(ring, Paint()
      ..color = color
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur * .5));
  }

  shade(lo, Offset(distance, distance));
  shade(hi, Offset(-distance, -distance));
  canvas.restore();
}

final vayroDark = _build(Brightness.dark);
final vayroLight = _build(Brightness.light);

/// A FilledButton that sits in a row (ListTile trailing, a header next to a
/// title). The theme's FilledButton is full width (minimumSize
/// Size.fromHeight(48)); used as a ListTile trailing that took the whole row
/// and squeezed the title to one letter per line ("Add members" vertical).
ButtonStyle compactFilledStyle() => FilledButton.styleFrom(
      minimumSize: const Size(72, 38),
      padding: const EdgeInsets.symmetric(horizontal: 18),
      visualDensity: VisualDensity.compact,
    );
