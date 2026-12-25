import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Soft (neumorphic) building blocks of the 1.0.18 design. Every surface is
/// the page colour; a raised one (CSS `.up`) has a shade to the bottom right
/// and a light to the top left, a pressed-in one (CSS `.in`) has them inside.

/// Raised (default) or pressed-in surface.
class SoftBox extends StatelessWidget {
  const SoftBox({super.key, required this.child, this.radius = 20, this.inset = false, this.padding = EdgeInsets.zero, this.color, this.circle = false, this.small = false});
  final Widget child;
  final double radius;
  final bool inset;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final bool circle;

  /// Smaller shadow (chips, reaction pills).
  final bool small;

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final d = small ? 3.0 : 5.0;
    final blur = small ? 7.0 : 12.0;
    final r = circle ? 999.0 : radius;
    // Own Material so ListTiles / InkWells inside keep their ink.
    final content = Material(type: MaterialType.transparency, child: Padding(padding: padding, child: child));
    if (inset) {
      return CustomPaint(
        painter: _InsetPainter(vc.hi, vc.lo, r, color ?? vc.bg),
        child: content,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? vc.bg,
        borderRadius: BorderRadius.circular(r),
        boxShadow: [
          BoxShadow(color: vc.lo, offset: Offset(d, d), blurRadius: blur * .85),
          BoxShadow(color: vc.hi, offset: Offset(-d, -d), blurRadius: blur * .85),
        ],
      ),
      child: content,
    );
  }
}

class _InsetPainter extends CustomPainter {
  _InsetPainter(this.hi, this.lo, this.radius, this.fill);
  final Color hi, lo, fill;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius.clamp(0, size.shortestSide / 2).toDouble()));
    canvas.drawRRect(shape, Paint()..color = fill);
    paintSoftInset(canvas, shape, hi: hi, lo: lo);
  }

  @override
  bool shouldRepaint(_InsetPainter old) => old.hi != hi || old.lo != lo || old.radius != radius || old.fill != fill;
}

/// Tap target that looks raised and is pressed in while held.
class SoftPressable extends StatefulWidget {
  const SoftPressable({super.key, required this.child, this.onTap, this.onLongPress, this.radius = 20, this.padding = EdgeInsets.zero, this.inset = false, this.semanticLabel, this.circle = false});
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double radius;
  final EdgeInsetsGeometry padding;

  /// Drawn pressed-in even when not held (a selected chip).
  final bool inset;
  final String? semanticLabel;
  final bool circle;

  @override
  State<SoftPressable> createState() => _SoftPressableState();
}

class _SoftPressableState extends State<SoftPressable> {
  bool _down = false;
  void _set(bool v) {
    if (mounted && v != _down) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return Semantics(
      button: enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _set(true) : null,
        onTapUp: enabled ? (_) => _set(false) : null,
        onTapCancel: enabled ? () => _set(false) : null,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                _set(false);
                HapticFeedback.mediumImpact();
                widget.onLongPress!();
              },
        child: SoftBox(radius: widget.radius, circle: widget.circle, inset: _down || widget.inset, padding: widget.padding, child: widget.child),
      ),
    );
  }
}

/// Round raised icon button (CSS `.btn`, 44 px; 38 px in a chat header).
class SoftIconButton extends StatelessWidget {
  const SoftIconButton({super.key, required this.icon, required this.onTap, this.tooltip, this.size = 44, this.color, this.fill, this.iconSize});
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final double size;
  final Color? color;

  /// Solid colour (the red end-call button).
  final Color? fill;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final b = SoftPressable(
      circle: true,
      onTap: onTap,
      semanticLabel: tooltip,
      child: SizedBox(
        width: size,
        height: size,
        child: fill == null
            ? Icon(icon, size: iconSize ?? size * .45, color: color ?? (onTap == null ? vc.muted : vc.text))
            : DecoratedBox(
                decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
                child: Icon(icon, size: iconSize ?? size * .45, color: color ?? Colors.white),
              ),
      ),
    );
    return tooltip == null ? b : Tooltip(message: tooltip!, excludeFromSemantics: true, child: b);
  }
}

/// Pressed-in circle with an icon or emoji in it (settings rows, "+ My status").
class SoftIconWell extends StatelessWidget {
  const SoftIconWell({super.key, this.icon, this.child, this.size = 46, this.color});
  final IconData? icon;
  final Widget? child;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) => SoftBox(
        inset: true,
        circle: true,
        child: SizedBox(width: size, height: size, child: Center(child: child ?? Icon(icon, size: size * .46, color: color ?? context.vc.text))),
      );
}

/// A list row as a raised card (CSS `.row.up`): leading, title, subtitle,
/// something on the right. Pressed in while held.
class SoftRow extends StatelessWidget {
  const SoftRow({super.key, required this.leading, required this.title, this.subtitle, this.trailing, this.onTap, this.onLongPress, this.margin = const EdgeInsets.only(bottom: 13), this.titleColor});
  final Widget leading;
  final Widget title;
  final Widget? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry margin;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    return Padding(
      padding: margin,
      child: SoftPressable(
        radius: 20,
        padding: const EdgeInsets.all(11),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Row(children: [
          leading,
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              DefaultTextStyle.merge(style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: titleColor ?? vc.text), maxLines: 1, overflow: TextOverflow.ellipsis, child: title),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: DefaultTextStyle.merge(style: TextStyle(fontSize: 14, color: vc.muted), maxLines: 1, overflow: TextOverflow.ellipsis, child: subtitle!),
                ),
            ]),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ]),
      ),
    );
  }
}

/// Small muted section heading (CSS `h2`, 13 px).
class SoftHeading extends StatelessWidget {
  const SoftHeading(this.text, {super.key, this.padding = const EdgeInsets.fromLTRB(4, 6, 4, 14)});
  final String text;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.vc.muted)),
      );
}

/// Page header (CSS `header`): big title on the left, round buttons on the right.
class SoftHeader extends StatelessWidget implements PreferredSizeWidget {
  const SoftHeader({super.key, required this.title, this.actions = const [], this.leading, this.subtitle, this.titleSize = 27, this.onTitleLongPress, this.onTitleTap});
  final String title;
  final List<Widget> actions;
  final Widget? leading;
  final Widget? subtitle;
  final double titleSize;
  final VoidCallback? onTitleLongPress;
  final VoidCallback? onTitleTap;

  @override
  Size get preferredSize => const Size.fromHeight(74);

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final top = MediaQuery.paddingOf(context).top;
    final compact = leading != null;
    return Material(
      color: vc.bg,
      child: Padding(
        padding: EdgeInsets.fromLTRB(compact ? 12 : 20, top + (compact ? 12 : 16), compact ? 12 : 20, 10),
        child: Row(children: [
          if (leading != null) ...[leading!, const SizedBox(width: 10)],
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: onTitleLongPress,
              onTap: onTitleTap,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: titleSize, fontWeight: FontWeight.w700, color: vc.text)),
                ?subtitle,
              ]),
            ),
          ),
          for (final a in actions) Padding(padding: EdgeInsets.only(left: compact ? 8 : 12), child: a),
        ]),
      ),
    );
  }
}

/// Back button of a sub page: round raised ← (38 px).
class SoftBackButton extends StatelessWidget {
  const SoftBackButton({super.key, this.onTap});
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => SoftIconButton(
        icon: Icons.arrow_back_rounded,
        size: 38,
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onTap: onTap ?? () => Navigator.of(context).maybePop(),
      );
}

/// AppBar for sub pages in the soft style: round back button, 20 px title.
PreferredSizeWidget softAppBar(BuildContext context, String title, {List<Widget> actions = const [], Widget? subtitle, VoidCallback? onBack, bool back = true}) => SoftHeader(
      title: title,
      titleSize: 20,
      subtitle: subtitle,
      leading: back && (onBack != null || Navigator.of(context).canPop()) ? SoftBackButton(onTap: onBack) : null,
      actions: actions,
    );

/// Filter chip (CSS `.chips button`): raised, pressed in and coral when on.
class SoftChip extends StatelessWidget {
  const SoftChip({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    return Semantics(
      selected: selected,
      child: SoftPressable(
        radius: 16,
        inset: selected,
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Text(label, style: TextStyle(fontSize: 13, color: selected ? vc.accent : vc.text, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
      ),
    );
  }
}

/// Two-way switch (CSS `.seg`): a pressed-in track with a raised slider.
class SoftSegment extends StatelessWidget {
  const SoftSegment({super.key, required this.labels, required this.index, required this.onChanged});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final n = labels.length;
    return SoftBox(
      inset: true,
      radius: 22,
      padding: const EdgeInsets.all(4),
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth / n;
        return SizedBox(
          height: 38,
          child: Stack(children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 350),
              curve: const Cubic(.4, 0, .2, 1),
              left: index * w,
              width: w,
              top: 0,
              bottom: 0,
              child: const SoftBox(radius: 18, small: true, child: SizedBox.expand()),
            ),
            Row(children: [
              for (var i = 0; i < n; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: i == index,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(i),
                      child: Center(
                        child: Text(labels[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: i == index ? vc.text : vc.muted, fontWeight: i == index ? FontWeight.w700 : FontWeight.w400)),
                      ),
                    ),
                  ),
                ),
            ]),
          ]),
        );
      }),
    );
  }
}

/// Coral count pill (CSS `.badge`).
class SoftBadge extends StatelessWidget {
  const SoftBadge(this.count, {super.key, this.muted = false});
  final int count;
  final bool muted;
  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    return Container(
      constraints: const BoxConstraints(minWidth: 20),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(color: muted ? vc.muted : vc.accent, borderRadius: BorderRadius.circular(9)),
      child: Text(count > 0 ? (count > 99 ? '99+' : '$count') : '', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

/// Soft pill button with text (Accept / Decline, inline actions).
class SoftPillButton extends StatelessWidget {
  const SoftPillButton({super.key, required this.label, required this.onTap, this.color, this.filled = false});
  final String label;
  final VoidCallback? onTap;
  final Color? color;

  /// Coral pill with white text (the main action of a row).
  final bool filled;
  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final ink = filled ? Colors.white : (color ?? vc.accent);
    return SoftPressable(
      radius: 18,
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        constraints: const BoxConstraints(minHeight: 36, minWidth: 64),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: filled ? BoxDecoration(color: vc.accent, borderRadius: BorderRadius.circular(18)) : null,
        alignment: Alignment.center,
        child: Text(label, maxLines: 1, style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 14)),
      ),
    );
  }
}

/// Decoration for a Container: raised (CSS `.up`) or pressed in (CSS `.in`).
Decoration softDecoration(BuildContext context, {bool inset = false, double radius = 20, Color? color}) {
  final vc = context.vc;
  return ShapeDecoration(
    color: color ?? vc.bg,
    shape: inset ? SoftInsetBorder(hi: vc.hi, lo: vc.lo, radius: radius) : SoftRaisedBorder(hi: vc.hi, lo: vc.lo, radius: radius),
  );
}

/// The login "orb" (CSS `.orb`): a pressed-in circle with an icon and a
/// coral arc turning around it.
class SoftOrb extends StatefulWidget {
  const SoftOrb({super.key, required this.icon, this.size = 104});
  final IconData icon;
  final double size;
  @override
  State<SoftOrb> createState() => _SoftOrbState();
}

class _SoftOrbState extends State<SoftOrb> with SingleTickerProviderStateMixin {
  // Still under `flutter test` (an endless animation never settles).
  static final _still = Platform.environment.containsKey('FLUTTER_TEST');
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 2));

  @override
  void initState() {
    super.initState();
    if (!_still) _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    return Center(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: Stack(children: [
          Positioned.fill(child: SoftBox(inset: true, circle: true, child: Center(child: Icon(widget.icon, size: widget.size * .38, color: vc.text)))),
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: RotationTransition(turns: _c, child: CustomPaint(painter: _ArcPainter(vc.accent))),
            ),
          ),
        ]),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawArc((Offset.zero & size).deflate(1), -2.36, 1.57, false, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.color != color;
}
