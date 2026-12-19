package com.gohil78.vayro;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.os.ParcelFileDescriptor;
import android.provider.MediaStore;
import android.util.Base64;
import android.view.Window;
import androidx.core.content.ContextCompat;
import androidx.core.content.FileProvider;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsControllerCompat;
import com.getcapacitor.JSArray;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import java.io.File;
import java.io.FileOutputStream;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Native helpers for the Vayro web app (window.Capacitor.Plugins.VayroNative):
 * notifications, status bar colours, keep-alive service for transfers, and
 * streaming big received files straight into Downloads/Vayro.
 */
@CapacitorPlugin(name = "VayroNative")
public class VayroNativePlugin extends Plugin {
    static VayroNativePlugin instance;
    static String pendingChat;

    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private final Map<String, Sink> sinks = new HashMap<>();

    static class Sink {
        Uri uri;
        ParcelFileDescriptor pfd;
        FileOutputStream out;
        boolean pending;
    }

    @Override
    public void load() {
        instance = this;
        Notifs.ensureChannels(getContext());
        try { if (getActivity() != null) handleIntent(getActivity().getIntent()); } catch (Exception ignored) {}
        if (pendingChat != null) {
            JSObject o = new JSObject();
            o.put("chat", pendingChat);
            notifyListeners("openChat", o, true);
        }
    }

    /** From MainActivity when it is opened from one of our notifications. */
    static void handleIntent(Intent i) {
        if (i == null) return;
        String c = i.getStringExtra("vayro_chat");
        if (c == null || c.isEmpty()) return;
        i.removeExtra("vayro_chat");
        pendingChat = c;
        if (instance != null) {
            JSObject o = new JSObject();
            o.put("chat", c);
            instance.notifyListeners("openChat", o, true);
        }
    }

    @Override
    protected void handleOnNewIntent(Intent intent) {
        handleIntent(intent);
    }

    @Override
    protected void handleOnResume() {
        JSObject o = new JSObject();
        o.put("active", true);
        notifyListeners("appState", o);
    }

    @Override
    protected void handleOnPause() {
        JSObject o = new JSObject();
        o.put("active", false);
        notifyListeners("appState", o);
    }

    @PluginMethod
    public void info(PluginCall call) {
        JSObject r = new JSObject();
        boolean fb = false;
        try {
            fb = !com.google.firebase.FirebaseApp.getApps(getContext()).isEmpty();
        } catch (Throwable ignored) {}
        r.put("firebase", fb);
        r.put("sdk", Build.VERSION.SDK_INT);
        call.resolve(r);
    }

    @PluginMethod
    public void getLaunchChat(PluginCall call) {
        JSObject r = new JSObject();
        if (pendingChat != null) r.put("chat", pendingChat);
        pendingChat = null;
        call.resolve(r);
    }

    @PluginMethod
    public void setBars(PluginCall call) {
        final boolean dark = Boolean.TRUE.equals(call.getBoolean("dark", true));
        getActivity().runOnUiThread(() -> {
            Window w = getActivity().getWindow();
            int c = dark ? Color.BLACK : Color.parseColor("#FAF8F3");
            w.getDecorView().setBackgroundColor(c);
            if (Build.VERSION.SDK_INT < 35) {
                w.setStatusBarColor(c);
                w.setNavigationBarColor(c);
            }
            WindowInsetsControllerCompat ic = WindowCompat.getInsetsController(w, w.getDecorView());
            ic.setAppearanceLightStatusBars(!dark);
            ic.setAppearanceLightNavigationBars(!dark);
            if (getBridge() != null && getBridge().getWebView() != null) getBridge().getWebView().setBackgroundColor(c);
        });
        call.resolve();
    }

    @PluginMethod
    public void notify(PluginCall call) {
        Notifs.message(getContext(), call.getString("chat", ""), call.getString("title", "Vayro"), call.getString("body", ""), false);
        call.resolve();
    }

    @PluginMethod
    public void setNotifyPrefs(PluginCall call) {
        JSArray muted = call.getArray("muted", new JSArray());
        JSArray hidden = call.getArray("hidden", new JSArray());
        SharedPreferences sp = getContext().getSharedPreferences(Notifs.PREFS, Context.MODE_PRIVATE);
        sp.edit().putString("muted", muted.toString()).putString("hidden", hidden.toString()).apply();
        call.resolve();
    }

    @PluginMethod
    public void keepAlive(PluginCall call) {
        boolean on = Boolean.TRUE.equals(call.getBoolean("on", false));
        Context c = getContext();
        Intent i = new Intent(c, TransferService.class);
        try {
            if (on) {
                i.putExtra("text", call.getString("text", ""));
                ContextCompat.startForegroundService(c, i);
            } else {
                c.stopService(i);
            }
            call.resolve();
        } catch (Exception e) {
            call.reject("keepAlive failed: " + e.getMessage());
        }
    }

    // ---------------------------------------------------------------- files
    private static String safeName(String n) {
        String s = (n == null || n.isEmpty()) ? "file" : n.replaceAll("[\\\\/:*?\"<>|]", "_");
        return s.length() > 120 ? s.substring(s.length() - 120) : s;
    }

    /** Opens (or re-opens to resume) a file in Downloads/Vayro. Returns {uri, size}. */
    @PluginMethod
    public void fileOpen(PluginCall call) {
        final String id = call.getString("id", "");
        final String name = safeName(call.getString("name", "file"));
        final String mime = call.getString("mime", "application/octet-stream");
        final String existing = call.getString("uri", "");
        io.execute(() -> {
            try {
                closeSink(id, false);
                Sink s = new Sink();
                ContentResolver cr = getContext().getContentResolver();
                long size = 0;
                if (existing != null && !existing.isEmpty()) {
                    try {
                        Uri u = Uri.parse(existing);
                        if ("file".equals(u.getScheme())) {
                            File f = new File(u.getPath());
                            if (f.exists()) {
                                s.uri = u;
                                size = f.length();
                                s.out = new FileOutputStream(f, true);
                            }
                        } else {
                            s.pfd = cr.openFileDescriptor(u, "rw");
                            if (s.pfd != null) {
                                s.uri = u;
                                size = s.pfd.getStatSize();
                                s.out = new FileOutputStream(s.pfd.getFileDescriptor());
                                s.out.getChannel().position(size);
                                s.pending = Build.VERSION.SDK_INT >= 29;
                            }
                        }
                    } catch (Exception e) {
                        s = new Sink();
                        size = 0;
                    }
                }
                if (s.out == null) {
                    if (Build.VERSION.SDK_INT >= 29) {
                        ContentValues v = new ContentValues();
                        v.put(MediaStore.Downloads.DISPLAY_NAME, name);
                        v.put(MediaStore.Downloads.MIME_TYPE, mime);
                        v.put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/Vayro");
                        v.put(MediaStore.Downloads.IS_PENDING, 1);
                        Uri u = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v);
                        if (u == null) throw new Exception("Could not create the file in Downloads");
                        s.uri = u;
                        s.pfd = cr.openFileDescriptor(u, "rw");
                        s.out = new FileOutputStream(s.pfd.getFileDescriptor());
                        s.pending = true;
                    } else {
                        File dir = new File(getContext().getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "Vayro");
                        if (!dir.exists()) dir.mkdirs();
                        File f = new File(dir, name);
                        s.uri = Uri.fromFile(f);
                        s.out = new FileOutputStream(f, false);
                    }
                    size = 0;
                }
                sinks.put(id, s);
                JSObject r = new JSObject();
                r.put("uri", s.uri.toString());
                r.put("size", size);
                call.resolve(r);
            } catch (Exception e) {
                call.reject(e.getMessage() == null ? "open failed" : e.getMessage());
            }
        });
    }

    @PluginMethod
    public void fileWrite(PluginCall call) {
        final String id = call.getString("id", "");
        final String data = call.getString("data", "");
        io.execute(() -> {
            try {
                Sink s = sinks.get(id);
                if (s == null) throw new Exception("file not open");
                s.out.write(Base64.decode(data, Base64.DEFAULT));
                call.resolve();
            } catch (Exception e) {
                call.reject(e.getMessage() == null ? "write failed" : e.getMessage());
            }
        });
    }

    @PluginMethod
    public void fileClose(PluginCall call) {
        final String id = call.getString("id", "");
        final boolean done = Boolean.TRUE.equals(call.getBoolean("done", false));
        io.execute(() -> {
            Sink s = sinks.get(id);
            String uri = s != null && s.uri != null ? s.uri.toString() : "";
            closeSink(id, done);
            JSObject r = new JSObject();
            r.put("uri", uri);
            call.resolve(r);
        });
    }

    private void closeSink(String id, boolean done) {
        Sink s = sinks.remove(id);
        if (s == null) return;
        try { if (s.out != null) { s.out.flush(); s.out.getFD().sync(); s.out.close(); } } catch (Exception ignored) {}
        try { if (s.pfd != null) s.pfd.close(); } catch (Exception ignored) {}
        if (done && s.pending && Build.VERSION.SDK_INT >= 29) {
            try {
                ContentValues v = new ContentValues();
                v.put(MediaStore.Downloads.IS_PENDING, 0);
                getContext().getContentResolver().update(s.uri, v, null, null);
            } catch (Exception ignored) {}
        }
    }

    @PluginMethod
    public void fileDelete(PluginCall call) {
        final String uri = call.getString("uri", "");
        io.execute(() -> {
            try {
                Uri u = Uri.parse(uri);
                if ("file".equals(u.getScheme())) new File(u.getPath()).delete();
                else getContext().getContentResolver().delete(u, null, null);
            } catch (Exception ignored) {}
            call.resolve();
        });
    }

    @PluginMethod
    public void fileView(PluginCall call) {
        try {
            Uri u = Uri.parse(call.getString("uri", ""));
            if ("file".equals(u.getScheme())) {
                u = FileProvider.getUriForFile(getContext(), getContext().getPackageName() + ".fileprovider", new File(u.getPath()));
            }
            Intent i = new Intent(Intent.ACTION_VIEW);
            i.setDataAndType(u, call.getString("mime", "*/*"));
            i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
            getActivity().startActivity(Intent.createChooser(i, "Open with"));
            call.resolve();
        } catch (Exception e) {
            call.reject("No app can open this file");
        }
    }
}
