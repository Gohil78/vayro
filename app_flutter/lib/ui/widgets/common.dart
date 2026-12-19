import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../theme.dart';

int hueOf(String? id) {
  var x = 0;
  for (final c in (id ?? '').codeUnits) {
    x = (x * 33 + c) & 0xFFFFFFFF;
  }
  return x % 360;
}

/// Round avatar: photo, or initials on a colour from the user id (like the web).
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.name, this.url, this.id, this.size = 48, this.group = false});
  final String name;
  final String? url;
  final String? id;
  final double size;
  final bool group;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = HSLColor.fromAHSL(1, hueOf(id ?? name).toDouble(), .35, dark ? .28 : .42).toColor();
    final letters = name.replaceAll('@', '').trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).take(2).map((s) => s.characters.first.toUpperCase()).join();
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: group
          ? Icon(Icons.groups_rounded, color: Colors.white, size: size * .5)
          : Text(letters.isEmpty ? '?' : letters, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: size * .38)),
    );
    if (url == null) return fallback;
    return ClipOval(
      child: Image.network(url!, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
    );
  }
}

/// Message ticks: clock (sending), ✓ sent, ✓✓ delivered, blue ✓✓ read, ! failed.
class Ticks extends StatelessWidget {
  const Ticks(this.tick, {super.key, this.color, this.size = 16});
  final Tick tick;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final c = color ?? vc.muted;
    switch (tick) {
      case Tick.none:
        return const SizedBox.shrink();
      case Tick.pending:
        return Icon(Icons.schedule_rounded, size: size - 3, color: c);
      case Tick.failed:
        return Icon(Icons.error_outline_rounded, size: size - 1, color: vc.danger);
      case Tick.sent:
        return Icon(Icons.done_rounded, size: size, color: c);
      case Tick.delivered:
        return Icon(Icons.done_all_rounded, size: size, color: c);
      case Tick.read:
        return Icon(Icons.done_all_rounded, size: size, color: vc.read);
    }
  }
}

void toast(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
