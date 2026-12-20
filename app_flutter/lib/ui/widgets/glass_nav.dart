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

/// Floating "liquid glass" tab bar: frosted, translucent, rounded, with a
/// soft highlight pill under the active tab. Black and off-white only.
class GlassNavBar extends StatelessWidget {
  const GlassNavBar({super.key, required this.tabs, required this.index, required this.onTap});
  final List<GlassTab> tabs;
  final int index;
  final ValueChanged<int> onTap;

  static const height = 66.0;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final vc = context.vc;
    final ink = Theme.of(context).colorScheme.onSurface;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 0, 14, bottom > 0 ? bottom : 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 26, sigmaY: 26),
          child: Container(
            height: height,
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
            child: Row(children: [
              for (var i = 0; i < tabs.length; i++)
                Expanded(
                  child: _TabButton(
                    tab: tabs[i],
                    active: i == index,
                    ink: ink,
                    muted: vc.muted,
                    pill: dark ? const Color(0x1FFFFFFF) : const Color(0x12000000),
                    badgeBg: vc.badge,
                    badgeInk: vc.badgeInk,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onTap(i);
                    },
                  ),
                ),
            ]),
          ),
        ),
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
