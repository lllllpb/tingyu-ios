package com.minis.tingshu;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.view.Window;
import android.webkit.JavascriptInterface;
import android.webkit.WebView;
import android.widget.Toast;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONObject;

/* loaded from: classes.dex */
public class Bridge {
    private final MainActivity act;
    private final WebView web;
    private final ExecutorService pool = Executors.newFixedThreadPool(4);
    private final ExecutorService bgPool = Executors.newSingleThreadExecutor();
    private final Handler ui = new Handler(Looper.getMainLooper());

    public Bridge(MainActivity mainActivity, WebView webView) {
        this.act = mainActivity;
        this.web = webView;
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void reply(final String str, final String str2) {
        if (str == null || str.length() == 0) {
            return;
        }
        this.ui.post(new Runnable() { // from class: com.minis.tingshu.Bridge.1
            @Override // java.lang.Runnable
            public void run() {
                try {
                    Bridge.this.web.evaluateJavascript("window.__cb&&window.__cb(" + JSONObject.quote(str) + "," + str2 + ")", null);
                } catch (Throwable unused) {
                }
            }
        });
    }

    /* JADX INFO: Access modifiers changed from: private */
    public static String err(Throwable th) {
        String valueOf = th == null ? "未知错误" : String.valueOf(th.getMessage());
        if (valueOf == null || valueOf.equals("null")) {
            valueOf = th.getClass().getSimpleName();
        }
        try {
            return new JSONObject().put("ok", false).put("error", valueOf).toString();
        } catch (Throwable unused) {
            return "{\"ok\":false,\"error\":\"err\"}";
        }
    }

    @JavascriptInterface
    public void api(final String str, final String str2, final String str3) {
        if ("pickLocalFolder".equals(str)) {
            this.act.pickLocalFolder(str3);
        } else {
            this.pool.execute(new Runnable() { // from class: com.minis.tingshu.Bridge.2
                @Override // java.lang.Runnable
                public void run() {
                    String err;
                    String str4;
                    String str5;
                    try {
                        str4 = str2;
                    } catch (Throwable th) {
                        err = Bridge.err(th);
                    }
                    if (str4 != null && str4.length() != 0) {
                        str5 = str2;
                        err = Api.call(str, new JSONObject(str5)).toString();
                        Bridge.this.reply(str3, err);
                    }
                    str5 = "{}";
                    err = Api.call(str, new JSONObject(str5)).toString();
                    Bridge.this.reply(str3, err);
                }
            });
        }
    }

    /* JADX WARN: Removed duplicated region for block: B:22:0x0072 A[Catch: all -> 0x007d, TryCatch #0 {all -> 0x007d, blocks: (B:10:0x004b, B:12:0x004f, B:16:0x0059, B:18:0x0060, B:20:0x0067, B:22:0x0072, B:27:0x0077), top: B:9:0x004b }] */
    /* JADX WARN: Removed duplicated region for block: B:27:0x0077 A[Catch: all -> 0x007d, TRY_LEAVE, TryCatch #0 {all -> 0x007d, blocks: (B:10:0x004b, B:12:0x004f, B:16:0x0059, B:18:0x0060, B:20:0x0067, B:22:0x0072, B:27:0x0077), top: B:9:0x004b }] */
    @android.webkit.JavascriptInterface
    /*
        Code decompiled incorrectly, please refer to instructions dump.
        To view partially-correct add '--show-bad-code' argument
    */
    public void play(java.lang.String r4, java.lang.String r5, java.lang.String r6, java.lang.String r7, double r8, double r10, java.lang.String r12, double r13) {
        /*
            r3 = this;
            java.lang.String r0 = "{}"
            if (r4 == 0) goto L8c
            int r1 = r4.length()
            if (r1 != 0) goto Lc
            goto L8c
        Lc:
            java.lang.StringBuilder r1 = new java.lang.StringBuilder
            java.lang.String r2 = "JS play pos="
            r1.<init>(r2)
            int r2 = (int) r8
            r1.append(r2)
            java.lang.String r8 = " outro="
            r1.append(r8)
            int r14 = (int) r13
            r1.append(r14)
            java.lang.String r8 = " speed="
            r1.append(r8)
            r1.append(r10)
            java.lang.String r8 = " title="
            r1.append(r8)
            r8 = 0
            if (r5 != 0) goto L33
            java.lang.String r9 = ""
            goto L41
        L33:
            r9 = 18
            int r13 = r5.length()
            int r9 = java.lang.Math.min(r9, r13)
            java.lang.String r9 = r5.substring(r8, r9)
        L41:
            r1.append(r9)
            java.lang.String r9 = r1.toString()
            com.minis.tingshu.PlayerService.log(r9)
            org.json.JSONObject r9 = new org.json.JSONObject     // Catch: java.lang.Throwable -> L7d
            if (r7 == 0) goto L58
            int r13 = r7.length()     // Catch: java.lang.Throwable -> L7d
            if (r13 != 0) goto L56
            goto L58
        L56:
            r13 = r7
            goto L59
        L58:
            r13 = r0
        L59:
            r9.<init>(r13)     // Catch: java.lang.Throwable -> L7d
            org.json.JSONObject r13 = new org.json.JSONObject     // Catch: java.lang.Throwable -> L7d
            if (r12 == 0) goto L66
            int r1 = r12.length()     // Catch: java.lang.Throwable -> L7d
            if (r1 != 0) goto L67
        L66:
            r12 = r0
        L67:
            r13.<init>(r12)     // Catch: java.lang.Throwable -> L7d
            java.lang.String r12 = "proxy"
            boolean r8 = r13.optBoolean(r12, r8)     // Catch: java.lang.Throwable -> L7d
            if (r8 == 0) goto L77
            java.lang.String r4 = com.minis.tingshu.ProxyServer.register(r4, r9, r13)     // Catch: java.lang.Throwable -> L7d
            goto L7b
        L77:
            java.lang.String r0 = r9.toString()     // Catch: java.lang.Throwable -> L7d
        L7b:
            r8 = r4
            goto L82
        L7d:
            if (r7 != 0) goto L80
            r7 = r0
        L80:
            r8 = r4
            r0 = r7
        L82:
            com.minis.tingshu.MainActivity r7 = r3.act
            float r13 = (float) r10
            r9 = r5
            r10 = r6
            r11 = r0
            r12 = r2
            com.minis.tingshu.PlayerService.cmdPlay(r7, r8, r9, r10, r11, r12, r13, r14)
        L8c:
            return
        */
        throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.Bridge.play(java.lang.String, java.lang.String, java.lang.String, java.lang.String, double, double, java.lang.String, double):void");
    }

    @JavascriptInterface
    public void ctl(String str, double d) {
        PlayerService.log("JS ctl " + str + " " + d);
        PlayerService.cmd(this.act, str, d);
    }

    @JavascriptInterface
    public void prefetch(final String str, final String str2) {
        if (str == null || str.length() == 0) {
            return;
        }
        this.bgPool.execute(new Runnable() { // from class: com.minis.tingshu.Bridge.3
            /* JADX WARN: Removed duplicated region for block: B:28:0x0050 A[Catch: all -> 0x00a0, TRY_LEAVE, TryCatch #0 {all -> 0x00a0, blocks: (B:19:0x0022, B:21:0x0037, B:24:0x003e, B:25:0x0043, B:26:0x004a, B:28:0x0050, B:36:0x005e, B:39:0x006e, B:41:0x0074, B:43:0x0076), top: B:18:0x0022 }] */
            /* JADX WARN: Removed duplicated region for block: B:45:0x009c A[Catch: all -> 0x00bd, TRY_ENTER, TRY_LEAVE, TryCatch #5 {all -> 0x00bd, blocks: (B:45:0x009c, B:59:0x00ba), top: B:3:0x0005 }] */
            /* JADX WARN: Removed duplicated region for block: B:50:? A[RETURN, SYNTHETIC] */
            /* JADX WARN: Removed duplicated region for block: B:59:0x00ba A[Catch: all -> 0x00bd, TRY_ENTER, TRY_LEAVE, TryCatch #5 {all -> 0x00bd, blocks: (B:45:0x009c, B:59:0x00ba), top: B:3:0x0005 }] */
            /* JADX WARN: Removed duplicated region for block: B:60:? A[RETURN, SYNTHETIC] */
            @Override // java.lang.Runnable
            /*
                Code decompiled incorrectly, please refer to instructions dump.
                To view partially-correct add '--show-bad-code' argument
            */
            public void run() {
                /*
                    r6 = this;
                    r0 = 0
                    r1 = r0
                L2:
                    r2 = 25
                    r3 = 0
                    if (r1 >= r2) goto L13
                    boolean r2 = com.minis.tingshu.PlayerService.BUFFERING     // Catch: java.lang.Throwable -> La3
                    if (r2 == 0) goto L13
                    r2 = 200(0xc8, double:9.9E-322)
                    java.lang.Thread.sleep(r2)     // Catch: java.lang.Throwable -> L10
                L10:
                    int r1 = r1 + 1
                    goto L2
                L13:
                    java.net.URL r1 = new java.net.URL     // Catch: java.lang.Throwable -> La3
                    java.lang.String r2 = r2     // Catch: java.lang.Throwable -> La3
                    r1.<init>(r2)     // Catch: java.lang.Throwable -> La3
                    java.net.URLConnection r1 = r1.openConnection()     // Catch: java.lang.Throwable -> La3
                    java.net.HttpURLConnection r1 = (java.net.HttpURLConnection) r1     // Catch: java.lang.Throwable -> La3
                    r2 = 8000(0x1f40, float:1.121E-41)
                    r1.setConnectTimeout(r2)     // Catch: java.lang.Throwable -> La0
                    r2 = 10000(0x2710, float:1.4013E-41)
                    r1.setReadTimeout(r2)     // Catch: java.lang.Throwable -> La0
                    java.lang.String r2 = "Range"
                    java.lang.String r3 = "bytes=0-65535"
                    r1.setRequestProperty(r2, r3)     // Catch: java.lang.Throwable -> La0
                    org.json.JSONObject r2 = new org.json.JSONObject     // Catch: java.lang.Throwable -> La0
                    java.lang.String r3 = r3     // Catch: java.lang.Throwable -> La0
                    if (r3 == 0) goto L41
                    int r3 = r3.length()     // Catch: java.lang.Throwable -> La0
                    if (r3 != 0) goto L3e
                    goto L41
                L3e:
                    java.lang.String r3 = r3     // Catch: java.lang.Throwable -> La0
                    goto L43
                L41:
                    java.lang.String r3 = "{}"
                L43:
                    r2.<init>(r3)     // Catch: java.lang.Throwable -> La0
                    java.util.Iterator r3 = r2.keys()     // Catch: java.lang.Throwable -> La0
                L4a:
                    boolean r4 = r3.hasNext()     // Catch: java.lang.Throwable -> La0
                    if (r4 == 0) goto L5e
                    java.lang.Object r4 = r3.next()     // Catch: java.lang.Throwable -> La0
                    java.lang.String r4 = (java.lang.String) r4     // Catch: java.lang.Throwable -> La0
                    java.lang.String r5 = r2.optString(r4)     // Catch: java.lang.Throwable -> L4a
                    r1.setRequestProperty(r4, r5)     // Catch: java.lang.Throwable -> L4a
                    goto L4a
                L5e:
                    int r2 = r1.getResponseCode()     // Catch: java.lang.Throwable -> La0
                    java.io.InputStream r3 = r1.getInputStream()     // Catch: java.lang.Throwable -> La0
                    r4 = 8192(0x2000, float:1.148E-41)
                    byte[] r4 = new byte[r4]     // Catch: java.lang.Throwable -> La0
                L6a:
                    r5 = 65536(0x10000, float:9.1835E-41)
                    if (r0 >= r5) goto L76
                    int r5 = r3.read(r4)     // Catch: java.lang.Throwable -> La0
                    if (r5 <= 0) goto L76
                    int r0 = r0 + r5
                    goto L6a
                L76:
                    r3.close()     // Catch: java.lang.Throwable -> La0
                    java.lang.StringBuilder r3 = new java.lang.StringBuilder     // Catch: java.lang.Throwable -> La0
                    r3.<init>()     // Catch: java.lang.Throwable -> La0
                    java.lang.String r4 = "prefetch "
                    r3.append(r4)     // Catch: java.lang.Throwable -> La0
                    r3.append(r2)     // Catch: java.lang.Throwable -> La0
                    java.lang.String r2 = " "
                    r3.append(r2)     // Catch: java.lang.Throwable -> La0
                    r3.append(r0)     // Catch: java.lang.Throwable -> La0
                    java.lang.String r0 = "B"
                    r3.append(r0)     // Catch: java.lang.Throwable -> La0
                    java.lang.String r0 = r3.toString()     // Catch: java.lang.Throwable -> La0
                    com.minis.tingshu.PlayerService.log(r0)     // Catch: java.lang.Throwable -> La0
                    if (r1 == 0) goto Lbd
                    r1.disconnect()     // Catch: java.lang.Throwable -> Lbd
                    goto Lbd
                La0:
                    r0 = move-exception
                    r3 = r1
                    goto La4
                La3:
                    r0 = move-exception
                La4:
                    java.lang.StringBuilder r1 = new java.lang.StringBuilder     // Catch: java.lang.Throwable -> Lbe
                    r1.<init>()     // Catch: java.lang.Throwable -> Lbe
                    java.lang.String r2 = "prefetch fail "
                    r1.append(r2)     // Catch: java.lang.Throwable -> Lbe
                    r1.append(r0)     // Catch: java.lang.Throwable -> Lbe
                    java.lang.String r0 = r1.toString()     // Catch: java.lang.Throwable -> Lbe
                    com.minis.tingshu.PlayerService.log(r0)     // Catch: java.lang.Throwable -> Lbe
                    if (r3 == 0) goto Lbd
                    r3.disconnect()     // Catch: java.lang.Throwable -> Lbd
                Lbd:
                    return
                Lbe:
                    r0 = move-exception
                    if (r3 == 0) goto Lc4
                    r3.disconnect()     // Catch: java.lang.Throwable -> Lc4
                Lc4:
                    throw r0
                */
                throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.Bridge.AnonymousClass3.run():void");
            }
        });
    }

    @JavascriptInterface
    public String savedPos(String str, String str2) {
        return PlayerService.readProgress(this.act, str, str2);
    }

    @JavascriptInterface
    public void saveQueue(String str) {
        try {
            PlayerService.saveQueue(str);
        } catch (Throwable unused) {
        }
    }

    @JavascriptInterface
    public String queue() {
        return PlayerService.queueJson();
    }

    @JavascriptInterface
    public void theme(final boolean z) {
        this.act.runOnUiThread(new Runnable() { // from class: com.minis.tingshu.Bridge.4
            @Override // java.lang.Runnable
            public void run() {
                int parseColor = Color.parseColor(z ? "#111914" : "#f4f3ed");
                Window window = Bridge.this.act.getWindow();
                window.addFlags(Integer.MIN_VALUE);
                window.setStatusBarColor(parseColor);
                if (Build.VERSION.SDK_INT >= 26) {
                    window.setNavigationBarColor(parseColor);
                }
                View decorView = window.getDecorView();
                int systemUiVisibility = decorView.getSystemUiVisibility();
                int i = Build.VERSION.SDK_INT >= 26 ? 8208 : 8192;
                decorView.setSystemUiVisibility(z ? systemUiVisibility & (~i) : systemUiVisibility | i);
            }
        });
    }

    @JavascriptInterface
    public void warm(final String str, final String str2, final String str3, final String str4) {
        if (str == null || str.length() == 0) {
            return;
        }
        this.bgPool.execute(new Runnable() { // from class: com.minis.tingshu.Bridge.5
            /* JADX WARN: Can't wrap try/catch for region: R(14:0|1|(2:2|3)|(9:8|9|(2:12|10)|13|14|15|16|17|(3:41|42|43)(6:19|(6:25|26|27|29|30|20)|33|34|35|36))|63|9|(1:10)|13|14|15|16|17|(0)(0)|(1:(0))) */
            /* JADX WARN: Code restructure failed: missing block: B:47:0x00ca, code lost:
            
                r1 = th;
             */
            /* JADX WARN: Code restructure failed: missing block: B:48:0x00cb, code lost:
            
                r0 = r3;
             */
            /* JADX WARN: Code restructure failed: missing block: B:50:0x00ce, code lost:
            
                com.minis.tingshu.PlayerService.log("warm fail " + r1);
             */
            /* JADX WARN: Code restructure failed: missing block: B:51:0x00e2, code lost:
            
                if (r0 != null) goto L37;
             */
            /* JADX WARN: Code restructure failed: missing block: B:52:0x00e4, code lost:
            
                r0.close();
             */
            /* JADX WARN: Code restructure failed: missing block: B:53:?, code lost:
            
                return;
             */
            /* JADX WARN: Code restructure failed: missing block: B:55:0x00e8, code lost:
            
                r1 = move-exception;
             */
            /* JADX WARN: Code restructure failed: missing block: B:56:0x00e9, code lost:
            
                if (r0 != null) goto L59;
             */
            /* JADX WARN: Code restructure failed: missing block: B:57:0x00ee, code lost:
            
                throw r1;
             */
            /* JADX WARN: Code restructure failed: missing block: B:59:0x00eb, code lost:
            
                r0.close();
             */
            /* JADX WARN: Removed duplicated region for block: B:12:0x0025 A[Catch: all -> 0x00cd, LOOP:0: B:10:0x001f->B:12:0x0025, LOOP_END, TryCatch #5 {all -> 0x00cd, blocks: (B:3:0x0001, B:5:0x000c, B:8:0x0013, B:9:0x0018, B:10:0x001f, B:12:0x0025, B:14:0x0033), top: B:2:0x0001 }] */
            /* JADX WARN: Removed duplicated region for block: B:19:0x0056 A[Catch: all -> 0x00ca, TRY_ENTER, TryCatch #4 {all -> 0x00ca, blocks: (B:16:0x0048, B:19:0x0056, B:20:0x0090, B:22:0x0098, B:33:0x00a6), top: B:15:0x0048 }] */
            /* JADX WARN: Removed duplicated region for block: B:41:0x0052 A[EXC_TOP_SPLITTER, SYNTHETIC] */
            @Override // java.lang.Runnable
            /*
                Code decompiled incorrectly, please refer to instructions dump.
                To view partially-correct add '--show-bad-code' argument
            */
            public void run() {
                /*
                    r8 = this;
                    r0 = 0
                    java.util.HashMap r1 = new java.util.HashMap     // Catch: java.lang.Throwable -> Lcd
                    r1.<init>()     // Catch: java.lang.Throwable -> Lcd
                    org.json.JSONObject r2 = new org.json.JSONObject     // Catch: java.lang.Throwable -> Lcd
                    java.lang.String r3 = r2     // Catch: java.lang.Throwable -> Lcd
                    if (r3 == 0) goto L16
                    int r3 = r3.length()     // Catch: java.lang.Throwable -> Lcd
                    if (r3 != 0) goto L13
                    goto L16
                L13:
                    java.lang.String r3 = r2     // Catch: java.lang.Throwable -> Lcd
                    goto L18
                L16:
                    java.lang.String r3 = "{}"
                L18:
                    r2.<init>(r3)     // Catch: java.lang.Throwable -> Lcd
                    java.util.Iterator r3 = r2.keys()     // Catch: java.lang.Throwable -> Lcd
                L1f:
                    boolean r4 = r3.hasNext()     // Catch: java.lang.Throwable -> Lcd
                    if (r4 == 0) goto L33
                    java.lang.Object r4 = r3.next()     // Catch: java.lang.Throwable -> Lcd
                    java.lang.String r4 = (java.lang.String) r4     // Catch: java.lang.Throwable -> Lcd
                    java.lang.String r5 = r2.optString(r4)     // Catch: java.lang.Throwable -> Lcd
                    r1.put(r4, r5)     // Catch: java.lang.Throwable -> Lcd
                    goto L1f
                L33:
                    com.minis.tingshu.Bridge r2 = com.minis.tingshu.Bridge.this     // Catch: java.lang.Throwable -> Lcd
                    com.minis.tingshu.MainActivity r2 = com.minis.tingshu.Bridge.access$300(r2)     // Catch: java.lang.Throwable -> Lcd
                    java.lang.String r3 = r3     // Catch: java.lang.Throwable -> Lcd
                    java.lang.String r4 = r4     // Catch: java.lang.Throwable -> Lcd
                    java.io.File r2 = com.minis.tingshu.PlayerService.cacheFileFor(r2, r3, r4)     // Catch: java.lang.Throwable -> Lcd
                    com.minis.tingshu.NetSource r3 = new com.minis.tingshu.NetSource     // Catch: java.lang.Throwable -> Lcd
                    java.lang.String r4 = r5     // Catch: java.lang.Throwable -> Lcd
                    r3.<init>(r4, r1, r2)     // Catch: java.lang.Throwable -> Lcd
                    long r0 = r3.getSize()     // Catch: java.lang.Throwable -> Lca
                    r4 = 0
                    int r2 = (r0 > r4 ? 1 : (r0 == r4 ? 0 : -1))
                    if (r2 > 0) goto L56
                    r3.close()     // Catch: java.lang.Throwable -> L55
                L55:
                    return
                L56:
                    java.lang.StringBuilder r2 = new java.lang.StringBuilder     // Catch: java.lang.Throwable -> Lca
                    r2.<init>()     // Catch: java.lang.Throwable -> Lca
                    java.lang.String r4 = "warm 开始 "
                    r2.append(r4)     // Catch: java.lang.Throwable -> Lca
                    java.lang.String r4 = r3     // Catch: java.lang.Throwable -> Lca
                    int r5 = r4.length()     // Catch: java.lang.Throwable -> Lca
                    r6 = 12
                    int r5 = java.lang.Math.min(r6, r5)     // Catch: java.lang.Throwable -> Lca
                    r6 = 0
                    java.lang.String r4 = r4.substring(r6, r5)     // Catch: java.lang.Throwable -> Lca
                    r2.append(r4)     // Catch: java.lang.Throwable -> Lca
                    java.lang.String r4 = " "
                    r2.append(r4)     // Catch: java.lang.Throwable -> Lca
                    r2.append(r0)     // Catch: java.lang.Throwable -> Lca
                    java.lang.String r4 = "B"
                    r2.append(r4)     // Catch: java.lang.Throwable -> Lca
                    java.lang.String r2 = r2.toString()     // Catch: java.lang.Throwable -> Lca
                    com.minis.tingshu.PlayerService.log(r2)     // Catch: java.lang.Throwable -> Lca
                    long r4 = java.lang.System.currentTimeMillis()     // Catch: java.lang.Throwable -> Lca
                    r6 = 180000(0x2bf20, double:8.8932E-319)
                    long r4 = r4 + r6
                L90:
                    long r6 = r3.buffered()     // Catch: java.lang.Throwable -> Lca
                    int r2 = (r6 > r0 ? 1 : (r6 == r0 ? 0 : -1))
                    if (r2 >= 0) goto La6
                    long r6 = java.lang.System.currentTimeMillis()     // Catch: java.lang.Throwable -> Lca
                    int r2 = (r6 > r4 ? 1 : (r6 == r4 ? 0 : -1))
                    if (r2 >= 0) goto La6
                    r6 = 500(0x1f4, double:2.47E-321)
                    java.lang.Thread.sleep(r6)     // Catch: java.lang.Throwable -> L90
                    goto L90
                La6:
                    java.lang.StringBuilder r2 = new java.lang.StringBuilder     // Catch: java.lang.Throwable -> Lca
                    r2.<init>()     // Catch: java.lang.Throwable -> Lca
                    java.lang.String r4 = "warm 完成 "
                    r2.append(r4)     // Catch: java.lang.Throwable -> Lca
                    long r4 = r3.buffered()     // Catch: java.lang.Throwable -> Lca
                    r2.append(r4)     // Catch: java.lang.Throwable -> Lca
                    java.lang.String r4 = "/"
                    r2.append(r4)     // Catch: java.lang.Throwable -> Lca
                    r2.append(r0)     // Catch: java.lang.Throwable -> Lca
                    java.lang.String r0 = r2.toString()     // Catch: java.lang.Throwable -> Lca
                    com.minis.tingshu.PlayerService.log(r0)     // Catch: java.lang.Throwable -> Lca
                    r3.close()     // Catch: java.lang.Throwable -> Le7
                    goto Le7
                Lca:
                    r1 = move-exception
                    r0 = r3
                    goto Lce
                Lcd:
                    r1 = move-exception
                Lce:
                    java.lang.StringBuilder r2 = new java.lang.StringBuilder     // Catch: java.lang.Throwable -> Le8
                    r2.<init>()     // Catch: java.lang.Throwable -> Le8
                    java.lang.String r3 = "warm fail "
                    r2.append(r3)     // Catch: java.lang.Throwable -> Le8
                    r2.append(r1)     // Catch: java.lang.Throwable -> Le8
                    java.lang.String r1 = r2.toString()     // Catch: java.lang.Throwable -> Le8
                    com.minis.tingshu.PlayerService.log(r1)     // Catch: java.lang.Throwable -> Le8
                    if (r0 == 0) goto Le7
                    r0.close()     // Catch: java.lang.Throwable -> Le7
                Le7:
                    return
                Le8:
                    r1 = move-exception
                    if (r0 == 0) goto Lee
                    r0.close()     // Catch: java.lang.Throwable -> Lee
                Lee:
                    throw r1
                */
                throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.Bridge.AnonymousClass5.run():void");
            }
        });
    }

    @JavascriptInterface
    public void requestIgnoreBattery() {
        this.ui.post(new Runnable() { // from class: com.minis.tingshu.Bridge.6
            @Override // java.lang.Runnable
            public void run() {
                try {
                    try {
                        Intent intent = new Intent("android.settings.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS");
                        intent.setData(Uri.parse("package:" + Bridge.this.act.getPackageName()));
                        Bridge.this.act.startActivity(intent);
                    } catch (Throwable unused) {
                    }
                } catch (Throwable unused2) {
                    Bridge.this.act.startActivity(new Intent("android.settings.IGNORE_BATTERY_OPTIMIZATION_SETTINGS"));
                }
            }
        });
    }

    @JavascriptInterface
    public void setCover(String str) {
        if (str == null) {
            str = "";
        }
        PlayerService.setCover(str);
    }

    @JavascriptInterface
    public void meta(String str, String str2) {
        PlayerService.setMeta(str, str2);
    }

    @JavascriptInterface
    public String state() {
        return PlayerService.stateJson();
    }

    @JavascriptInterface
    public void toast(final String str) {
        this.ui.post(new Runnable() { // from class: com.minis.tingshu.Bridge.7
            @Override // java.lang.Runnable
            public void run() {
                try {
                    Toast.makeText(Bridge.this.act, str, 0).show();
                } catch (Throwable unused) {
                }
            }
        });
    }

    @JavascriptInterface
    public void screenOn(final boolean z) {
        this.ui.post(new Runnable() { // from class: com.minis.tingshu.Bridge.8
            @Override // java.lang.Runnable
            public void run() {
                Bridge.this.act.setScreenOn(z);
            }
        });
    }

    @JavascriptInterface
    public String diag() {
        return PlayerService.dumpLog();
    }

    @JavascriptInterface
    public void copyDiag(final String str) {
        this.ui.post(new Runnable() { // from class: com.minis.tingshu.Bridge.9
            @Override // java.lang.Runnable
            public void run() {
                try {
                    ((ClipboardManager) Bridge.this.act.getSystemService("clipboard")).setPrimaryClip(ClipData.newPlainText("tingshu-diag", str));
                } catch (Throwable unused) {
                }
            }
        });
    }

    @JavascriptInterface
    public String info() {
        String str;
        try {
            str = this.act.getPackageManager().getPackageInfo(this.act.getPackageName(), 0).versionName;
        } catch (Throwable unused) {
            str = "?";
        }
        return "{\"pkg\":\"com.minis.tingshu\",\"ver\":\"" + str + "\"}";
    }
}
