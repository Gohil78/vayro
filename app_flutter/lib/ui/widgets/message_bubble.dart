import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config.dart';
import '../../data/media_store.dart';
import '../../data/models.dart';
import '../../data/p2p.dart';
import '../../data/p2p_protocol.dart';
import '../../data/vayro_app.dart';
import '../../i18n/i18n.dart';
import '../../util/format.dart';
import '../theme.dart';
import 'common.dart';
import 'voice.dart';

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.m,
    required this.mine,
    required this.groupStart,
    required this.showSender,
    required this.memberCount,
    required this.onLongPress,
    this.starred = false,
    this.onReactions,
    this.onQuoteTap,
    this.onFailedTap,
  });

  final ChatMessage m;
  final bool mine;
  final bool groupStart;
  final bool showSender;
  final int memberCount;
  final VoidCallback onLongPress;
  final bool starred;
  final VoidCallback? onReactions;

  /// Tap on the quoted reply: scroll to the original message.
  final VoidCallback? onQuoteTap;

  /// Tap on a message that failed to send (red ⓘ): Resend / Delete.
  final VoidCallback? onFailedTap;

  Tick get _tick {
    if (m.failed) return Tick.failed;
    if (m.pending) return Tick.pending;
    return tickFor(m.receipts.values, memberCount);
  }

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final bg = mine ? vc.me : vc.them;
    final fg = mine ? vc.meText : vc.themText;
    final muted = fg.withValues(alpha: .6);
    final p = m.payload ?? const {};
    final text = (p['t'] as String?) ?? '';
    final children = <Widget>[];
    final isDeleted = m.deleted || m.row['deleted_at'] != null;
    var jumbo = false;

    if (showSender) {
      final hue = hueOf(m.senderId).toDouble();
      final dark = Theme.of(context).brightness == Brightness.dark;
      children.add(Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Text(context.read<VayroApp>().nameOf(m.senderId), style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: HSLColor.fromAHSL(1, hue, .7, dark ? .72 : .36).toColor())),
      ));
    }

    // A deleted / undecryptable message: one italic line, time inline.
    (IconData, String)? notice;
    if (isDeleted) {
      notice = (Icons.block_rounded, mine ? t('You deleted this message') : t('This message was deleted'));
    } else if (m.err != null) {
      notice = (
        Icons.lock_rounded,
        m.err == 'otherdevice' || m.err == 'nokey' ? t('Sent before this device was set up — it can’t be decrypted here.') : t('This message could not be decrypted.'),
      );
    } else {
      if (p['fw'] == true) children.add(_italic(Icons.shortcut_rounded, t('Forwarded'), muted, size: 12));
      final rq = p['rq'];
      if (rq is Map) {
        children.add(GestureDetector(
          onTap: onQuoteTap,
          child: Container(
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          decoration: BoxDecoration(color: fg.withValues(alpha: .08), borderRadius: BorderRadius.circular(8), border: Border(left: BorderSide(color: fg.withValues(alpha: .5), width: 3))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${rq['s'] ?? ''}', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: fg)),
            Text('${rq['t'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: muted)),
          ]),
        )));
      }
      if (m.media != null) {
        children.add(m.kind == 'voice' && !m.isP2p ? VoicePlayer(m: m, fg: fg, muted: muted) : _MediaView(m: m, fg: fg, muted: muted));
      }
      if (text.isNotEmpty) {
        final t = text.trim();
        jumbo = t.runes.isNotEmpty && t.runes.length <= 3 && t.runes.every((r) => r >= 0x2190 && r != 0x3000);
      }
    }

    // A photo without caption: no padding, the time sits on the photo (WhatsApp).
    final mediaOnly = notice == null && m.kind == 'image' && !m.isP2p && m.media != null && text.isEmpty && p['rq'] == null && p['fw'] != true && !showSender;
    final metaFg = mediaOnly ? Colors.white : muted;
    final meta = Row(mainAxisSize: MainAxisSize.min, children: [
      if (starred && !m.deleted) Padding(padding: const EdgeInsets.only(right: 3), child: Icon(Icons.star_rounded, size: 12, color: metaFg)),
      if (m.row['edited_at'] != null && !m.deleted) Text('${t('edited')}  ', style: TextStyle(fontSize: 11, color: metaFg)),
      Text(fmtTime(m.createdAt), style: TextStyle(fontSize: 11, color: metaFg)),
      if (mine && m.row['deleted_at'] == null) ...[const SizedBox(width: 3), Ticks(_tick, color: metaFg, size: 15)],
    ]);
    final textStyle = TextStyle(color: fg, fontSize: 16, height: 1.3);
    if (notice != null) {
      final (icon, label) = notice;
      children.add(InlineMeta(
        meta: meta,
        child: (spacer) => Text.rich(TextSpan(style: TextStyle(fontStyle: FontStyle.italic, fontSize: 14, color: muted, height: 1.3), children: [
          WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(padding: const EdgeInsets.only(right: 4), child: Icon(icon, size: 15, color: muted))),
          TextSpan(text: label),
          spacer,
        ])),
      ));
    } else if (m.media == null && text.isNotEmpty && !jumbo) {
      // WhatsApp style: the bubble is only as wide as its text, and the time
      // sits on the last line when it fits there (else just below, on the right).
      // An invisible copy of the time ends the text, so the text keeps room
      // for it; the visible time is drawn over that room.
      children.add(InlineMeta(meta: meta, child: (spacer) => _Linkified(text: text, style: textStyle, trailing: spacer)));
    } else if (mediaOnly) {
      // children ends with the photo: lay the time over its bottom-right corner.
      final photo = children.removeLast();
      children.add(Stack(children: [
        photo,
        Positioned(
          right: 8,
          bottom: 10,
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(color: const Color(0x73000000), borderRadius: BorderRadius.circular(999)),
              child: meta,
            ),
          ),
        ),
      ]));
    } else {
      if (text.isNotEmpty) {
        children.add(Padding(
          padding: const EdgeInsets.only(top: 2),
          child: jumbo ? Text(text, style: TextStyle(color: fg, fontSize: 40, height: 1.3)) : _Linkified(text: text, style: textStyle),
        ));
      }
      children.add(Align(alignment: Alignment.centerRight, child: Padding(padding: const EdgeInsets.only(top: 4), child: meta)));
    }
    if (m.failed) {
      children.add(Padding(
        padding: mediaOnly ? const EdgeInsets.fromLTRB(6, 4, 6, 2) : EdgeInsets.zero,
        child: Text(t('Not sent. Tap to resend.'), style: TextStyle(fontSize: 12, color: vc.danger)),
      ));
    }

    final r = const Radius.circular(18);
    final tail = const Radius.circular(6);
    return Padding(
      padding: EdgeInsets.only(top: groupStart ? 6 : 1.5),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: _withReactions(context, GestureDetector(
          onLongPress: onLongPress,
          onTap: m.failed ? (onFailedTap ?? () => m.retry?.call()) : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: m.kind == 'image' && m.media != null && !m.isP2p && notice == null
                    ? imageBubbleSize(MediaQuery.sizeOf(context), 1, 1).width + (mediaOnly ? 6 : 20)
                    : MediaQuery.sizeOf(context).width * .8),
            child: Container(
              padding: mediaOnly ? const EdgeInsets.all(3) : const EdgeInsets.fromLTRB(10, 7, 10, 5),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.only(
                  topLeft: !mine && groupStart ? tail : r,
                  topRight: mine && groupStart ? tail : r,
                  bottomLeft: r,
                  bottomRight: r,
                ),
                border: mine ? null : Border.all(color: vc.stroke),
              ),
              child: m.media == null
                  // As wide as the widest line (text + time, quote, name), never wider.
                  ? IntrinsicWidth(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children))
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: children),
            ),
          ),
        )),
      ),
    );
  }

  Widget _withReactions(BuildContext context, Widget bubble) {
    if (m.reactions.isEmpty || m.deleted) return bubble;
    final counts = <String, int>{};
    for (final e in m.reactions.values) {
      counts[e] = (counts[e] ?? 0) + 1;
    }
    final vc = context.vc;
    final total = m.reactions.length;
    final chip = GestureDetector(
      onTap: onReactions,
      child: Container(
        margin: EdgeInsets.only(left: mine ? 0 : 10, right: mine ? 10 : 0),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2),
        ),
        child: Text('${counts.keys.take(3).join()}${total > 1 ? ' $total' : ''}', style: TextStyle(fontSize: 13, color: vc.muted)),
      ),
    );
    return Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      bubble,
      Transform.translate(offset: const Offset(0, -4), child: chip),
    ]);
  }

  Widget _italic(IconData icon, String text, Color c, {double size = 14}) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: size + 1, color: c),
          const SizedBox(width: 4),
          Flexible(child: Text(text, style: TextStyle(fontStyle: FontStyle.italic, fontSize: size, color: c))),
        ]),
      );
}

/// Photo / video / audio / document inside a bubble: downloads with progress,
/// decrypts, keeps the file on the phone, opens it.
class _MediaView extends StatefulWidget {
  const _MediaView({required this.m, required this.fg, required this.muted});
  final ChatMessage m;
  final Color fg;
  final Color muted;
  @override
  State<_MediaView> createState() => _MediaViewState();
}

class _MediaViewState extends State<_MediaView> {
  double? _progress;
  String? _error;

  ChatMessage get m => widget.m;
  Map get meta => m.media!;

  @override
  void initState() {
    super.initState();
    _checkLocal();
  }

  Future<void> _checkLocal() async {
    if (m.isP2p) return;
    m.localPath ??= await MediaStore.localPath(m.id);
    if (!mounted) return;
    setState(() {});
    final size = (meta['size'] as num?) ?? (m.row['media_size'] as num?) ?? 0;
    if (m.localPath == null && m.kind == 'image' && size <= VayroConfig.autoDownloadBytes && !m.pending) _download(open: false);
  }

  Future<void> _download({bool open = true}) async {
    if (_progress != null) return;
    setState(() {
      _progress = 0;
      _error = null;
    });
    try {
      final path = await context.read<VayroApp>().fetchMedia(m, (p) {
        if (mounted) setState(() => _progress = p);
      });
      m.localPath = path;
      if (open && m.kind != 'image') await OpenFilex.open(path);
    } on MediaExpired {
      _error = t('This media is no longer available');
    } catch (e) {
      _error = t('Download failed');
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (m.isP2p) return _p2p(context);
    if (m.kind == 'image') return _image(context);
    return _file(context);
  }

  Widget _image(BuildContext context) {
    final w = (meta['w'] as num?)?.toDouble() ?? 4;
    final h = (meta['h'] as num?)?.toDouble() ?? 3;
    Widget content;
    if (m.localPath != null) {
      content = GestureDetector(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _PhotoView(path: m.localPath!))),
        child: Image.file(File(m.localPath!), fit: BoxFit.cover, cacheWidth: 900, gaplessPlayback: true),
      );
    } else {
      final th = _thumb(meta['th']);
      content = Stack(fit: StackFit.expand, children: [
        if (th != null)
          ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6), child: Image.memory(th, fit: BoxFit.cover, gaplessPlayback: true))
        else
          Container(color: widget.fg.withValues(alpha: .08)),
        Center(child: _roundButton()),
      ]);
    }
    final box = imageBubbleSize(MediaQuery.sizeOf(context), w, h);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(width: box.width, height: box.height, child: content),
      ),
    );
  }

  Widget _roundButton() {
    final up = m.pending && m.progress != null;
    final p = up ? m.progress : _progress;
    return Container(
      width: 52,
      height: 52,
      decoration: const BoxDecoration(color: Color(0x88000000), shape: BoxShape.circle),
      child: p != null
          ? Padding(padding: const EdgeInsets.all(12), child: CircularProgressIndicator(value: p > 0 ? p : null, strokeWidth: 3, color: Colors.white))
          : IconButton(icon: Icon(_error != null ? Icons.refresh_rounded : Icons.download_rounded, color: Colors.white), onPressed: () => _download(open: false)),
    );
  }

  Widget _file(BuildContext context) {
    final name = (meta['name'] as String?) ?? (m.kind == 'voice' ? t('Voice message') : t('Document'));
    final size = (meta['size'] as num?) ?? (m.row['media_size'] as num?);
    final icon = switch (m.kind) {
      'video' => Icons.movie_outlined,
      'audio' => Icons.music_note_outlined,
      'voice' => Icons.mic_none_rounded,
      _ => Icons.insert_drive_file_outlined,
    };
    final up = m.pending && m.progress != null;
    final p = up ? m.progress : _progress;
    final sub = [
      if (m.kind == 'voice' || m.kind == 'audio' || m.kind == 'video') if (meta['dur'] is num) fmtDur(meta['dur'] as num),
      if (size != null) fmtSize(size),
      ?_error,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          if (m.localPath != null) {
            await OpenFilex.open(m.localPath!);
          } else if (!m.pending) {
            await _download();
          }
        },
        child: Container(
          width: 250,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: widget.fg.withValues(alpha: .07), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Icon(icon, color: widget.fg, size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m.kind == 'voice' ? t('Voice message') : name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: widget.fg, fontWeight: FontWeight.w500)),
                if (sub.isNotEmpty) Text(sub, style: TextStyle(color: widget.muted, fontSize: 12)),
                if (p != null) Padding(padding: const EdgeInsets.only(top: 6), child: LinearProgressIndicator(value: p > 0 ? p : null, minHeight: 3)),
              ]),
            ),
            const SizedBox(width: 6),
            Icon(m.localPath != null ? Icons.open_in_new_rounded : Icons.download_rounded, color: widget.muted, size: 20),
          ]),
        ),
      ),
    );
  }

  Widget _p2p(BuildContext context) => P2pFileView(m: m, fg: widget.fg, muted: widget.muted);

  static Uint8List? _thumb(Object? th) {
    if (th is! String || !th.startsWith('data:')) return null;
    final i = th.indexOf(',');
    if (i < 0) return null;
    try {
      return base64.decode(th.substring(i + 1));
    } catch (_) {
      return null;
    }
  }
}

/// Size of a photo in a chat bubble, like WhatsApp / the website: about 66 %
/// of the screen width (at most 330), height from the photo's shape, between
/// 120 and the smaller of 360 / 45 % of the screen height (taller photos are
/// cropped in the middle, very wide ones get a shorter box).
Size imageBubbleSize(Size screen, double w, double h) {
  final maxW = math.min(screen.width * .66, 330.0);
  final maxH = math.min(360.0, screen.height * .45);
  final ratio = (w > 0 && h > 0) ? w / h : 4 / 3;
  final width = maxW;
  final double height = (width / ratio).clamp(120.0, math.max(120.0, maxH)).toDouble();
  return Size(width, height);
}

/// A big file sent phone-to-phone (WebRTC data channel, js/p2p.js protocol):
/// status, progress and speed, pause / resume / cancel, Open when received,
/// Select file when the sender's phone lost it.
class P2pFileView extends StatelessWidget {
  const P2pFileView({super.key, required this.m, required this.fg, required this.muted});
  final ChatMessage m;
  final Color fg;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    final app = context.read<VayroApp>();
    return ListenableBuilder(
      listenable: app.p2p,
      builder: (context, _) {
        final meta = m.media!;
        final rec = app.p2p.note(m.row, m.payload);
        final name = rec?.name ?? (meta['name'] as String?) ?? 'File';
        final size = rec?.size ?? (meta['size'] as num?)?.toInt() ?? 0;
        final mine = m.senderId == app.uid;
        final who = app.nameOf(rec?.peer ?? (mine ? null : m.senderId));
        final pct = ((rec?.fraction ?? 0) * 100).floor();
        final speed = rec == null ? 0.0 : app.p2p.speedOf(rec.id);
        final status = rec == null
            ? (mine ? t('Sent') : t('Waiting for {name}…', {'name': who}))
            : rec.paused
                ? (rec.pausedBy == 'peer' ? t('Paused by {name}', {'name': who}) : t('Paused'))
                : switch (rec.status) {
                    'waiting' => rec.sending
                        ? t('Waiting for {name} to come online', {'name': who})
                        : rec.note == 'nofile'
                            ? t('Waiting for the sender to select the file again')
                            : t('Waiting for {name}…', {'name': who}),
                    'connecting' => t('Connecting…'),
                    'active' => '$pct%${speed > 0 ? ' · ${fmtSize(speed)}/s' : ''}',
                    'needfile' => t('Select the file again to continue'),
                    'done' => rec.sending ? t('Sent') : t('Received'),
                    'canceled' => t('Cancelled'),
                    'error' => t('Failed: {e}', {'e': rec.note ?? ''}),
                    _ => '',
                  };
        final live = rec != null && !rec.finished;
        final ext = name.contains('.') ? name.split('.').last.toUpperCase() : '';
        Widget btn(IconData ic, String label, VoidCallback fn) => IconButton(
              tooltip: label,
              visualDensity: VisualDensity.compact,
              icon: Icon(ic, color: fg, size: 20),
              onPressed: fn,
            );
        return Container(
          width: 270,
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
          decoration: BoxDecoration(color: fg.withValues(alpha: .07), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Container(
              width: 40,
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: fg.withValues(alpha: .1), borderRadius: BorderRadius.circular(8)),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.insert_drive_file_outlined, color: fg, size: 22),
                if (ext.isNotEmpty && ext.length <= 4) Text(ext, style: TextStyle(color: fg, fontSize: 9, fontWeight: FontWeight.w700)),
              ]),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.w500)),
                Text('${fmtSize(size)} · $status', style: TextStyle(color: muted, fontSize: 12)),
                if (live)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, right: 6),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(value: rec.status == 'active' ? rec.fraction : (rec.done > 0 ? rec.fraction : null), minHeight: 4),
                    ),
                  ),
              ]),
            ),
            if (rec != null && rec.status == 'done' && !rec.sending && rec.path != null)
              btn(Icons.open_in_new_rounded, t('Open'), () => OpenFilex.open(rec.path!))
            else if (live) ...[
              if (rec.status == 'needfile' && rec.sending)
                btn(Icons.attach_file_rounded, t('Select file'), () => _pickAgain(context, rec))
              else if (rec.paused)
                btn(Icons.play_arrow_rounded, t('Resume'), () => app.p2p.resume(rec))
              else
                btn(Icons.pause_rounded, t('Pause'), () => app.p2p.pause(rec)),
              btn(Icons.close_rounded, t('Cancel'), () => app.p2p.cancel(rec)),
            ],
          ]),
        );
      },
    );
  }

  Future<void> _pickAgain(BuildContext context, P2pRecord rec) async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty || !context.mounted) return;
    final f = files.first;
    final size = await f.length() ?? -1;
    if (!context.mounted) return;
    final path = size == rec.size && f.name == rec.name ? await localFileOf(f.path, f.name, f.readAsByteStream) : null;
    if (!context.mounted) return;
    if (path == null || !context.read<VayroApp>().p2p.fileAgain(rec, path, f.name, size)) {
      toast(context, t('That is not the same file ({name}, {size})', {'name': rec.name, 'size': fmtSize(rec.size)}));
    }
  }
}

class _PhotoView extends StatelessWidget {
  const _PhotoView({required this.path});
  final String path;
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, actions: [
          IconButton(icon: const Icon(Icons.open_in_new_rounded), onPressed: () => OpenFilex.open(path)),
        ]),
        body: Center(child: InteractiveViewer(maxScale: 5, child: Image.file(File(path)))),
      );
}


/// Text with the message time on its last line, like WhatsApp.
///
/// [child] gets a span to put at the end of its text: an invisible copy of
/// [meta] (plus a small gap). The text wraps around it, so the visible [meta],
/// drawn at the bottom right, never covers a letter: a short message keeps the
/// time on the same line; when the last line is full the time moves below it.
/// Works for any script (Gujarati, Hindi, emoji) because the room is measured
/// by the real layout, not guessed.
class InlineMeta extends StatelessWidget {
  const InlineMeta({super.key, required this.meta, required this.child});
  final Widget meta;
  final Widget Function(InlineSpan spacer) child;

  @override
  Widget build(BuildContext context) {
    final spacer = WidgetSpan(
      alignment: PlaceholderAlignment.bottom,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 8),
          child: Visibility(visible: false, maintainSize: true, maintainAnimation: true, maintainState: true, child: meta),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Stack(children: [
        child(spacer),
        PositionedDirectional(end: 0, bottom: 0, child: meta),
      ]),
    );
  }
}

/// Message text with tappable links (website linkify()).
class _Linkified extends StatefulWidget {
  const _Linkified({required this.text, required this.style, this.trailing});
  final String text;
  final TextStyle style;

  /// Put after the text (the room kept for the time).
  final InlineSpan? trailing;
  @override
  State<_Linkified> createState() => _LinkifiedState();
}

class _LinkifiedState extends State<_Linkified> {
  static final _re = RegExp(r'(https?://[^\s<]+|www\.[^\s<]+)', caseSensitive: false);
  final List<TapGestureRecognizer> _taps = [];

  @override
  void dispose() {
    for (final r in _taps) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    if (!_re.hasMatch(text)) {
      if (widget.trailing == null) return Text(text, style: widget.style);
      return Text.rich(TextSpan(style: widget.style, children: [TextSpan(text: text), widget.trailing!]));
    }
    for (final r in _taps) {
      r.dispose();
    }
    _taps.clear();
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in _re.allMatches(text)) {
      if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
      var link = m.group(0)!;
      var tail = '';
      while (link.isNotEmpty && '.,!?)];:\'"'.contains(link[link.length - 1])) {
        tail = link[link.length - 1] + tail;
        link = link.substring(0, link.length - 1);
      }
      final url = link.toLowerCase().startsWith('www.') ? 'https://$link' : link;
      final tap = TapGestureRecognizer()..onTap = () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      _taps.add(tap);
      spans.add(TextSpan(text: link, style: const TextStyle(decoration: TextDecoration.underline), recognizer: tap));
      if (tail.isNotEmpty) spans.add(TextSpan(text: tail));
      at = m.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    if (widget.trailing != null) spans.add(widget.trailing!);
    return Text.rich(TextSpan(style: widget.style, children: spans));
  }
}
