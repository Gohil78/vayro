package com.gohil78.vayro;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Build;
import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;
import androidx.core.content.ContextCompat;
import org.json.JSONArray;

/** Notification channels and helpers shared by the plugin, the push service and the transfer service. */
final class Notifs {
    static final String CH_MSG = "messages";
    static final String CH_CALL = "calls";
    static final String CH_XFER = "transfers";
    static final String PREFS = "vayro";

    private Notifs() {}

    static void ensureChannels(Context c) {
        if (Build.VERSION.SDK_INT < 26) return;
        NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;
        NotificationChannel m = new NotificationChannel(CH_MSG, "Messages", NotificationManager.IMPORTANCE_HIGH);
        m.setDescription("New messages");
        nm.createNotificationChannel(m);
        NotificationChannel call = new NotificationChannel(CH_CALL, "Calls", NotificationManager.IMPORTANCE_HIGH);
        call.setDescription("Incoming voice and video calls");
        nm.createNotificationChannel(call);
        NotificationChannel x = new NotificationChannel(CH_XFER, "File transfers", NotificationManager.IMPORTANCE_LOW);
        x.setDescription("Big files sent or received directly");
        nm.createNotificationChannel(x);
    }

    static PendingIntent open(Context c, String chat) {
        Intent i = new Intent(c, MainActivity.class);
        i.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        if (chat != null && !chat.isEmpty()) i.putExtra("vayro_chat", chat);
        int req = chat == null ? 0 : chat.hashCode();
        return PendingIntent.getActivity(c, req, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    static boolean allowed(Context c) {
        if (Build.VERSION.SDK_INT >= 33
            && ContextCompat.checkSelfPermission(c, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            return false;
        }
        return NotificationManagerCompat.from(c).areNotificationsEnabled();
    }

    static boolean inList(Context c, String key, String chat) {
        if (chat == null || chat.isEmpty()) return false;
        try {
            SharedPreferences sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
            JSONArray a = new JSONArray(sp.getString(key, "[]"));
            for (int i = 0; i < a.length(); i++) if (chat.equals(a.optString(i))) return true;
        } catch (Exception ignored) {}
        return false;
    }

    /** One notification per chat (a newer one replaces the older). */
    static void message(Context c, String chat, String title, String body, boolean call) {
        ensureChannels(c);
        if (!allowed(c)) return;
        String key = chat == null ? "" : chat.replaceFirst("^call:", "");
        if (!call && inList(c, "muted", key)) return;
        if (inList(c, "hidden", key)) { title = "Vayro"; body = call ? "Incoming call" : "New message"; }
        NotificationCompat.Builder b = new NotificationCompat.Builder(c, call ? CH_CALL : CH_MSG)
            .setSmallIcon(R.drawable.ic_stat_vayro)
            .setContentTitle(title == null || title.isEmpty() ? "Vayro" : title)
            .setContentText(body == null ? "" : body)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(call ? NotificationCompat.CATEGORY_CALL : NotificationCompat.CATEGORY_MESSAGE)
            .setContentIntent(open(c, chat));
        try {
            NotificationManagerCompat.from(c).notify(key.isEmpty() ? 1 : key.hashCode(), b.build());
        } catch (SecurityException ignored) {}
    }

    static Notification transfer(Context c, String text) {
        ensureChannels(c);
        return new NotificationCompat.Builder(c, CH_XFER)
            .setSmallIcon(R.drawable.ic_stat_vayro)
            .setContentTitle("Vayro")
            .setContentText(text == null || text.isEmpty() ? "Transferring a file…" : text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(open(c, null))
            .build();
    }
}
