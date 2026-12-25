// Full-screen call UI, drawn above every route (MaterialApp.builder), like
// the website's .call-screen: black background with a soft glow, the
// contact's photo with rings, name, "End-to-end encrypted", status / timer,
// round glass buttons; red to hang up, green to accept. Video calls show the
// other person full screen and your camera in a small corner tile.

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import '../ui/theme.dart';
import '../ui/widgets/common.dart';
import '../ui/widgets/soft.dart';
import 'call_manager.dart';

const _red = Color(0xFFFF453A);

/// Start a voice or video call from a button (chat header, profile, Calls tab).
Future<void> startCall(BuildContext context, String peerId, {required bool video}) async {
  HapticFeedback.selectionClick();
  final err = await context.read<CallManager>().start(peerId, video: video);
  if (err != null && context.mounted) toast(context, err);
}
const _green = Color(0xFF30D158);

class CallOverlay extends StatelessWidget {
  const CallOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final cm = context.watch<CallManager>();
    final c = cm.call;
    final ended = cm.ended;
    if (c == null && ended == null) return const SizedBox.shrink();
    // Voice calls and the "call ended" screen use the soft design (page
    // colour, pressed-in photo, raised round buttons); video stays dark.
    final soft = c == null || !c.video;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: !soft || dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Material(
        color: soft ? context.vc.bg : Colors.black,
        child: c != null ? _Live(cm: cm, c: c) : _Ended(cm: cm, e: ended!),
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow();
  @override
  Widget build(BuildContext context) => const Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(center: Alignment(0, -.45), radius: .9, colors: [Color(0x30FFFFFF), Color(0x00000000)]),
            ),
          ),
        ),
      );
}

class _Header extends StatelessWidget {
  const _Header({required this.name, required this.url, required this.id, required this.status, this.small = false, this.soft = false});
  final bool soft;
  final String name;
  final String? url;
  final String id;
  final String status;
  final bool small;
  @override
  Widget build(BuildContext context) {
    const dim = [Shadow(color: Color(0x99000000), blurRadius: 6)];
    final shadow = soft ? const <Shadow>[] : dim;
    final vc = context.vc;
    final ink = soft ? vc.text : Colors.white;
    final sub = soft ? vc.muted : const Color(0xCCFFFFFF);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (!small && soft)
        SoftBox(inset: true, circle: true, padding: const EdgeInsets.all(16), child: Avatar(name: name, url: url, id: id, size: 112))
      else if (!small)
        Container(
          padding: const EdgeInsets.all(22),
          decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x0AFFFFFF)),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x14FFFFFF)),
            child: Avatar(name: name, url: url, id: id, size: 112),
          ),
        ),
      SizedBox(height: small ? 0 : 14),
      Text(name, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 26, fontWeight: FontWeight.w700, shadows: shadow)),
      const SizedBox(height: 6),
      Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.lock_rounded, size: 14, color: sub),
        const SizedBox(width: 4),
        Text(t('End-to-end encrypted'), style: TextStyle(color: sub, fontSize: 13, shadows: shadow)),
      ]),
      const SizedBox(height: 8),
      Text(status, style: TextStyle(color: soft ? vc.muted : const Color(0xE6FFFFFF), fontSize: 15, fontFeatures: const [FontFeature.tabularFigures()], shadows: shadow)),
    ]);
  }
}

/// Round call button (website .call-btn).
class _Btn extends StatelessWidget {
  const _Btn({required this.icon, required this.label, required this.onTap, this.bg = const Color(0x29FFFFFF), this.fg = Colors.white, this.size = 62, this.showLabel = true, this.soft = false, this.on = false, this.fill});
  final bool soft;

  /// Soft: a switched-on toggle is drawn pressed in.
  final bool on;

  /// Soft: solid colour (end / decline / accept).
  final Color? fill;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color bg;
  final Color fg;
  final double size;
  final bool showLabel;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (soft)
            SoftPressable(
              circle: true,
              inset: on,
              onTap: onTap,
              child: Container(
                width: size,
                height: size,
                decoration: fill == null ? null : BoxDecoration(color: fill, shape: BoxShape.circle),
                child: Icon(icon, color: fill != null ? Colors.white : (on ? context.vc.accent : context.vc.text), size: size * .42),
              ),
            )
          else
            GestureDetector(
              onTap: onTap,
              child: Container(width: size, height: size, decoration: BoxDecoration(color: bg, shape: BoxShape.circle), child: Icon(icon, color: fg, size: size * .44)),
            ),
          if (showLabel) ...[
            const SizedBox(height: 8),
            Text(label, style: TextStyle(color: soft ? context.vc.text : Colors.white, fontSize: 13)),
          ],
        ]),
      );
}

class _Live extends StatelessWidget {
  const _Live({required this.cm, required this.c});
  final CallManager cm;
  final ActiveCall c;

  @override
  Widget build(BuildContext context) {
    final app = context.read<VayroApp>();
    final name = c.peer?.name ?? app.nameOf(c.peerId);
    final url = app.avatarUrl(c.peer);
    final pad = MediaQuery.paddingOf(context);
    final showRemote = c.video && c.remote != null && c.phase == CallPhase.connected;
    final ringing = c.phase == CallPhase.ringing;
    final soft = !c.video;
    final accent = context.vc.accent;
    return Stack(fit: StackFit.expand, children: [
      const _Glow(),
      if (showRemote) RTCVideoView(cm.remoteRenderer, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
      // Before the other side connects, a video call shows your own camera full screen.
      if (c.video && !showRemote && c.local != null && !c.cameraOff)
        if (!soft) Opacity(opacity: .55, child: RTCVideoView(cm.localRenderer, mirror: c.frontCamera, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)),
      Positioned(
        left: 24,
        right: 24,
        top: pad.top + (showRemote ? 16 : MediaQuery.sizeOf(context).height * .1),
        child: _Header(name: name, url: url, id: c.peerId, status: c.status, small: showRemote, soft: soft),
      ),
      if (showRemote && c.local != null)
        Positioned(
          right: 16,
          bottom: pad.bottom + 140,
          width: 110,
          height: 160,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: c.cameraOff
                ? Container(color: const Color(0xFF1C1C1E), child: const Icon(Icons.videocam_off_rounded, color: Colors.white54))
                : RTCVideoView(cm.localRenderer, mirror: c.frontCamera, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
          ),
        ),
      Positioned(
        left: 0,
        right: 0,
        bottom: pad.bottom + 34,
        child: ringing
            ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                _Btn(icon: Icons.call_end_rounded, label: t('Decline'), bg: _red, size: 70, soft: soft, fill: soft ? accent : null, onTap: cm.decline),
                const SizedBox(width: 90),
                _Btn(icon: c.video ? Icons.videocam_rounded : Icons.call_rounded, label: t('Accept'), bg: _green, size: 70, soft: soft, fill: soft ? _green : null, onTap: cm.accept),
              ])
            : Wrap(alignment: WrapAlignment.center, spacing: 14, runSpacing: 14, children: [
                _Btn(
                  icon: c.muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                  label: t('Mute'),
                  showLabel: false,
                  soft: soft,
                  on: c.muted,
                  bg: c.muted ? const Color(0xFFF5F3EE) : const Color(0x29FFFFFF),
                  fg: c.muted ? Colors.black : Colors.white,
                  onTap: cm.toggleMute,
                ),
                if (c.video)
                  _Btn(
                    icon: c.cameraOff ? Icons.videocam_off_rounded : Icons.videocam_rounded,
                    label: t('Camera on/off'),
                    showLabel: false,
                    bg: c.cameraOff ? const Color(0xFFF5F3EE) : const Color(0x29FFFFFF),
                    fg: c.cameraOff ? Colors.black : Colors.white,
                    onTap: cm.toggleCamera,
                  ),
                if (c.video) _Btn(icon: Icons.cameraswitch_rounded, label: t('Switch camera'), showLabel: false, onTap: cm.switchCamera),
                _Btn(
                  icon: c.speaker ? Icons.volume_up_rounded : Icons.volume_down_rounded,
                  label: t('Speaker'),
                  showLabel: false,
                  soft: soft,
                  on: c.speaker,
                  bg: c.speaker ? const Color(0xFFF5F3EE) : const Color(0x29FFFFFF),
                  fg: c.speaker ? Colors.black : Colors.white,
                  onTap: cm.toggleSpeaker,
                ),
                _Btn(icon: Icons.call_end_rounded, label: t('End call'), showLabel: false, bg: _red, soft: soft, fill: soft ? accent : null, onTap: cm.hangup),
              ]),
      ),
    ]);
  }
}

class _Ended extends StatelessWidget {
  const _Ended({required this.cm, required this.e});
  final CallManager cm;
  final EndedCall e;
  @override
  Widget build(BuildContext context) {
    final app = context.read<VayroApp>();
    final pad = MediaQuery.paddingOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: cm.dismissEnded,
      child: Stack(fit: StackFit.expand, children: [
        Positioned(
          left: 24,
          right: 24,
          top: pad.top + MediaQuery.sizeOf(context).height * .1,
          child: _Header(name: e.name, url: app.avatarUrl(e.peer), id: e.peer?.id ?? e.name, status: e.message, soft: true),
        ),
      ]),
    );
  }
}
