package com.gohil78.vayro;

import androidx.annotation.NonNull;
import com.capacitorjs.plugins.pushnotifications.MessagingService;
import com.google.firebase.messaging.RemoteMessage;
import java.util.Map;

/**
 * Receives FCM pushes. The Vayro 'push' Edge Function sends DATA-only messages
 * ({type, title, body, chat}) — never message text. Data messages are not shown
 * by Android on their own, so when the app is not on screen we show them here
 * (muted chats are skipped, hidden chats show a generic text). While the app
 * is on screen the web app already shows messages live.
 */
public class VayroMessagingService extends MessagingService {
    @Override
    public void onMessageReceived(@NonNull RemoteMessage msg) {
        super.onMessageReceived(msg); // forwards to the Capacitor plugin (JS listeners)
        if (MainActivity.visible) return;
        if (msg.getNotification() != null) return; // Android already shows notification messages
        Map<String, String> d = msg.getData();
        if (d == null || d.isEmpty()) return;
        String type = d.containsKey("type") ? d.get("type") : "message";
        boolean call = "call".equals(type);
        String chat = d.containsKey("chat") ? d.get("chat") : "";
        String title = d.containsKey("title") ? d.get("title") : "Vayro";
        String body = d.containsKey("body") ? d.get("body") : (call ? "Incoming call" : "New message");
        Notifs.message(this, call ? "call:" + chat : chat, title, body, call);
    }
}
