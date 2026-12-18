package com.minis.tingshu;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.os.Build;
import android.os.Bundle;
import android.view.ViewGroup;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import org.json.JSONObject;

/* loaded from: classes.dex */
public class MainActivity extends Activity {
    static final int REQ_LOCAL_FOLDER = 3147;
    public static MainActivity inst;
    private Bridge bridge;
    private String pendingFolderCallback = "";
    private WebView web;

    @Override // android.app.Activity
    protected void onCreate(Bundle bundle) {
        super.onCreate(bundle);
        inst = this;
        PlayerService.appCtx = getApplicationContext();
        if (Build.VERSION.SDK_INT >= 33) {
            try {
                requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 11);
            } catch (Throwable unused) {
            }
        }
        this.web = new WebView(this);
        try {
            SharedPreferences sharedPreferences = getSharedPreferences("ts", 0);
            long j = getPackageManager().getPackageInfo(getPackageName(), 0).lastUpdateTime;
            if (j != sharedPreferences.getLong("installTime", 0L)) {
                this.web.clearCache(true);
                this.web.clearFormData();
                sharedPreferences.edit().putLong("installTime", j).apply();
            }
        } catch (Throwable unused2) {
        }
        WebSettings settings = this.web.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setDatabaseEnabled(true);
        settings.setMediaPlaybackRequiresUserGesture(false);
        settings.setAllowFileAccess(true);
        settings.setAllowContentAccess(true);
        settings.setLoadsImagesAutomatically(true);
        settings.setSupportZoom(false);
        settings.setCacheMode(-1);
        try {
            settings.setMixedContentMode(0);
        } catch (Throwable unused3) {
        }
        this.web.setBackgroundColor(Color.parseColor("#0d0f14"));
        this.web.setWebChromeClient(new WebChromeClient());
        this.web.setWebViewClient(new WebViewClient());
        this.web.setOverScrollMode(2);
        Bridge bridge = new Bridge(this, this.web);
        this.bridge = bridge;
        this.web.addJavascriptInterface(bridge, "Native");
        setContentView(this.web, new ViewGroup.LayoutParams(-1, -1));
        this.web.loadUrl("file:///android_asset/www/index.html");
    }

    void pickLocalFolder(final String str) {
        runOnUiThread(new Runnable() { // from class: com.minis.tingshu.MainActivity.1
            @Override // java.lang.Runnable
            public void run() {
                if (MainActivity.this.pendingFolderCallback.length() > 0) {
                    MainActivity.this.js("window.__cb&&window.__cb(" + JSONObject.quote(str) + ",{ok:false,error:\"文件夹选择器已打开\"})");
                    return;
                }
                MainActivity.this.pendingFolderCallback = str;
                try {
                    Intent intent = new Intent("android.intent.action.OPEN_DOCUMENT_TREE");
                    intent.addFlags(65);
                    intent.addFlags(128);
                    MainActivity.this.startActivityForResult(intent, MainActivity.REQ_LOCAL_FOLDER);
                } catch (Throwable unused) {
                    MainActivity.this.pendingFolderCallback = "";
                    MainActivity.this.js("window.__cb&&window.__cb(" + JSONObject.quote(str) + ",{ok:false,error:" + JSONObject.quote("无法打开系统文件夹选择器") + "})");
                }
            }
        });
    }

    /* JADX WARN: Code restructure failed: missing block: B:27:0x0069, code lost:
    
        if (r3.length() > 0) goto L29;
     */
    @Override // android.app.Activity
    /*
        Code decompiled incorrectly, please refer to instructions dump.
        To view partially-correct add '--show-bad-code' argument
    */
    protected void onActivityResult(int r12, int r13, android.content.Intent r14) {
        /*
            Method dump skipped, instructions count: 284
            To view this dump add '--comments-level debug' option
        */
        throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.MainActivity.onActivityResult(int, int, android.content.Intent):void");
    }

    public void js(final String str) {
        runOnUiThread(new Runnable() { // from class: com.minis.tingshu.MainActivity.2
            @Override // java.lang.Runnable
            public void run() {
                try {
                    if (MainActivity.this.web != null) {
                        MainActivity.this.web.evaluateJavascript(str, null);
                    }
                } catch (Throwable unused) {
                }
            }
        });
    }

    public void setScreenOn(boolean z) {
        if (z) {
            getWindow().addFlags(128);
        } else {
            getWindow().clearFlags(128);
        }
    }

    @Override // android.app.Activity
    protected void onResume() {
        super.onResume();
        inst = this;
        WebView webView = this.web;
        if (webView != null) {
            webView.onResume();
            this.web.resumeTimers();
        }
    }

    @Override // android.app.Activity
    protected void onPause() {
        super.onPause();
    }

    @Override // android.app.Activity
    public void onBackPressed() {
        WebView webView = this.web;
        if (webView != null) {
            webView.evaluateJavascript("(function(){try{return window.tsBack&&window.tsBack()?'y':'n'}catch(e){return 'n'}})()", new ValueCallback<String>() { // from class: com.minis.tingshu.MainActivity.3
                @Override // android.webkit.ValueCallback
                public void onReceiveValue(String str) {
                    if (str == null || str.indexOf("y") < 0) {
                        MainActivity.this.finishApp();
                    }
                }
            });
        } else {
            finishApp();
        }
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void finishApp() {
        moveTaskToBack(true);
    }

    @Override // android.app.Activity
    protected void onDestroy() {
        if (inst == this) {
            inst = null;
        }
        try {
            WebView webView = this.web;
            if (webView != null) {
                webView.loadUrl("about:blank");
                this.web.stopLoading();
                this.web.setWebChromeClient(null);
                this.web.destroy();
                this.web = null;
            }
        } catch (Throwable unused) {
        }
        super.onDestroy();
    }
}
