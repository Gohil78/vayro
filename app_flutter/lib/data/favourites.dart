import 'dart:convert';

/// WhatsApp "Favourites" chip (1.0.12): chats the user marked as favourite.
/// Kept on this device (secure storage `vayro.fav.<uid>`); the website keeps
/// its own list in localStorage `vayro.fav.<uid>` with the same format.
class Favourites {
  Favourites._();

  static String key(String uid) => 'vayro.fav.$uid';

  static Set<String> decode(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final v = jsonDecode(raw);
      return v is List ? v.whereType<String>().toSet() : {};
    } catch (_) {
      return {};
    }
  }

  static String encode(Set<String> ids) => jsonEncode((ids.toList()..sort()));

  /// Favourites first in the order they were added is not needed: the chip
  /// filters the normal (pinned, newest first) list.
  static bool toggle(Set<String> ids, String chatId) {
    if (ids.remove(chatId)) return false;
    ids.add(chatId);
    return true;
  }
}
