import 'package:material_ui/material_ui.dart';

import '../../data/avatar_cache.dart';
import '../../data/models.dart';
import '../../i18n/i18n.dart';
import '../theme.dart';
import 'soft.dart';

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
    // Soft design: hsl(hue 60% 52%) with a white bold letter, both themes.
    final bg = HSLColor.fromAHSL(1, hueOf(id ?? name).toDouble(), .6, .52).toColor();
    final letters = name.replaceAll('@', '').trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).take(2).map((s) => s.characters.first.toUpperCase()).join();
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: group
          ? Icon(Icons.groups_rounded, color: Colors.white, size: size * .5)
          : Text(letters.isEmpty ? '?' : letters, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * .38)),
    );
    if (url == null) return fallback;
    // Saved on the phone (works offline), else from the network (and saved).
    final file = AvatarCache.fileFor(url!);
    return ClipOval(
      child: file != null
          ? Image.file(file, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, _, _) => Image.network(url!, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback))
          : Image.network(url!, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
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

/// Yes/no dialog (confirmDialog on the web). Resolves true on OK.
Future<bool> confirm(BuildContext context, {required String title, String? text, required String ok, bool danger = false, String? cancel}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: text == null ? null : Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(cancel ?? t('Cancel'))),
        TextButton(
          onPressed: () => Navigator.pop(c, true),
          child: Text(ok, style: danger ? TextStyle(color: c.vc.danger, fontWeight: FontWeight.w600) : null),
        ),
      ],
    ),
  );
  return r == true;
}

/// One row of an action sheet.
class SheetAction<T> {
  const SheetAction(this.value, this.icon, this.label, {this.danger = false});
  final T value;
  final IconData icon;
  final String label;
  final bool danger;
}

/// Bottom action sheet with an optional header; resolves the picked value.
/// Soft design: a raised card floating 12 px above the bottom (CSS `.sheet`).
Future<T?> actionSheet<T>(BuildContext context, List<SheetAction<T>> items, {String? header, Widget? top}) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: false,
      elevation: 0,
      barrierColor: Colors.black.withValues(alpha: .3),
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .75),
            child: SoftBox(
              radius: 26,
              padding: const EdgeInsets.all(10),
              child: Material(
                type: MaterialType.transparency,
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (header != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                        child: Text(header, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: c.vc.text)),
                      ),
                    ?top,
                    for (final it in items)
                      InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => Navigator.pop(c, it.value),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                          child: Row(children: [
                            Icon(it.icon, size: 21, color: it.danger ? c.vc.danger : c.vc.text),
                            const SizedBox(width: 14),
                            Expanded(child: Text(it.label, style: TextStyle(fontSize: 15.5, color: it.danger ? c.vc.danger : c.vc.text))),
                          ]),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
