package com.gohil78.vayro;

import android.app.DownloadManager;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.provider.MediaStore;
import android.util.Base64;
import android.view.View;
import android.view.Window;
import android.webkit.CookieManager;
import android.webkit.JavascriptInterface;
import android.webkit.URLUtil;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.widget.Toast;
import androidx.activity.EdgeToEdge;
import androidx.activity.OnBackPressedCallback;
import androidx.core.graphics.Insets;
import androidx.core.splashscreen.SplashScreen;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.core.view.WindowInsetsControllerCompat;
import com.getcapacitor.BridgeActivity;
import com.getcapacitor.WebViewListener;
import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStream;

/**
 * Vayro Android shell.
 * Capacitor already handles: getUserMedia permission prompts (camera / mic) in
 * BridgeWebChromeClient, <input type=file> pickers, and opening links to other
 * sites in the system browser. This activity adds:
 *  - black status / navigation bars, insets handled natively (web sees none)
 *  - back button: go back in web history, exit when there is none
 *  - saving blob:/data: downloads (a[download]) to the Downloads folder
 *  - http(s) downloads through Android's DownloadManager
 *  - VayroNativePlugin: notifications, push display, transfer keep-alive service,
 *    big P2P files streamed into Downloads/Vayro
 */
public class MainActivity extends BridgeActivity {
    /** True while Vayro is on screen (push service shows notifications only when it is not). */
    static volatile boolean visible = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        SplashScreen.installSplashScreen(this);
        registerPlugin(VayroNativePlugin.class);
        super.onCreate(savedInstanceState);

        Window window = getWindow();
        EdgeToEdge.enable(this);
        window.getDecorView().setBackgroundColor(Color.BLACK);
        if (Build.VERSION.SDK_INT < 35) {
            window.setStatusBarColor(Color.BLACK);
            window.setNavigationBarColor(Color.BLACK);
        }
        WindowInsetsControllerCompat ic = WindowCompat.getInsetsController(window, window.getDecorView());
        ic.setAppearanceLightStatusBars(false);
        ic.setAppearanceLightNavigationBars(false);

        // Keep the web content inside the system bars and above the keyboard.
        View content = findViewById(android.R.id.content);
        ViewCompat.setOnApplyWindowInsetsListener(content, (v, insets) -> {
            Insets bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() | WindowInsetsCompat.Type.displayCutout());
            Insets ime = insets.getInsets(WindowInsetsCompat.Type.ime());
            v.setPadding(bars.left, bars.top, bars.right, Math.max(bars.bottom, ime.bottom));
            return WindowInsetsCompat.CONSUMED;
        });

        final WebView webView = getBridge().getWebView();
        webView.setBackgroundColor(Color.BLACK);
        WebSettings s = webView.getSettings();
        s.setMediaPlaybackRequiresUserGesture(false); // ringtones / remote call audio
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        CookieManager.getInstance().setAcceptThirdPartyCookies(webView, true);

        // Back button: web history first, then leave the app.
        getOnBackPressedDispatcher().addCallback(this, new OnBackPressedCallback(true) {
            @Override
            public void handleOnBackPressed() {
                if (webView.canGoBack()) {
                    webView.goBack();
                } else {
                    moveTaskToBack(true);
                }
            }
        });

        // Downloads
        webView.addJavascriptInterface(new DownloadBridge(this), "VayroAndroid");
        webView.setDownloadListener((url, userAgent, contentDisposition, mimeType, contentLength) -> {
            if (url == null) return;
            if (url.startsWith("http://") || url.startsWith("https://")) {
                try {
                    String name = URLUtil.guessFileName(url, contentDisposition, mimeType);
                    DownloadManager.Request r = new DownloadManager.Request(Uri.parse(url));
                    r.setMimeType(mimeType);
                    r.addRequestHeader("User-Agent", userAgent);
                    String cookies = CookieManager.getInstance().getCookie(url);
                    if (cookies != null) r.addRequestHeader("Cookie", cookies);
                    r.setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED);
                    r.setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, name);
                    ((DownloadManager) getSystemService(Context.DOWNLOAD_SERVICE)).enqueue(r);
                    Toast.makeText(this, "Downloading " + name, Toast.LENGTH_SHORT).show();
                } catch (Exception e) {
                    Toast.makeText(this, "Download failed", Toast.LENGTH_SHORT).show();
                }
            }
            // blob:/data: are handled by the injected script below
        });

        getBridge().addWebViewListener(new WebViewListener() {
            @Override
            public void onPageStarted(WebView view) {
                view.evaluateJavascript(DOWNLOAD_SHIM, null);
            }

            @Override
            public void onPageLoaded(WebView view) {
                view.evaluateJavascript(DOWNLOAD_SHIM, null);
            }
        });
    }

    @Override
    public void onResume() {
        super.onResume();
        visible = true;
    }

    @Override
    public void onPause() {
        visible = false;
        super.onPause();
    }

    /** Intercepts <a download href="blob:|data:"> clicks and hands the bytes to Android. */
    private static final String DOWNLOAD_SHIM =
        "(function(){if(window.__vayroDl)return;window.__vayroDl=1;" +
        "function save(a){var href=a.href||'';if(!/^(blob:|data:)/.test(href))return false;" +
        "var name=a.getAttribute('download')||'file';" +
        "fetch(href).then(function(r){return r.blob();}).then(function(b){var fr=new FileReader();" +
        "fr.onload=function(){var s=String(fr.result);var i=s.indexOf(',');" +
        "VayroAndroid.save(name,b.type||'application/octet-stream',s.slice(i+1));};fr.readAsDataURL(b);})" +
        ".catch(function(e){VayroAndroid.fail(String(e));});return true;}" +
        "var oc=HTMLAnchorElement.prototype.click;HTMLAnchorElement.prototype.click=function(){" +
        "if(this.hasAttribute('download')&&save(this))return;return oc.apply(this,arguments);};" +
        "document.addEventListener('click',function(e){var a=e.target&&e.target.closest&&e.target.closest('a[download]');" +
        "if(a&&save(a)){e.preventDefault();e.stopPropagation();}},true);})();";

    static class DownloadBridge {
        private final MainActivity activity;

        DownloadBridge(MainActivity a) {
            activity = a;
        }

        @JavascriptInterface
        public void fail(String msg) {
            activity.runOnUiThread(() -> Toast.makeText(activity, "Download failed", Toast.LENGTH_SHORT).show());
        }

        @JavascriptInterface
        public void save(String name, String mime, String base64) {
            String safe = (name == null || name.isEmpty()) ? "file" : name.replaceAll("[\\\\/:*?\"<>|]", "_");
            try {
                byte[] data = Base64.decode(base64, Base64.DEFAULT);
                if (Build.VERSION.SDK_INT >= 29) {
                    ContentResolver cr = activity.getContentResolver();
                    ContentValues v = new ContentValues();
                    v.put(MediaStore.Downloads.DISPLAY_NAME, safe);
                    v.put(MediaStore.Downloads.MIME_TYPE, mime);
                    v.put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/Vayro");
                    Uri uri = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v);
                    if (uri == null) throw new Exception("insert failed");
                    try (OutputStream os = cr.openOutputStream(uri)) {
                        os.write(data);
                    }
                } else {
                    File dir = new File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Vayro");
                    if (!dir.exists()) dir.mkdirs();
                    try (FileOutputStream fos = new FileOutputStream(new File(dir, safe))) {
                        fos.write(data);
                    }
                }
                activity.runOnUiThread(() -> Toast.makeText(activity, "Saved to Downloads/Vayro: " + safe, Toast.LENGTH_LONG).show());
            } catch (Exception e) {
                activity.runOnUiThread(() -> Toast.makeText(activity, "Could not save file", Toast.LENGTH_SHORT).show());
            }
        }
    }
}
