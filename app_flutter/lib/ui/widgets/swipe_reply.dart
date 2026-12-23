import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// WhatsApp-style "swipe right to reply": the bubble follows the finger to
/// the right (with resistance), a reply icon fades in behind it, the phone
/// ticks once when the swipe passes [threshold], and releasing past it calls
/// [onReply]. Vertical scrolling of the chat is not affected.
class SwipeToReply extends StatefulWidget {
  const SwipeToReply({super.key, required this.child, required this.onReply, this.enabled = true, this.threshold = 64});

  final Widget child;
  final VoidCallback onReply;
  final bool enabled;
  final double threshold;

  /// Visible offset for a finger travel of [dx] (no left swipe, damped after
  /// the threshold, never more than 1.4 × threshold). Pure, for tests.
  static double offsetFor(double dx, double threshold) {
    if (dx <= 0) return 0;
    if (dx <= threshold) return dx;
    final extra = dx - threshold;
    final damped = threshold + extra * 0.35;
    final max = threshold * 1.4;
    return damped > max ? max : damped;
  }

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply> with SingleTickerProviderStateMixin {
  double _drag = 0;
  bool _armed = false;
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 180))
    ..addListener(() => setState(() => _drag = _from * (1 - Curves.easeOut.transform(_back.value))));
  double _from = 0;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _update(DragUpdateDetails d) {
    // A right swipe in an RTL layout is still "towards the middle" on the
    // start side; keep it simple and use the physical right swipe like WhatsApp.
    _back.stop();
    setState(() => _drag = (_drag + d.delta.dx).clamp(0, widget.threshold * 4));
    final over = _drag >= widget.threshold;
    if (over && !_armed) HapticFeedback.lightImpact();
    _armed = over;
  }

  void _end([DragEndDetails? _]) {
    if (_armed) widget.onReply();
    _armed = false;
    _from = SwipeToReply.offsetFor(_drag, widget.threshold);
    _drag = _from;
    _back.forward(from: 0).whenComplete(() => _drag = 0);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final shown = _back.isAnimating ? _drag : SwipeToReply.offsetFor(_drag, widget.threshold);
    final p = (shown / widget.threshold).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: _end,
      onHorizontalDragCancel: _end,
      child: Stack(clipBehavior: Clip.none, alignment: Alignment.centerLeft, children: [
        if (shown > 4)
          Positioned(
            left: 8,
            child: Opacity(
              opacity: p,
              child: Transform.scale(
                scale: 0.6 + 0.4 * p,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, shape: BoxShape.circle),
                  child: Icon(Icons.reply_rounded, size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
            ),
          ),
        Transform.translate(offset: Offset(shown, 0), child: widget.child),
      ]),
    );
  }
}
