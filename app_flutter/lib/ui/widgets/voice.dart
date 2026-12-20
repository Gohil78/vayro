// Voice notes: recording bar (record package, AAC .m4a like Safari's
// audio/mp4 on the website) and the in-chat player with the waveform the
// website sends in m.wave (48 bars, 2..31).
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';

import '../../data/media_store.dart';
import '../../data/models.dart';
import '../../data/vayro_app.dart';
import '../../i18n/i18n.dart';
import '../../util/format.dart';
import '../theme.dart';
import 'common.dart';

/// Port of downsample() in js/media.js: n bars, 2..31, peak-normalised.
List<int> downsampleLevels(List<double> levels, int n) {
  if (levels.isEmpty) return List.filled(n, 4);
  final out = <double>[];
  for (var i = 0; i < n; i++) {
    final a = (i * levels.length / n).floor();
    final b = math.max(a + 1, ((i + 1) * levels.length / n).floor());
    var m = 0.0;
    for (var j = a; j < b && j < levels.length; j++) {
      m = math.max(m, levels[j]);
    }
    out.add(m);
  }
  final peak = math.max(out.reduce(math.max), 0.05);
  return [for (final v in out) math.max(2, (v / peak * 31).round())];
}

/// dBFS (-160..0) → 0..1 level, roughly like the website's RMS*4.
double levelFromDb(double db) {
  if (db.isNaN || db <= -60) return 0;
  return math.min(1, math.pow(10, db / 20).toDouble() * 4);
}

class VoiceNote {
  VoiceNote(this.bytes, this.dur, this.wave);
  final Uint8List bytes;
  final double dur;
  final List<int> wave;
}

/// Recording bar that replaces the composer while recording.
class VoiceRecorderBar extends StatefulWidget {
  const VoiceRecorderBar({super.key, required this.onDone, required this.onCancel});
  final ValueChanged<VoiceNote> onDone;
  final VoidCallback onCancel;
  @override
  State<VoiceRecorderBar> createState() => _VoiceRecorderBarState();
}

class _VoiceRecorderBarState extends State<VoiceRecorderBar> {
  final _rec = AudioRecorder();
  final List<double> _levels = [];
  StreamSubscription<Amplitude>? _amp;
  Timer? _tick;
  DateTime? _t0;
  String? _path;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      if (!await _rec.hasPermission()) {
        if (mounted) toast(context, t('Microphone permission denied'));
        widget.onCancel();
        return;
      }
      final dir = await getTemporaryDirectory();
      _path = '${dir.path}/voice-${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _rec.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 32000, sampleRate: 44100, numChannels: 1, echoCancel: true, noiseSuppress: true),
        path: _path!,
      );
      _t0 = DateTime.now();
      HapticFeedback.mediumImpact();
      _amp = _rec.onAmplitudeChanged(const Duration(milliseconds: 80)).listen((a) {
        _levels.add(levelFromDb(a.current));
        if (mounted) setState(() {});
      });
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted) return;
        setState(() {});
        if (_secs > 15 * 60) _send();
      });
    } catch (_) {
      if (mounted) toast(context, t('Could not start recording'));
      widget.onCancel();
    }
  }

  double get _secs => _t0 == null ? 0 : DateTime.now().difference(_t0!).inMilliseconds / 1000;

  @override
  void dispose() {
    _amp?.cancel();
    _tick?.cancel();
    if (!_stopping) _rec.cancel().catchError((_) {});
    _rec.dispose();
    super.dispose();
  }

  Future<void> _cancel() async {
    _stopping = true;
    _amp?.cancel();
    _tick?.cancel();
    try {
      await _rec.cancel();
    } catch (_) {}
    HapticFeedback.lightImpact();
    widget.onCancel();
  }

  Future<void> _send() async {
    if (_stopping) return;
    _stopping = true;
    final dur = _secs;
    _amp?.cancel();
    _tick?.cancel();
    String? path;
    try {
      path = await _rec.stop();
    } catch (_) {}
    path ??= _path;
    if (dur < .7 || path == null) {
      if (mounted) toast(context, t('Hold on — that was too short'));
      widget.onCancel();
      return;
    }
    try {
      final f = File(path);
      final bytes = await f.readAsBytes();
      unawaited(f.delete().then((_) {}, onError: (_) {}));
      widget.onDone(VoiceNote(bytes, double.parse(dur.toStringAsFixed(2)), downsampleLevels(_levels, 48)));
    } catch (_) {
      if (mounted) toast(context, t('Could not start recording'));
      widget.onCancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final fg = Theme.of(context).colorScheme.onSurface;
    final bars = _levels.length > 40 ? _levels.sublist(_levels.length - 40) : _levels;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
      child: Row(children: [
        IconButton(tooltip: t('Cancel recording'), icon: Icon(Icons.delete_outline_rounded, color: vc.danger), onPressed: _cancel),
        Container(width: 10, height: 10, decoration: BoxDecoration(color: vc.danger, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Text(fmtDur(_secs), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
        const SizedBox(width: 10),
        Expanded(
          child: SizedBox(
            height: 32,
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              for (final l in bars)
                Container(
                  width: 3,
                  height: math.max(3, l * 32),
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  decoration: BoxDecoration(color: fg.withValues(alpha: .7), borderRadius: BorderRadius.circular(2)),
                ),
            ]),
          ),
        ),
        const SizedBox(width: 6),
        IconButton.filled(tooltip: t('Send voice note'), icon: const Icon(Icons.send_rounded), onPressed: _send),
      ]),
    );
  }
}

/// Only one voice note plays at a time.
class _NowPlaying {
  static AudioPlayer? current;
}

/// In-chat player: play / pause, waveform with progress, duration.
class VoicePlayer extends StatefulWidget {
  const VoicePlayer({super.key, required this.m, required this.fg, required this.muted});
  final ChatMessage m;
  final Color fg;
  final Color muted;
  @override
  State<VoicePlayer> createState() => _VoicePlayerState();
}

class _VoicePlayerState extends State<VoicePlayer> {
  AudioPlayer? _player;
  bool _loading = false;
  String? _error;
  Duration _pos = Duration.zero;
  Duration? _len;
  final _subs = <StreamSubscription<dynamic>>[];

  ChatMessage get m => widget.m;

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    if (_NowPlaying.current == _player) _NowPlaying.current = null;
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    final p = _player;
    if (p != null) {
      if (p.playing) {
        await p.pause();
      } else {
        await _playExclusive(p);
      }
      return;
    }
    if (m.pending && m.localPath == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final path = await context.read<VayroApp>().fetchMedia(m, (_) {});
      m.localPath = path;
      final player = AudioPlayer();
      _player = player;
      _len = await player.setFilePath(path);
      _subs
        ..add(player.positionStream.listen((d) {
          if (mounted) setState(() => _pos = d);
        }))
        ..add(player.playerStateStream.listen((s) async {
          if (s.processingState == ProcessingState.completed) {
            await player.pause();
            await player.seek(Duration.zero);
          }
          if (mounted) setState(() {});
        }));
      await _playExclusive(player);
    } on MediaExpired {
      _error = t('This media is no longer available');
    } catch (_) {
      _error = t('Could not load audio');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _playExclusive(AudioPlayer p) async {
    final cur = _NowPlaying.current;
    if (cur != null && cur != p) await cur.pause();
    _NowPlaying.current = p;
    unawaited(p.play());
  }

  @override
  Widget build(BuildContext context) {
    final meta = m.media ?? const {};
    final wave = (meta['wave'] is List) ? (meta['wave'] as List).whereType<num>().map((e) => e.toDouble()).toList() : <double>[];
    final total = _len ?? Duration(milliseconds: (((meta['dur'] as num?) ?? 0) * 1000).round());
    final frac = total.inMilliseconds > 0 ? (_pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    final playing = _player?.playing ?? false;
    final up = m.pending && m.progress != null;
    final bars = wave.isEmpty ? List<double>.filled(32, 6) : wave;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: SizedBox(
        width: 250,
        child: Row(children: [
          SizedBox(
            width: 40,
            height: 40,
            child: _loading || up
                ? Padding(padding: const EdgeInsets.all(9), child: CircularProgressIndicator(strokeWidth: 2.5, value: up && (m.progress ?? 0) > 0 ? m.progress : null, color: widget.fg))
                : IconButton(
                    padding: EdgeInsets.zero,
                    icon: Icon(_error != null ? Icons.refresh_rounded : (playing ? Icons.pause_rounded : Icons.play_arrow_rounded), color: widget.fg, size: 30),
                    onPressed: _toggle,
                  ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              GestureDetector(
                onTapDown: (d) async {
                  final p = _player;
                  if (p == null || total == Duration.zero) return;
                  final box = context.findRenderObject() as RenderBox?;
                  final w = (box?.size.width ?? 250) - 44;
                  await p.seek(total * (d.localPosition.dx / w).clamp(0.0, 1.0));
                },
                child: SizedBox(
                  height: 30,
                  child: LayoutBuilder(builder: (_, c) {
                    final n = bars.length;
                    final bw = math.max(1.5, c.maxWidth / n - 1.5);
                    return Row(children: [
                      for (var i = 0; i < n; i++)
                        Container(
                          width: bw,
                          height: math.max(3, bars[i] / 31 * 28),
                          margin: const EdgeInsets.only(right: 1.5),
                          decoration: BoxDecoration(
                            color: (i / n) <= frac && (playing || _pos > Duration.zero) ? widget.fg : widget.fg.withValues(alpha: .35),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                    ]);
                  }),
                ),
              ),
              Text(_error ?? fmtDur((_pos > Duration.zero ? _pos : total).inMilliseconds / 1000), style: TextStyle(color: widget.muted, fontSize: 11)),
            ]),
          ),
        ]),
      ),
    );
  }
}
