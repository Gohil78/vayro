import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

class GlassTab {
  const GlassTab({required this.icon, required this.activeIcon, required this.label, this.badge = 0, this.leading});
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final int badge;

  /// Replaces the icon (the "You" tab shows the profile photo).
  final Widget? leading;
}

/// Floating "liquid glass" tab bar: frosted, translucent, rounded. The glass
/// selector slides from tab to tab like a drop of liquid: its leading edge
/// runs ahead, the trailing edge catches up with a soft overshoot, and it
/// bulges a little while it moves (iOS 26 / WhatsApp style). It can also be
/// dragged with a finger and snaps to the nearest tab.
class GlassNavBar extends StatefulWidget {
  const GlassNavBar({super.key, required this.tabs, required this.index, required this.onTap});
  final List<GlassTab> tabs;
  final int index;
  final ValueChanged<int> onTap;

  static const height = 68.0;

  @override
  State<GlassNavBar> createState() => _GlassNavBarState();
}

class _GlassNavBarState extends State<GlassNavBar> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 560))..addListener(() => setState(() {}));
  static const _lead = Interval(0.0, 0.72, curve: Curves.easeOutCubic);
  static const _trail = Interval(0.12, 1.0, curve: Curves.easeOutBack);

  late double _from = widget.index.toDouble();
  late double _to = widget.index.toDouble();
  double? _drag; // selector position (in tabs) while a finger drags it
  double _l = 0, _r = 1; // current edges, in tabs

  @override
  void didUpdateWidget(covariant GlassNavBar old) {
    super.didUpdateWidget(old);
    if (widget.index != old.index && _drag == null && widget.index.toDouble() != _to) _slideTo(widget.index.toDouble());
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _slideTo(double target) {
    _from = _c.isAnimating || _drag != null ? _l : _to;
    _to = target;
    _c.forward(from: 0);
  }

  void _edges() {
    final last = (widget.tabs.length - 1).toDouble();
    if (_drag != null) {
      _l = _drag!.clamp(0, last).toDouble();
      _r = _l + 1;
      return;
    }
    final t = _c.isAnimating ? _c.value : 1.0;
    final d = _to - _from;
    if (d >= 0) {
      _r = _from + 1 + d * _lead.transform(t);
      _l = _from + d * _trail.transform(t);
    } else {
      _l = _from + d * _lead.transform(t);
      _r = _from + 1 + d * _trail.transform(t);
    }
    if (_r - _l < .62) {
      final m = (_l + _r) / 2;
      _l = m - .31;
      _r = m + .31;
    }
  }

  void _tap(int i) {
    HapticFeedback.selectionClick();
    widget.onTap(i);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final vc = context.vc;
    final ink = vc.accent; // soft design: the active tab is coral and bold
    final bottom = MediaQuery.paddingOf(context).bottom;
    final n = widget.tabs.length;
    _edges();
    final moving = _drag != null || _c.isAnimating;
    final bulge = _drag != null ? 1.0 : (_c.isAnimating ? math.sin(math.pi * _c.value) : 0.0);
    // Which tab the selector is over right now (label turns dark under it).
    final over = ((_l + _r) / 2 - .5).round().clamp(0, n - 1);
    final active = moving ? over : widget.index;

    return Padding(
      padding: EdgeInsets.fromLTRB(14, 0, 14, bottom > 0 ? bottom : 12),
      // Liquid glass bar of the reference: a clear tint over a light blur,
      // bright rims, and a soft drop shadow.
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(34),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? .45 : .18), blurRadius: 30, offset: const Offset(0, 10))],
        ),
        child: ClipRRect(
        borderRadius: BorderRadius.circular(34),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 9, sigmaY: 9),
          child: Container(
            height: GlassNavBar.height,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(34),
              color: Color.alphaBlend(vc.glass, vc.bg.withValues(alpha: .55)),
              border: Border.all(color: Colors.white.withValues(alpha: dark ? .12 : .6), width: 1.2),
            ),
            child: LayoutBuilder(builder: (context, box) {
              final tw = box.maxWidth / n;
              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: (d) {
                  _c.stop();
                  setState(() => _drag = (d.localPosition.dx / tw - .5).clamp(0, n - 1).toDouble());
                  HapticFeedback.selectionClick();
                },
                onHorizontalDragUpdate: (d) => setState(() => _drag = (_drag! + d.delta.dx / tw).clamp(-.15, n - .85).toDouble()),
                onHorizontalDragEnd: (_) {
                  final target = _drag!.round().clamp(0, n - 1);
                  _from = _drag!;
                  _drag = null;
                  _to = target.toDouble();
                  _c.forward(from: 0);
                  if (target != widget.index) _tap(target);
                },
                child: Stack(children: [
                  // The liquid glass selector.
                  Positioned(
                    left: _l * tw,
                    width: math.max(0, (_r - _l) * tw),
                    top: 0,
                    bottom: 0,
                    child: Transform.scale(
                      scaleX: 1 + .04 * bulge,
                      scaleY: 1 + .10 * bulge,
                      child: _GlassDrop(dark: dark, lifted: bulge),
                    ),
                  ),
                  Row(children: [
                    for (var i = 0; i < n; i++)
                      Expanded(
                        child: _TabButton(
                          tab: widget.tabs[i],
                          active: i == active,
                          ink: ink,
                          muted: vc.muted,
                          pill: Colors.transparent,
                          badgeBg: vc.badge,
                          badgeInk: vc.badgeInk,
                          onTap: () => _tap(i),
                        ),
                      ),
                  ]),
                ]),
              );
            }),
          ),
        ),
      ),
      ),
    );
  }
}

/// The selector itself: a clear glass capsule with a bright rim on top and a
/// soft shadow, a little brighter while it is moving.
class _GlassDrop extends StatelessWidget {
  const _GlassDrop({required this.dark, required this.lifted});
  final bool dark;
  final double lifted;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      // The glass pill (#pill): almost clear, a white rim, a 135° shine and
      // a soft shadow under it.
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0, .3, .7, 1],
          colors: [
            Colors.white.withValues(alpha: (dark ? .18 : .45) + .1 * lifted),
            Colors.white.withValues(alpha: dark ? .03 : .06),
            Colors.white.withValues(alpha: dark ? .03 : .06),
            Colors.white.withValues(alpha: dark ? .12 : .28),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: dark ? .35 : .9), width: 1.4),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: .18 + .06 * lifted), blurRadius: 16, offset: const Offset(0, 6)),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({required this.tab, required this.active, required this.ink, required this.muted, required this.pill, required this.badgeBg, required this.badgeInk, required this.onTap});
  final GlassTab tab;
  final bool active;
  final Color ink, muted, pill, badgeBg, badgeInk;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? ink : muted;
    final icon = tab.leading ?? AnimatedScale(scale: active ? 1.18 : 1, duration: const Duration(milliseconds: 300), child: Icon(active ? tab.activeIcon : tab.icon, size: 21, color: color));
    return Semantics(
      selected: active,
      button: true,
      label: tab.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(26),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          margin: EdgeInsets.zero,
          decoration: BoxDecoration(color: active ? pill : Colors.transparent, borderRadius: BorderRadius.circular(26)),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Stack(clipBehavior: Clip.none, children: [
              icon,
              if (tab.badge > 0)
                Positioned(
                  right: -10,
                  top: -4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    constraints: const BoxConstraints(minWidth: 18),
                    decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(10)),
                    child: Text(tab.badge > 99 ? '99+' : '${tab.badge}', textAlign: TextAlign.center, style: TextStyle(color: badgeInk, fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ),
            ]),
            const SizedBox(height: 3),
            Text(tab.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: color, fontWeight: active ? FontWeight.w700 : FontWeight.w400)),
          ]),
        ),
      ),
    );
  }
}
