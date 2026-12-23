// Background status uploads, like WhatsApp: choosing a photo / video posts it
// at once, the upload runs in the background while the user keeps chatting,
// "My status" shows a progress ring with the percent, and a failed upload
// stays in the list with Retry (or Discard). Nothing here blocks a chat.
import 'package:flutter/foundation.dart' show ChangeNotifier;

/// Does the actual work for one upload; reports progress 0..1 and returns
/// an error text or null when the status was posted.
typedef StatusUploader = Future<String?> Function(StatusUpload u, void Function(double) onProgress);

enum UploadState { running, failed }

class StatusUpload {
  StatusUpload({required this.id, required this.kind, required this.path, this.caption = '', this.name = ''});
  final String id;

  /// 'image' or 'video'.
  final String kind;

  /// Local file picked by the user (kept until the upload is done).
  final String path;
  final String caption;
  final String name;
  double progress = 0;
  UploadState state = UploadState.running;
  String? error;
}

/// Overall progress (0..1) of the running uploads and how many failed.
({double progress, int running, int failed}) uploadSummary(Iterable<StatusUpload> list) {
  final run = list.where((u) => u.state == UploadState.running).toList();
  final failed = list.where((u) => u.state == UploadState.failed).length;
  final p = run.isEmpty ? 0.0 : run.fold<double>(0, (a, u) => a + u.progress.clamp(0.0, 1.0)) / run.length;
  return (progress: p, running: run.length, failed: failed);
}

/// "42%" for the My status row.
String percentText(double p) => '${(p.clamp(0.0, 1.0) * 100).floor()}%';

class StatusUploadQueue extends ChangeNotifier {
  StatusUploadQueue(this.uploader);
  final StatusUploader uploader;
  final List<StatusUpload> items = [];
  bool _disposed = false;
  DateTime _lastTick = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isEmpty => items.isEmpty;

  /// Starts at once and returns; the caller does not wait for the upload.
  StatusUpload add(StatusUpload u) {
    items.add(u);
    _notify();
    _run(u);
    return u;
  }

  void retry(StatusUpload u) {
    if (u.state != UploadState.failed) return;
    u
      ..state = UploadState.running
      ..progress = 0
      ..error = null;
    _notify();
    _run(u);
  }

  void discard(StatusUpload u) {
    items.remove(u);
    _notify();
  }

  Future<void> _run(StatusUpload u) async {
    String? err;
    try {
      err = await uploader(u, (p) {
        u.progress = p;
        // at most ~10 redraws a second, plus the end
        final now = DateTime.now();
        if (p >= 1 || now.difference(_lastTick).inMilliseconds > 100) {
          _lastTick = now;
          _notify();
        }
      });
    } catch (e) {
      err = '$e';
    }
    if (!items.contains(u)) return; // discarded meanwhile
    if (err == null) {
      items.remove(u);
    } else {
      u
        ..state = UploadState.failed
        ..error = err;
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
