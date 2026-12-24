import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/update_checker.dart';
import '../data/vayro_app.dart';
import '../data/whats_new.dart';
import '../i18n/i18n.dart';
import 'theme.dart';

/// Bottom sheet with the installed version's "What's new" list.
class WhatsNewSheet extends StatelessWidget {
  const WhatsNewSheet({super.key, required this.entry});
  final WhatsNewEntry entry;

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final gu = I18n.lang.value == 'gu' && (entry.gu ?? '').isNotEmpty;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
            child: Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: vc.accent.withValues(alpha: .15), borderRadius: BorderRadius.circular(14)),
                child: Icon(Icons.auto_awesome_rounded, color: vc.accent),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t("What's new"), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                  Text('Vayro ${t('Version {v}', {'v': entry.version})}', style: TextStyle(color: vc.muted, fontSize: 13)),
                ]),
              ),
            ]),
          ),
          Flexible(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(24, 0, 24, 8), children: [
              if (gu)
                Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(entry.gu!, style: const TextStyle(fontSize: 15.5, height: 1.4, fontWeight: FontWeight.w500))),
              for (final it in entry.items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(padding: const EdgeInsets.only(top: 7), child: Container(width: 6, height: 6, decoration: BoxDecoration(color: vc.accent, shape: BoxShape.circle))),
                    const SizedBox(width: 12),
                    Expanded(child: Text(it, style: const TextStyle(fontSize: 15, height: 1.4))),
                  ]),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
            child: FilledButton(onPressed: () => Navigator.pop(context), child: Text(t('Got it'))),
          ),
        ]),
      ),
    );
  }
}

Future<void> showWhatsNew(BuildContext context, WhatsNewEntry entry) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => WhatsNewSheet(entry: entry),
    );

/// Once per version, after an update: called when Home opens.
Future<void> maybeShowWhatsNew(BuildContext context) async {
  final app = context.read<VayroApp>();
  final installed = UpdateChecker.instance.installed ?? await UpdateChecker.instance.installedVersion();
  final all = await WhatsNew.load();
  final entry = WhatsNew.entryFor(all, installed);
  final seen = await WhatsNew.lastSeen();
  if (!context.mounted) return;
  if (!WhatsNew.shouldShow(installed: installed, lastSeen: seen, signedIn: app.me != null, entry: entry)) return;
  await WhatsNew.markSeen(installed!);
  if (context.mounted) await showWhatsNew(context, entry!);
}

/// Help → What's new (any time).
Future<void> openWhatsNew(BuildContext context) async {
  final installed = UpdateChecker.instance.installed ?? await UpdateChecker.instance.installedVersion();
  final all = await WhatsNew.load();
  final entry = WhatsNew.entryFor(all, installed) ?? (all.isEmpty ? null : all.first);
  if (entry != null && context.mounted) await showWhatsNew(context, entry);
}
