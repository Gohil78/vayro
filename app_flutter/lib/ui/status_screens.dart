// Status in the Updates tab (like WhatsApp): My status, Recent / Viewed
// updates with rings, a full-screen viewer (tap left / right, hold to pause),
// "Seen by" for my own statuses, text statuses with a colour, photo / video.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';

import '../data/media_prep.dart';
import '../data/status_store.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import '../util/format.dart';
import 'theme.dart';
import 'widgets/common.dart';

Color colorOfHex(String hex) {
  final h = hex.replaceAll('#', '');
  final v = int.tryParse(h.length == 6 ? 'FF$h' : h, radix: 16);
  return Color(v ?? 0xFF128C7E);
}

/// Ring around an avatar: one arc per status, green = not seen, grey = seen.
class StatusRing extends StatelessWidget {
  const StatusRing({super.key, required this.seen, required this.child, this.size = 52});
  final List<bool> seen;
  final Widget child;
  final double size;
  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _RingPainter(seen, context.vc.muted.withValues(alpha: .5)),
        child: Padding(padding: const EdgeInsets.all(4), child: SizedBox(width: size - 8, height: size - 8, child: child)),
      );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.seen, this.seenColor);
  final List<bool> seen;
  final Color seenColor;
  @override
  void paint(Canvas canvas, Size size) {
    if (seen.isEmpty) return;
    final n = seen.length;
    final gap = n > 1 ? .12 : 0.0;
    final sweep = (2 * math.pi - gap * n) / n;
    final rect = Offset.zero & size;
    for (var i = 0; i < n; i++) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..color = seen[i] ? seenColor : const Color(0xFF25D366);
      canvas.drawArc(rect.deflate(1.2), -math.pi / 2 + i * (sweep + gap) + gap / 2, sweep, false, p);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.seen.join() != seen.join() || old.seenColor != seenColor;
}

/// The "Status" part of the Updates tab.
class StatusSection extends StatefulWidget {
  const StatusSection({super.key});
  @override
  State<StatusSection> createState() => _StatusSectionState();
}

class _StatusSectionState extends State<StatusSection> {
  @override
  void initState() {
    super.initState();
    context.read<VayroApp>().status.load();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<VayroApp>();
    return ListenableBuilder(
      listenable: app.status,
      builder: (context, _) {
        final st = app.status;
        final vc = context.vc;
        if (!st.available) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(t('Status will appear here after the next server update.'), style: TextStyle(color: vc.muted, fontSize: 13)),
          );
        }
        final p = app.profile;
        final mine = st.mine;
        final groups = st.groups;
        final recent = groups.where((g) => !g.allSeen).toList();
        final viewed = groups.where((g) => g.allSeen).toList();
        Widget row(StatusGroup g) => ListTile(
              leading: StatusRing(seen: [for (final s in g.items) s.seen], child: Avatar(name: app.nameOf(g.userId), url: app.avatarUrl(app.profiles[g.userId]), id: g.userId, size: 44)),
              title: Text(app.nameOf(g.userId), style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(fmtListTime(g.latest), style: TextStyle(color: vc.muted, fontSize: 13)),
              onTap: () => openStatusViewer(context, g.items, start: g.startIndex),
            );
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 4), child: Text(t('Status'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 20))),
          ListTile(
            leading: Stack(clipBehavior: Clip.none, children: [
              mine.isEmpty
                  ? Padding(padding: const EdgeInsets.all(4), child: Avatar(name: p?.name ?? '', url: app.avatarUrl(p), id: p?.id, size: 44))
                  : StatusRing(seen: [for (final _ in mine) true], child: Avatar(name: p?.name ?? '', url: app.avatarUrl(p), id: p?.id, size: 44)),
              if (mine.isEmpty)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(color: const Color(0xFF25D366), shape: BoxShape.circle, border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2)),
                    child: const Icon(Icons.add_rounded, size: 14, color: Colors.white),
                  ),
                ),
            ]),
            title: Text(t('My status'), style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(mine.isEmpty ? t('Tap to add status update') : fmtListTime(mine.last.createdAt), style: TextStyle(color: vc.muted, fontSize: 13)),
            onTap: () => mine.isEmpty ? addStatus(context) : openStatusViewer(context, mine, start: 0),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: t('Photo or video'), icon: const Icon(Icons.photo_camera_outlined), onPressed: () => addStatus(context, kind: 'media')),
              IconButton(tooltip: t('Text'), icon: const Icon(Icons.edit_outlined), onPressed: () => addStatus(context, kind: 'text')),
            ]),
          ),
          if (recent.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 2), child: Text(t('Recent updates'), style: TextStyle(color: vc.muted, fontWeight: FontWeight.w600, fontSize: 13))),
          for (final g in recent) row(g),
          if (viewed.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 2), child: Text(t('Viewed updates'), style: TextStyle(color: vc.muted, fontWeight: FontWeight.w600, fontSize: 13))),
          for (final g in viewed) row(g),
          if (groups.isEmpty && st.loaded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(t('Status updates from your contacts show here for 24 hours.'), style: TextStyle(color: vc.muted, fontSize: 13)),
            ),
        ]);
      },
    );
  }
}

/// New status: text (with a colour) or a photo / video.
Future<void> addStatus(BuildContext context, {String? kind}) async {
  final k = kind ??
      await actionSheet<String>(context, [
        SheetAction('text', Icons.edit_outlined, t('Text')),
        SheetAction('media', Icons.photo_library_outlined, t('Photo or video')),
        SheetAction('camera', Icons.photo_camera_outlined, t('Camera')),
      ]);
  if (k == null || !context.mounted) return;
  if (k == 'text') {
    await Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const TextStatusScreen()));
    return;
  }
  final picker = ImagePicker();
  XFile? x;
  try {
    x = k == 'camera' ? await picker.pickImage(source: ImageSource.camera, maxWidth: 1600, maxHeight: 1600, imageQuality: 82) : await picker.pickMedia(maxWidth: 1600, maxHeight: 1600, imageQuality: 82);
  } catch (e) {
    if (context.mounted) toast(context, '${t('Could not open the file')}: $e');
    return;
  }
  if (x == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => MediaStatusScreen(file: x!)));
}

class TextStatusScreen extends StatefulWidget {
  const TextStatusScreen({super.key});
  @override
  State<TextStatusScreen> createState() => _TextStatusScreenState();
}

class _TextStatusScreenState extends State<TextStatusScreen> {
  final _c = TextEditingController();
  int _color = 0;
  bool _busy = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    if (_c.text.trim().isEmpty || _busy) return;
    setState(() => _busy = true);
    final err = await context.read<VayroApp>().status.postText(_c.text, statusColors[_color]);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      toast(context, err);
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bg = colorOfHex(statusColors[_color]);
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        actions: [
          IconButton(tooltip: t('Colour'), icon: const Icon(Icons.palette_outlined), onPressed: () => setState(() => _color = (_color + 1) % statusColors.length)),
        ],
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: TextField(
            controller: _c,
            autofocus: true,
            maxLines: null,
            maxLength: 700,
            textAlign: TextAlign.center,
            cursorColor: Colors.white,
            style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w600),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              border: InputBorder.none,
              counterText: '',
              hintText: t('Type a status'),
              hintStyle: const TextStyle(color: Colors.white70, fontSize: 30),
            ),
          ),
        ),
      ),
      floatingActionButton: _c.text.trim().isEmpty
          ? null
          : FloatingActionButton(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.white,
              onPressed: _post,
              child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.send_rounded),
            ),
    );
  }
}

class MediaStatusScreen extends StatefulWidget {
  const MediaStatusScreen({super.key, required this.file});
  final XFile file;
  @override
  State<MediaStatusScreen> createState() => _MediaStatusScreenState();
}

class _MediaStatusScreenState extends State<MediaStatusScreen> {
  final _caption = TextEditingController();
  double? _progress;

  bool get _video => mimeOf(widget.file.name).startsWith('video/');

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    if (_progress != null) return;
    setState(() => _progress = 0);
    final app = context.read<VayroApp>();
    String? err;
    try {
      final bytes = await widget.file.readAsBytes();
      if (bytes.length > 50 * 1024 * 1024) {
        err = t('Status files can be up to 50 MB');
      } else if (_video) {
        err = await app.status.postMedia('video', bytes, {'mime': mimeOf(widget.file.name)}, caption: _caption.text.trim(), onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        });
      } else {
        final p = await prepareImage(bytes, mimeOf(widget.file.name));
        err = await app.status.postMedia('image', p.bytes, {'mime': p.mime, if (p.w > 0) 'w': p.w, if (p.h > 0) 'h': p.h, if (p.th != null) 'th': p.th}, caption: _caption.text.trim(), onProgress: (v) {
          if (mounted) setState(() => _progress = v);
        });
      }
    } catch (e) {
      err = '$e';
    }
    if (!mounted) return;
    setState(() => _progress = null);
    if (err != null) {
      toast(context, err);
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, bottom: _progress == null ? null : PreferredSize(preferredSize: const Size.fromHeight(3), child: LinearProgressIndicator(value: _progress! > 0 ? _progress : null, minHeight: 3))),
        body: Column(children: [
          Expanded(
            child: Center(
              child: _video
                  ? Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.movie_outlined, color: Colors.white, size: 72),
                      const SizedBox(height: 8),
                      Text(widget.file.name, style: const TextStyle(color: Colors.white70)),
                    ])
                  : Image.file(File(widget.file.path), fit: BoxFit.contain),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _caption,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: t('Add a caption…'),
                      hintStyle: const TextStyle(color: Colors.white60),
                      filled: true,
                      fillColor: const Color(0xFF1C1C1E),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FloatingActionButton.small(backgroundColor: const Color(0xFF25D366), foregroundColor: Colors.white, onPressed: _post, child: const Icon(Icons.send_rounded)),
              ]),
            ),
          ),
        ]),
      );
}

Future<void> openStatusViewer(BuildContext context, List<StatusItem> items, {int start = 0}) =>
    Navigator.of(context).push(PageRouteBuilder<void>(
      opaque: true,
      pageBuilder: (_, _, _) => StatusViewer(items: items, start: start),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));

/// Full-screen viewer: bars at the top, 6 s per photo / text, tap right =
/// next, tap left = previous, hold = pause. Own statuses: Seen by + Delete.
class StatusViewer extends StatefulWidget {
  const StatusViewer({super.key, required this.items, this.start = 0});
  final List<StatusItem> items;
  final int start;
  @override
  State<StatusViewer> createState() => _StatusViewerState();
}

class _StatusViewerState extends State<StatusViewer> with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(seconds: 6));
  late int _i = widget.start.clamp(0, math.max(0, widget.items.length - 1));
  String? _file;
  double? _dl;
  String? _err;

  StatusItem get _s => widget.items[_i];

  @override
  void initState() {
    super.initState();
    _anim.addStatusListener((st) {
      if (st == AnimationStatus.completed) _next();
    });
    _show();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  Future<void> _show() async {
    final app = context.read<VayroApp>();
    final s = _s;
    _file = null;
    _err = null;
    _anim.stop();
    _anim.value = 0;
    unawaited(app.status.markSeen(s));
    if (s.err == null && s.kind != 'text') {
      setState(() => _dl = 0);
      try {
        final f = await app.status.fileOf(s, (p) {
          if (mounted && s == _s) setState(() => _dl = p);
        });
        if (!mounted || s != _s) return;
        _file = f;
      } catch (e) {
        _err = t('This status is no longer available');
      }
      if (!mounted || s != _s) return;
      setState(() => _dl = null);
    } else {
      setState(() {});
    }
    if (s.kind != 'video') _anim.forward();
  }

  void _next() {
    if (_i < widget.items.length - 1) {
      setState(() => _i++);
      _show();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _prev() {
    if (_i > 0) {
      setState(() => _i--);
      _show();
    } else {
      _anim.value = 0;
      _anim.forward();
    }
  }

  Future<void> _seenBy() async {
    final app = context.read<VayroApp>();
    _anim.stop();
    final views = _s.views.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    await showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(t('Viewed by {n}', {'n': views.length}), style: const TextStyle(fontWeight: FontWeight.w600))),
          if (views.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(t('No views yet'), style: TextStyle(color: context.vc.muted))),
          for (final v in views)
            ListTile(
              leading: Avatar(name: app.nameOf(v.key), url: app.avatarUrl(app.profiles[v.key]), id: v.key, size: 40),
              title: Text(app.nameOf(v.key)),
              subtitle: Text('${fmtDay(v.value)}, ${fmtTime(v.value)}'),
            ),
        ]),
      ),
    );
    if (mounted && _s.kind != 'video') _anim.forward();
  }

  Future<void> _delete() async {
    _anim.stop();
    final ok = await confirm(context, title: t('Delete this status update?'), text: t('It will be deleted for everyone who received it.'), ok: t('Delete'), danger: true);
    if (!ok || !mounted) {
      if (mounted) _anim.forward();
      return;
    }
    final err = await context.read<VayroApp>().status.delete(_s);
    if (!mounted) return;
    if (err != null) toast(context, err);
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<VayroApp>();
    final s = _s;
    final mine = s.userId == app.uid;
    Widget body;
    if (s.err != null) {
      body = Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.lock_outline_rounded, color: Colors.white70, size: 48),
        const SizedBox(height: 8),
        Text(t('This status can’t be opened on this device.'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
      ]);
    } else if (s.kind == 'text') {
      body = Padding(
        padding: const EdgeInsets.all(28),
        child: Text(s.text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w600)),
      );
    } else if (_err != null) {
      body = Text(_err!, style: const TextStyle(color: Colors.white70));
    } else if (_file == null) {
      body = SizedBox(width: 48, height: 48, child: CircularProgressIndicator(value: (_dl ?? 0) > 0 ? _dl : null, color: Colors.white));
    } else if (s.kind == 'video') {
      body = IconButton(
        iconSize: 84,
        color: Colors.white,
        icon: const Icon(Icons.play_circle_fill_rounded),
        onPressed: () => OpenFilex.open(_file!),
      );
    } else {
      body = Image.file(File(_file!), fit: BoxFit.contain);
    }
    final caption = s.kind != 'text' ? s.text : '';
    return Scaffold(
      backgroundColor: s.kind == 'text' && s.err == null ? colorOfHex(s.bg) : Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => d.globalPosition.dx < MediaQuery.sizeOf(context).width / 3 ? _prev() : _next(),
        onLongPressStart: (_) => _anim.stop(),
        onLongPressEnd: (_) {
          if (s.kind != 'video') _anim.forward();
        },
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 300) Navigator.of(context).maybePop();
        },
        child: SafeArea(
          child: Stack(children: [
            Positioned.fill(child: Center(child: body)),
            Positioned(
              left: 8,
              right: 8,
              top: 6,
              child: AnimatedBuilder(
                animation: _anim,
                builder: (_, _) => Row(children: [
                  for (var k = 0; k < widget.items.length; k++)
                    Expanded(
                      child: Container(
                        height: 2.6,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        child: LinearProgressIndicator(
                          value: k < _i ? 1 : (k == _i ? (s.kind == 'video' && _file != null ? 1 : _anim.value) : 0),
                          backgroundColor: Colors.white30,
                          color: Colors.white,
                          minHeight: 2.6,
                        ),
                      ),
                    ),
                ]),
              ),
            ),
            Positioned(
              left: 4,
              right: 4,
              top: 14,
              child: Row(children: [
                IconButton(color: Colors.white, icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.of(context).maybePop()),
                Avatar(name: app.nameOf(s.userId), url: app.avatarUrl(app.profiles[s.userId]), id: s.userId, size: 36),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(mine ? t('My status') : app.nameOf(s.userId), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    Text(fmtListTime(s.createdAt), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  ]),
                ),
                if (mine) IconButton(color: Colors.white, tooltip: t('Delete'), icon: const Icon(Icons.delete_outline_rounded), onPressed: _delete),
              ]),
            ),
            if (caption.isNotEmpty)
              Positioned(
                left: 16,
                right: 16,
                bottom: mine ? 70 : 24,
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                  child: Text(caption, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
                ),
              ),
            if (mine)
              Positioned(
                left: 0,
                right: 0,
                bottom: 10,
                child: Center(
                  child: TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    onPressed: _seenBy,
                    icon: const Icon(Icons.remove_red_eye_outlined),
                    label: Text(t('Seen by {n}', {'n': s.views.length})),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// A contact's photo with the WhatsApp status ring (green = not seen yet,
/// grey = seen) while they have a status I can see; else just the photo.
/// The whole thing stays [size] wide, the photo shrinks inside the ring.
class RingAvatar extends StatelessWidget {
  const RingAvatar({super.key, required this.userId, required this.name, this.url, this.size = 48});
  final String? userId;
  final String name;
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final app = context.read<VayroApp>();
    return ListenableBuilder(
      listenable: app.status,
      builder: (context, _) {
        final ring = ringOf(app.status.of(userId));
        if (ring.isEmpty) return Avatar(name: name, url: url, id: userId, size: size);
        return SizedBox(
          width: size,
          height: size,
          child: StatusRing(seen: ring, size: size, child: Avatar(name: name, url: url, id: userId, size: size - 8)),
        );
      },
    );
  }
}

/// Tap on a contact's photo (chat header, chat list): open their status when
/// they have one I can see, like WhatsApp; otherwise do [orElse].
Future<void> tapAvatar(BuildContext context, String? userId, Future<void> Function() orElse) async {
  final g = context.read<VayroApp>().status.of(userId);
  if (g == null) return orElse();
  await openStatusViewer(context, g.items, start: g.startIndex);
}
