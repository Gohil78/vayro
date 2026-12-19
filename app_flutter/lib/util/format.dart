import 'package:intl/intl.dart';

/// Same rules as fmtSize() in js/util.js.
String fmtSize(num? n) {
  if (n == null) return '';
  if (n < 1024) return '${n.toInt()} B';
  if (n < 1048576) return '${(n / 1024).toStringAsFixed(0)} KB';
  if (n < 1073741824) return '${(n / 1048576).toStringAsFixed(n < 10485760 ? 1 : 0)} MB';
  return '${(n / 1073741824).toStringAsFixed(n < 10737418240 ? 2 : 1)} GB';
}

String fmtDur(num? s) {
  final v = (s ?? 0).round().clamp(0, 1 << 31);
  return '${v ~/ 60}:${(v % 60).toString().padLeft(2, '0')}';
}

DateTime? parseTs(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

int _daysAgo(DateTime d) {
  final now = DateTime.now();
  final a = DateTime(now.year, now.month, now.day);
  final b = DateTime(d.year, d.month, d.day);
  return a.difference(b).inDays;
}

String fmtTime(DateTime d) => DateFormat.jm().format(d);

/// Chat list time: today → time, yesterday, this week → weekday, else date.
String fmtListTime(DateTime? d) {
  if (d == null) return '';
  final diff = _daysAgo(d);
  if (diff == 0) return fmtTime(d);
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat.EEEE().format(d);
  return DateFormat.yMd().format(d);
}

String fmtDay(DateTime d) {
  final diff = _daysAgo(d);
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat.EEEE().format(d);
  return DateFormat.yMMMd().format(d);
}

/// Same wording as fmtLastSeen() in js/util.js.
String fmtLastSeen(DateTime? d) {
  if (d == null) return '';
  final ms = DateTime.now().difference(d).inMilliseconds;
  if (ms < 60000) return 'last seen just now';
  if (ms < 3600000) return 'last seen ${ms ~/ 60000} min ago';
  final diff = _daysAgo(d);
  if (diff == 0) return 'last seen today at ${fmtTime(d)}';
  if (diff == 1) return 'last seen yesterday at ${fmtTime(d)}';
  return 'last seen ${fmtDay(d)} at ${fmtTime(d)}';
}

/// Label for a message without text, like mediaLabel() on the web.
String mediaLabel(String? kind, [Map? m]) {
  switch (kind) {
    case 'image':
      return '📷 Photo';
    case 'video':
      return '🎥 Video';
    case 'voice':
      return '🎤 Voice message';
    case 'audio':
      return '🎵 Audio';
    case 'doc':
      return '📄 ${m?['name'] ?? 'File'}';
    default:
      return 'Message';
  }
}
