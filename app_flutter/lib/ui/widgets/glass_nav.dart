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

  static const height = 66.0;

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
    final ink = dark ? vc.chipOnText : vc.accent; // WhatsApp: active tab in green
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
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 26, sigmaY: 26),
          child: Container(
            height: GlassNavBar.height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(32),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: dark
                    ? [const Color(0x6B2A2A2C), const Color(0x8C0A0A0A)]
                    : [const Color(0xB3FFFFFF), const Color(0x99F3F1EC)],
              ),
              border: Border.all(color: dark ? const Color(0x24FFFFFF) : const Color(0x14000000)),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? .5 : .12), blurRadius: 24, offset: const Offset(0, 8))],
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
                    left: _l * tw + 4,
                    width: math.max(0, (_r - _l) * tw - 8),
                    top: 6,
                    bottom: 6,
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
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? [Color.lerp(const Color(0x30FFFFFF), const Color(0x44FFFFFF), lifted)!, const Color(0x14FFFFFF)]
              : [Color.lerp(const Color(0x14000000), const Color(0x0A000000), lifted)!, Color.lerp(const Color(0x10000000), const Color(0x08000000), lifted)!],
        ),
        border: Border.all(color: dark ? const Color(0x33FFFFFF) : Color.lerp(const Color(0x0D000000), const Color(0xCCFFFFFF), lifted)!, width: 1),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: (dark ? .35 : .08) + .08 * lifted), blurRadius: 10 + 8 * lifted, offset: Offset(0, 2 + 2 * lifted)),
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
    final icon = tab.leading ?? Icon(active ? tab.activeIcon : tab.icon, size: 25, color: color);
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
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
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
            const SizedBox(height: 2),
            Text(tab.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: color, fontWeight: active ? FontWeight.w600 : FontWeight.w500)),
          ]),
        ),
      ),
    );
  }
}
