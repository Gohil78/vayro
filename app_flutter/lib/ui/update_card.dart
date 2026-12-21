import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/update_checker.dart';
import '../i18n/i18n.dart';
import 'theme.dart';
import 'widgets/common.dart';

/// Small banner at the top of the You tab: "Update available — v1.0.6".
/// Tapping it shows what's new with the Update button.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final u = context.watch<UpdateChecker>();
    if (!u.hasUpdate) return const SizedBox.shrink();
    final vc = context.vc;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Material(
        color: vc.read.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => showUpdateSheet(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
            child: Row(children: [
              Icon(Icons.system_update_rounded, color: vc.read),
              const SizedBox(width: 10),
              Expanded(
                child: Text(t('Update available — v{v}', {'v': u.available!.version}),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              ),
              _UpdateButton(u: u, compact: true),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Card at the bottom of the You tab: the update with its "What's new" notes,
/// or the installed version with "Check for updates".
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context) {
    final u = context.watch<UpdateChecker>();
    final vc = context.vc;
    final card = Theme.of(context).colorScheme.surfaceContainerHigh;
    if (!u.hasUpdate) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(
            child: Text(u.installed == null ? 'Vayro' : 'Vayro ${t('Version {v}', {'v': u.installed})}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: vc.muted, fontSize: 12)),
          ),
          TextButton(
            onPressed: u.state == UpdateState.checking ? null : () => checkForUpdates(context),
            child: Text(u.state == UpdateState.checking ? t('Checking…') : t('Check for updates'), style: const TextStyle(fontSize: 12)),
          ),
        ]),
      );
    }
    final a = u.available!;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.system_update_rounded, color: vc.read),
          const SizedBox(width: 10),
          Expanded(child: Text(t('Update available — v{v}', {'v': a.version}), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
        ]),
        if (u.installed != null)
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 34),
            child: Text(t('You have v{v}', {'v': u.installed}), style: TextStyle(color: vc.muted, fontSize: 12)),
          ),
        if (a.notes.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(t('What’s new'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(a.notes, maxLines: 12, overflow: TextOverflow.ellipsis, style: TextStyle(color: vc.muted, fontSize: 13, height: 1.35)),
        ],
        const SizedBox(height: 10),
        Align(alignment: Alignment.centerRight, child: _UpdateButton(u: u)),
      ]),
    );
  }
}

class _UpdateButton extends StatelessWidget {
  const _UpdateButton({required this.u, this.compact = false});
  final UpdateChecker u;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (u.state == UpdateState.downloading) {
      final p = u.progress;
      return Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5, value: p != null && p > 0 ? p : null)),
        const SizedBox(width: 8),
        Text(p == null ? t('Downloading…') : '${(p * 100).round()}%', style: const TextStyle(fontSize: 13)),
      ]);
    }
    return FilledButton(
      // The theme's buttons are full width; this one sits in a row.
      style: FilledButton.styleFrom(
        minimumSize: Size(compact ? 64 : 120, compact ? 36 : 42),
        visualDensity: compact ? VisualDensity.compact : null,
        padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 22),
      ),
      onPressed: () => startUpdate(context),
      child: Text(t('Update')),
    );
  }
}

/// Download the APK and open Android's installer (browser download as a fallback).
Future<void> startUpdate(BuildContext context) async {
  final u = UpdateChecker.instance;
  toast(context, t('Android will ask to install the update. Allow it, then open Vayro again.'));
  await u.download();
  if (u.state == UpdateState.failed && context.mounted) toast(context, t('Download failed. Opening the download in your browser.'));
}

/// "Check for updates" (always asks GitHub, tells the result).
Future<void> checkForUpdates(BuildContext context) async {
  final u = UpdateChecker.instance;
  final reached = await u.check(force: true);
  if (!context.mounted) return;
  if (u.hasUpdate) {
    await showUpdateSheet(context);
  } else {
    toast(context, reached ? t('You’re up to date') : t('Could not check for updates. Try again later.'));
  }
}

Future<void> showUpdateSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => ChangeNotifierProvider.value(
        value: UpdateChecker.instance,
        child: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.only(bottom: 12), child: const UpdateCard())),
      ),
    );
