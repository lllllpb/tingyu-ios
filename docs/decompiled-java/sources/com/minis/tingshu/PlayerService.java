package com.minis.tingshu;

import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.media.MediaMetadata;
import android.media.MediaPlayer;
import android.media.PlaybackParams;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.SystemClock;
import android.util.AtomicFile;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.security.MessageDigest;
import java.text.SimpleDateFormat;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.Date;
import java.util.HashMap;
import java.util.Iterator;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONArray;
import org.json.JSONObject;

/* loaded from: classes.dex */
public class PlayerService extends Service {
    private static final String CH_ID = "ts_playback";
    private static final int NID = 101;
    public static Context appCtx;
    private static PlayerService inst;
    private AudioFocusRequest afr;
    private AudioManager am;
    private MediaPlayer mp;
    private MediaSession session;
    private Runnable sleepTask;
    private static final ArrayDeque<String> LOG = new ArrayDeque<String>() { // from class: com.minis.tingshu.PlayerService.1
        @Override // java.util.ArrayDeque, java.util.AbstractCollection, java.util.Collection, java.util.Deque, java.util.Queue
        public boolean add(String str) {
            if (size() >= 250) {
                removeFirst();
            }
            return super.add((AnonymousClass1) str);
        }
    };
    static volatile boolean BUFFERING = false;
    private final Handler h = new Handler(Looper.getMainLooper());
    private String title = "";
    private String sub = "";
    private float speed = 1.0f;
    private int wantSeekSec = 0;
    private boolean prepared = false;
    private boolean userPaused = false;
    private String err = "";
    private long lastErrAt = 0;
    private String curUrl = "";
    private Map<String, String> curHeaders = new HashMap();
    private NetSource src = null;
    private boolean pausedByFocus = false;
    private long pauseAt = 0;
    private boolean preferDirect = false;
    private int playToken = 0;
    private String lastKey = "";
    private Bitmap art = null;
    private String artUrl = "";
    private final ExecutorService artPool = Executors.newSingleThreadExecutor();
    private int outroSec = 0;
    private boolean outroArmed = true;
    private long lastOutroLog = 0;
    private boolean outroFired = false;
    private int introTries = 0;
    private final Runnable introCheck = new Runnable() { // from class: com.minis.tingshu.PlayerService.12
        @Override // java.lang.Runnable
        public void run() {
            try {
                if (PlayerService.this.mp != null && PlayerService.this.wantSeekSec > 0) {
                    int currentPosition = PlayerService.this.mp.getCurrentPosition();
                    int i = PlayerService.this.wantSeekSec * 1000;
                    if (currentPosition < i - 1500 && PlayerService.this.introTries < 3) {
                        PlayerService.access$2508(PlayerService.this);
                        PlayerService.log("introCheck pos=" + currentPosition + " < target=" + i + " → seek again #" + PlayerService.this.introTries);
                        PlayerService.this.mp.seekTo(i);
                        PlayerService.this.h.postDelayed(this, 800L);
                    } else {
                        PlayerService.log("introCheck ok pos=" + currentPosition + " target=" + i);
                    }
                }
            } catch (Throwable unused) {
            }
        }
    };
    private final Runnable posTick = new Runnable() { // from class: com.minis.tingshu.PlayerService.13
        @Override // java.lang.Runnable
        public void run() {
            try {
                if (PlayerService.this.mp != null && PlayerService.this.mp.isPlaying()) {
                    PlayerService.this.saveProgress();
                }
            } catch (Throwable unused) {
            }
            PlayerService.this.h.postDelayed(this, 1000L);
        }
    };
    private final Runnable outroTick = new Runnable() { // from class: com.minis.tingshu.PlayerService.14
        @Override // java.lang.Runnable
        public void run() {
            try {
                if (PlayerService.this.mp != null && PlayerService.this.outroSec > 0 && !PlayerService.this.outroFired && PlayerService.this.outroArmed) {
                    int duration = PlayerService.this.mp.getDuration();
                    int currentPosition = PlayerService.this.mp.getCurrentPosition();
                    long elapsedRealtime = SystemClock.elapsedRealtime();
                    if (elapsedRealtime - PlayerService.this.lastOutroLog > 5000) {
                        PlayerService.this.lastOutroLog = elapsedRealtime;
                        PlayerService.log("tick pos=" + currentPosition + " dur=" + duration + " line=" + (duration - (PlayerService.this.outroSec * 1000)) + " playing=" + PlayerService.this.mp.isPlaying());
                    }
                    if (duration > 0 && currentPosition >= duration - (PlayerService.this.outroSec * 1000)) {
                        PlayerService.log("OUTRO hit pos=" + currentPosition + " dur=" + duration + " outro=" + PlayerService.this.outroSec);
                        final int i = PlayerService.this.playToken;
                        if (PlayerService.this.mp.isPlaying()) {
                            PlayerService.this.outroFired = true;
                            try {
                                PlayerService.this.mp.pause();
                            } catch (Throwable unused) {
                            }
                            if (PlayerService.this.stopAfterEpisode) {
                                PlayerService.this.stopAfterEpisode = false;
                                PlayerService.access$304(PlayerService.this);
                                PlayerService.this.doPause(true);
                                PlayerService.fire("slept");
                                return;
                            }
                            PlayerService.fire2("outro", "sec", String.valueOf(PlayerService.this.outroSec));
                            PlayerService.this.h.postDelayed(new Runnable() { // from class: com.minis.tingshu.PlayerService.14.1
                                @Override // java.lang.Runnable
                                public void run() {
                                    if (PlayerService.this.playToken != i) {
                                        return;
                                    }
                                    PlayerService.log("网页没接手(outro)，原生续播");
                                    PlayerService.this.nativeAdvance();
                                }
                            }, 6000L);
                            return;
                        }
                    }
                }
            } catch (Throwable unused2) {
            }
            if (PlayerService.this.mp == null || PlayerService.this.outroSec <= 0 || PlayerService.this.outroFired || !PlayerService.this.outroArmed) {
                return;
            }
            PlayerService.this.h.postDelayed(this, 600L);
        }
    };
    private boolean stopAfterEpisode = false;
    private int sleepGeneration = 0;
    private int advanceToken = 0;

    @Override // android.app.Service
    public IBinder onBind(Intent intent) {
        return null;
    }

    static /* synthetic */ int access$2508(PlayerService playerService) {
        int i = playerService.introTries;
        playerService.introTries = i + 1;
        return i;
    }

    static /* synthetic */ int access$304(PlayerService playerService) {
        int i = playerService.advanceToken + 1;
        playerService.advanceToken = i;
        return i;
    }

    static void log(String str) {
        SimpleDateFormat simpleDateFormat = new SimpleDateFormat("HH:mm:ss", Locale.US);
        LOG.add(simpleDateFormat.format(new Date()) + " " + str);
    }

    public static String dumpLog() {
        StringBuilder sb = new StringBuilder();
        PlayerService playerService = inst;
        if (playerService != null) {
            try {
                sb.append("state: playing=");
                MediaPlayer mediaPlayer = playerService.mp;
                sb.append(mediaPlayer != null && mediaPlayer.isPlaying());
                sb.append(" prepared=");
                sb.append(playerService.prepared);
                sb.append(" pos=");
                MediaPlayer mediaPlayer2 = playerService.mp;
                int i = -1;
                sb.append(mediaPlayer2 == null ? -1 : mediaPlayer2.getCurrentPosition());
                sb.append(" dur=");
                MediaPlayer mediaPlayer3 = playerService.mp;
                if (mediaPlayer3 != null) {
                    i = mediaPlayer3.getDuration();
                }
                sb.append(i);
                sb.append(" speed=");
                sb.append(playerService.speed);
                sb.append(" outro=");
                sb.append(playerService.outroSec);
                sb.append(" outroFired=");
                sb.append(playerService.outroFired);
                sb.append("\n");
            } catch (Throwable unused) {
            }
        } else {
            sb.append("state: service not running\n");
        }
        Iterator<String> it = LOG.iterator();
        while (it.hasNext()) {
            sb.append(it.next());
            sb.append('\n');
        }
        return sb.toString();
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void reportError(String str, int i, int i2) {
        String str2;
        boolean z = false;
        try {
            MediaPlayer mediaPlayer = this.mp;
            if (mediaPlayer != null) {
                if (mediaPlayer.isPlaying()) {
                    z = true;
                }
            }
        } catch (Throwable unused) {
        }
        String str3 = "";
        if (z) {
            this.err = "";
            return;
        }
        long elapsedRealtime = SystemClock.elapsedRealtime();
        if (elapsedRealtime - this.lastErrAt < 4000) {
            return;
        }
        this.lastErrAt = elapsedRealtime;
        StringBuilder sb = new StringBuilder("播放出错 (");
        sb.append(str);
        if (i != 0) {
            str2 = "/" + i;
        } else {
            str2 = "";
        }
        sb.append(str2);
        if (i2 != 0) {
            str3 = "/" + i2;
        }
        sb.append(str3);
        sb.append(")");
        String sb2 = sb.toString();
        this.err = sb2;
        fire2("error", "msg", sb2);
    }

    public static boolean isPlaying() {
        MediaPlayer mediaPlayer;
        PlayerService playerService = inst;
        if (playerService != null && (mediaPlayer = playerService.mp) != null) {
            try {
                return mediaPlayer.isPlaying();
            } catch (Throwable unused) {
            }
        }
        return false;
    }

    /* JADX WARN: Removed duplicated region for block: B:19:0x006e  */
    /* JADX WARN: Removed duplicated region for block: B:22:0x0088  */
    /* JADX WARN: Removed duplicated region for block: B:25:0x00a2 A[Catch: all -> 0x00ac, TryCatch #2 {all -> 0x00ac, blocks: (B:4:0x001c, B:17:0x005a, B:20:0x0073, B:23:0x008b, B:25:0x00a2, B:26:0x00a9, B:30:0x0089, B:31:0x0071), top: B:2:0x001a }] */
    /* JADX WARN: Removed duplicated region for block: B:29:0x00a7  */
    /* JADX WARN: Removed duplicated region for block: B:30:0x0089 A[Catch: all -> 0x00ac, TryCatch #2 {all -> 0x00ac, blocks: (B:4:0x001c, B:17:0x005a, B:20:0x0073, B:23:0x008b, B:25:0x00a2, B:26:0x00a9, B:30:0x0089, B:31:0x0071), top: B:2:0x001a }] */
    /* JADX WARN: Removed duplicated region for block: B:31:0x0071 A[Catch: all -> 0x00ac, TryCatch #2 {all -> 0x00ac, blocks: (B:4:0x001c, B:17:0x005a, B:20:0x0073, B:23:0x008b, B:25:0x00a2, B:26:0x00a9, B:30:0x0089, B:31:0x0071), top: B:2:0x001a }] */
    /*
        Code decompiled incorrectly, please refer to instructions dump.
        To view partially-correct add '--show-bad-code' argument
    */
    public static java.lang.String stateJson() {
        /*
            com.minis.tingshu.PlayerService r0 = com.minis.tingshu.PlayerService.inst
            org.json.JSONObject r1 = new org.json.JSONObject
            r1.<init>()
            java.lang.String r2 = "err"
            java.lang.String r3 = "sub"
            java.lang.String r4 = "title"
            java.lang.String r5 = "speed"
            java.lang.String r6 = "dur"
            java.lang.String r7 = "pos"
            java.lang.String r8 = "ready"
            java.lang.String r9 = "playing"
            java.lang.String r10 = ""
            r11 = 0
            if (r0 != 0) goto L3a
            r1.put(r9, r11)     // Catch: java.lang.Throwable -> Lac
            r1.put(r8, r11)     // Catch: java.lang.Throwable -> Lac
            r1.put(r7, r11)     // Catch: java.lang.Throwable -> Lac
            r1.put(r6, r11)     // Catch: java.lang.Throwable -> Lac
            r0 = 1
            r1.put(r5, r0)     // Catch: java.lang.Throwable -> Lac
            r1.put(r4, r10)     // Catch: java.lang.Throwable -> Lac
            r1.put(r3, r10)     // Catch: java.lang.Throwable -> Lac
            r1.put(r2, r10)     // Catch: java.lang.Throwable -> Lac
            java.lang.String r0 = r1.toString()     // Catch: java.lang.Throwable -> Lac
            return r0
        L3a:
            android.media.MediaPlayer r12 = r0.mp     // Catch: java.lang.Throwable -> L57
            if (r12 == 0) goto L54
            boolean r12 = r12.isPlaying()     // Catch: java.lang.Throwable -> L57
            android.media.MediaPlayer r13 = r0.mp     // Catch: java.lang.Throwable -> L52
            int r13 = r13.getCurrentPosition()     // Catch: java.lang.Throwable -> L52
            android.media.MediaPlayer r14 = r0.mp     // Catch: java.lang.Throwable -> L4e
            int r11 = r14.getDuration()     // Catch: java.lang.Throwable -> L4e
        L4e:
            r15 = r12
            r12 = r11
            r11 = r15
            goto L5a
        L52:
            r13 = r11
            goto L4e
        L54:
            r12 = r11
            r13 = r12
            goto L5a
        L57:
            r12 = r11
            r13 = r12
            goto L4e
        L5a:
            r1.put(r9, r11)     // Catch: java.lang.Throwable -> Lac
            boolean r9 = r0.prepared     // Catch: java.lang.Throwable -> Lac
            r1.put(r8, r9)     // Catch: java.lang.Throwable -> Lac
            double r8 = (double) r13     // Catch: java.lang.Throwable -> Lac
            r13 = 4652007308841189376(0x408f400000000000, double:1000.0)
            double r8 = r8 / r13
            r1.put(r7, r8)     // Catch: java.lang.Throwable -> Lac
            if (r12 > 0) goto L71
            r7 = 0
            goto L73
        L71:
            double r7 = (double) r12     // Catch: java.lang.Throwable -> Lac
            double r7 = r7 / r13
        L73:
            r1.put(r6, r7)     // Catch: java.lang.Throwable -> Lac
            float r6 = r0.speed     // Catch: java.lang.Throwable -> Lac
            double r6 = (double) r6     // Catch: java.lang.Throwable -> Lac
            r1.put(r5, r6)     // Catch: java.lang.Throwable -> Lac
            java.lang.String r5 = r0.title     // Catch: java.lang.Throwable -> Lac
            r1.put(r4, r5)     // Catch: java.lang.Throwable -> Lac
            java.lang.String r4 = r0.sub     // Catch: java.lang.Throwable -> Lac
            r1.put(r3, r4)     // Catch: java.lang.Throwable -> Lac
            if (r11 == 0) goto L89
            goto L8b
        L89:
            java.lang.String r10 = r0.err     // Catch: java.lang.Throwable -> Lac
        L8b:
            r1.put(r2, r10)     // Catch: java.lang.Throwable -> Lac
            java.lang.String r2 = "outro"
            int r3 = r0.outroSec     // Catch: java.lang.Throwable -> Lac
            r1.put(r2, r3)     // Catch: java.lang.Throwable -> Lac
            java.lang.String r2 = "prep"
            boolean r3 = r0.prepared     // Catch: java.lang.Throwable -> Lac
            r1.put(r2, r3)     // Catch: java.lang.Throwable -> Lac
            java.lang.String r2 = "buf"
            com.minis.tingshu.NetSource r0 = r0.src     // Catch: java.lang.Throwable -> Lac
            if (r0 == 0) goto La7
            long r3 = r0.buffered()     // Catch: java.lang.Throwable -> Lac
            goto La9
        La7:
            r3 = 0
        La9:
            r1.put(r2, r3)     // Catch: java.lang.Throwable -> Lac
        Lac:
            java.lang.String r0 = r1.toString()
            return r0
        */
        throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.PlayerService.stateJson():java.lang.String");
    }

    public static void cmdPlay(Context context, String str, String str2, String str3, String str4, int i, float f, int i2) {
        try {
            Intent intent = new Intent(context, (Class<?>) PlayerService.class);
            intent.setAction("PLAY");
            intent.putExtra("url", str);
            intent.putExtra("title", str2);
            intent.putExtra("sub", str3);
            intent.putExtra("headers", str4);
            intent.putExtra("pos", i);
            intent.putExtra("speed", f);
            intent.putExtra("outro", i2);
            if (Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(intent);
            } else {
                context.startService(intent);
            }
        } catch (Throwable unused) {
        }
    }

    private String posKey() {
        return "p_" + staticCacheKey(this.title, this.sub);
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void saveProgress() {
        try {
            MediaPlayer mediaPlayer = this.mp;
            if (mediaPlayer != null && this.prepared) {
                int currentPosition = mediaPlayer.getCurrentPosition();
                int duration = this.mp.getDuration();
                if (duration <= 0) {
                    return;
                }
                getSharedPreferences("ts_pos", 0).edit().putString(posKey(), currentPosition + "," + duration + "," + this.title + "\u0001" + this.sub + "\u0001" + System.currentTimeMillis()).apply();
            }
        } catch (Throwable unused) {
        }
    }

    public static String readProgress(Context context, String str, String str2) {
        try {
            SharedPreferences sharedPreferences = context.getSharedPreferences("ts_pos", 0);
            String string = sharedPreferences.getString("p_" + staticCacheKey(str, str2), null);
            if (string == null) {
                string = sharedPreferences.getString("p_" + staticCacheKey(str, str2) + ".dat", null);
            }
            return string == null ? "" : string;
        } catch (Throwable unused) {
            return "";
        }
    }

    private static String staticCacheKey(String str, String str2) {
        StringBuilder sb = new StringBuilder();
        if (str == null) {
            str = "";
        }
        sb.append(str);
        sb.append("|");
        if (str2 == null) {
            str2 = "";
        }
        sb.append(str2);
        String sb2 = sb.toString();
        try {
            byte[] digest = MessageDigest.getInstance("MD5").digest(sb2.getBytes("UTF-8"));
            StringBuilder sb3 = new StringBuilder();
            for (int i = 0; i < 8; i++) {
                sb3.append(String.format("%02x", Byte.valueOf(digest[i])));
            }
            return sb3.toString();
        } catch (Throwable unused) {
            return String.valueOf(Math.abs(sb2.hashCode()));
        }
    }

    private static File queueFile() {
        return new File(appCtx.getFilesDir(), "queue.json");
    }

    public static synchronized void saveQueue(String str) {
        JSONObject loadQueue;
        synchronized (PlayerService.class) {
            AtomicFile atomicFile = new AtomicFile(queueFile());
            FileOutputStream fileOutputStream = null;
            try {
                JSONObject jSONObject = new JSONObject(str);
                if (!jSONObject.has("items") && (loadQueue = loadQueue()) != null && jSONObject.optString("srcId").equals(loadQueue.optString("srcId")) && jSONObject.optString("dirId").equals(loadQueue.optString("dirId"))) {
                    jSONObject.put("items", loadQueue.optJSONArray("items"));
                }
                fileOutputStream = atomicFile.startWrite();
                fileOutputStream.write(jSONObject.toString().getBytes("UTF-8"));
                atomicFile.finishWrite(fileOutputStream);
            } catch (Throwable th) {
                if (fileOutputStream != null) {
                    atomicFile.failWrite(fileOutputStream);
                }
                log("saveQueue fail " + th);
            }
        }
    }

    public static synchronized String queueJson() {
        synchronized (PlayerService.class) {
            JSONObject loadQueue = loadQueue();
            if (loadQueue == null) {
                return "{}";
            }
            JSONObject jSONObject = new JSONObject();
            try {
                String[] strArr = {"srcId", "folder", "idx", "dirId", "dirPath", "items"};
                for (int i = 0; i < 6; i++) {
                    String str = strArr[i];
                    if (loadQueue.has(str)) {
                        jSONObject.put(str, loadQueue.get(str));
                    }
                }
                return jSONObject.toString();
            } catch (Throwable unused) {
                return "{}";
            }
        }
    }

    private static synchronized JSONObject loadQueue() {
        JSONObject jSONObject;
        synchronized (PlayerService.class) {
            try {
                jSONObject = new JSONObject(new String(new AtomicFile(queueFile()).readFully(), "UTF-8"));
            } catch (Throwable unused) {
                return null;
            }
        }
        return jSONObject;
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void fireAndWatch(String str) {
        if (this.stopAfterEpisode) {
            this.stopAfterEpisode = false;
            this.advanceToken++;
            doPause(true);
            fire("slept");
            return;
        }
        final int i = this.playToken;
        fire(str);
        this.h.postDelayed(new Runnable() { // from class: com.minis.tingshu.PlayerService.2
            @Override // java.lang.Runnable
            public void run() {
                if (PlayerService.this.playToken != i) {
                    return;
                }
                PlayerService.log("网页没接手，原生续播");
                PlayerService.this.nativeAdvance();
            }
        }, 6000L);
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void nativeAdvance() {
        nativeAdvance(1, true);
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void nativeSkip(int i) {
        if (i < 0) {
            try {
                MediaPlayer mediaPlayer = this.mp;
                if (mediaPlayer != null && mediaPlayer.getCurrentPosition() > 5000) {
                    doSeek(0);
                    return;
                }
            } catch (Throwable unused) {
            }
        }
        nativeAdvance(i, false);
    }

    private void nativeAdvance(int i, final boolean z) {
        final JSONObject loadQueue = loadQueue();
        if (loadQueue == null) {
            log("没有队列快照，无法续播");
            return;
        }
        final int i2 = this.playToken;
        final int i3 = this.advanceToken + 1;
        this.advanceToken = i3;
        try {
            int optInt = loadQueue.optInt("idx", 0) + i;
            if (z && "one".equals(loadQueue.optString("loop"))) {
                optInt = loadQueue.optInt("idx", 0);
            }
            JSONArray optJSONArray = loadQueue.optJSONArray("items");
            if (optJSONArray != null && optInt >= 0 && optInt < optJSONArray.length()) {
                final JSONObject jSONObject = optJSONArray.getJSONObject(optInt);
                loadQueue.put("idx", optInt);
                final String optString = loadQueue.optString("provider", "quark");
                final String optString2 = loadQueue.optString("folder", "");
                new Thread(new Runnable() { // from class: com.minis.tingshu.PlayerService.3
                    @Override // java.lang.Runnable
                    public void run() {
                        try {
                            JSONObject jSONObject2 = new JSONObject();
                            jSONObject2.put("provider", optString);
                            if ("webdav".equals(optString)) {
                                jSONObject2.put("base", loadQueue.optString("base"));
                                jSONObject2.put("user", loadQueue.optString("user"));
                                jSONObject2.put("pass", loadQueue.optString("pass"));
                                JSONObject jSONObject3 = jSONObject;
                                jSONObject2.put("path", jSONObject3.optString("path", jSONObject3.optString("id")));
                            } else if ("local".equals(optString)) {
                                jSONObject2.put("treeUri", loadQueue.optString("treeUri"));
                                JSONObject jSONObject4 = jSONObject;
                                jSONObject2.put("documentId", jSONObject4.optString("path", jSONObject4.optString("id")));
                            } else {
                                jSONObject2.put("cookie", loadQueue.optString("cookie"));
                                jSONObject2.put("id", jSONObject.optString("id"));
                            }
                            JSONObject resolve = Api.resolve(jSONObject2);
                            final Intent intent = new Intent(PlayerService.this, (Class<?>) PlayerService.class);
                            intent.setAction("PLAY");
                            intent.putExtra("url", resolve.optString("url"));
                            intent.putExtra("title", jSONObject.optString("name", ""));
                            intent.putExtra("sub", optString2);
                            intent.putExtra("headers", resolve.optJSONObject("headers") == null ? "{}" : resolve.optJSONObject("headers").toString());
                            intent.putExtra("pos", loadQueue.optInt("intro", 0));
                            intent.putExtra("speed", (float) loadQueue.optDouble("speed", 1.0d));
                            intent.putExtra("outro", loadQueue.optInt("outro", PlayerService.this.outroSec));
                            PlayerService.log("原生续播 → " + jSONObject.optString("name", ""));
                            PlayerService.this.h.post(new Runnable() { // from class: com.minis.tingshu.PlayerService.3.1
                                @Override // java.lang.Runnable
                                public void run() {
                                    if (i2 == PlayerService.this.playToken && i3 == PlayerService.this.advanceToken) {
                                        if (z && PlayerService.this.userPaused) {
                                            return;
                                        }
                                        PlayerService.saveQueue(loadQueue.toString());
                                        PlayerService.this.onStartCommand(intent, 0, 1);
                                        PlayerService.fire2("track", "name", jSONObject.optString("name", ""));
                                    }
                                }
                            });
                        } catch (Throwable th) {
                            PlayerService.log("原生续播失败 " + th);
                        }
                    }
                }).start();
                return;
            }
            log("队列到底了");
        } catch (Throwable th) {
            log("nativeAdvance fail " + th);
        }
    }

    public static void setCover(String str) {
        PlayerService playerService = inst;
        if (playerService == null) {
            return;
        }
        playerService.h.post(new AnonymousClass4(str, playerService));
    }

    /* renamed from: com.minis.tingshu.PlayerService$4, reason: invalid class name */
    class AnonymousClass4 implements Runnable {
        final /* synthetic */ PlayerService val$s;
        final /* synthetic */ String val$url;

        AnonymousClass4(String str, PlayerService playerService) {
            this.val$url = str;
            this.val$s = playerService;
        }

        @Override // java.lang.Runnable
        public void run() {
            String str = this.val$url;
            if (str == null || str.length() == 0) {
                this.val$s.artUrl = "";
                this.val$s.art = null;
                this.val$s.updateSession();
                this.val$s.updateNotification();
                return;
            }
            if (this.val$url.equals(this.val$s.artUrl)) {
                return;
            }
            this.val$s.artUrl = this.val$url;
            this.val$s.artPool.execute(new Runnable() { // from class: com.minis.tingshu.PlayerService.4.1
                @Override // java.lang.Runnable
                public void run() {
                    final Bitmap readArt = AnonymousClass4.this.val$s.readArt(AnonymousClass4.this.val$url);
                    if (readArt == null) {
                        return;
                    }
                    AnonymousClass4.this.val$s.h.post(new Runnable() { // from class: com.minis.tingshu.PlayerService.4.1.1
                        @Override // java.lang.Runnable
                        public void run() {
                            if (AnonymousClass4.this.val$url.equals(AnonymousClass4.this.val$s.artUrl)) {
                                AnonymousClass4.this.val$s.art = readArt;
                                AnonymousClass4.this.val$s.updateSession();
                                AnonymousClass4.this.val$s.updateNotification();
                            }
                        }
                    });
                }
            });
        }
    }

    private void pruneArtCache() {
        try {
            File[] listFiles = getCacheDir().listFiles();
            if (listFiles == null) {
                return;
            }
            ArrayList arrayList = new ArrayList();
            for (File file : listFiles) {
                if (file.getName().startsWith("cov_")) {
                    arrayList.add(file);
                }
            }
            if (arrayList.size() <= 24) {
                return;
            }
            Collections.sort(arrayList, new Comparator<File>() { // from class: com.minis.tingshu.PlayerService.5
                @Override // java.util.Comparator
                public int compare(File file2, File file3) {
                    return Long.compare(file2.lastModified(), file3.lastModified());
                }
            });
            for (int i = 0; i < arrayList.size() - 24; i++) {
                ((File) arrayList.get(i)).delete();
            }
        } catch (Throwable unused) {
        }
    }

    /* JADX INFO: Access modifiers changed from: private */
    public Bitmap readArt(String str) {
        byte[] bArr;
        try {
            File file = new File(getCacheDir(), "cov_" + (str.hashCode() & Integer.MAX_VALUE) + ".img");
            if (!file.exists() || file.length() <= 0) {
                bArr = null;
            } else {
                FileInputStream fileInputStream = new FileInputStream(file);
                ByteArrayOutputStream byteArrayOutputStream = new ByteArrayOutputStream();
                byte[] bArr2 = new byte[8192];
                while (true) {
                    int read = fileInputStream.read(bArr2);
                    if (read <= 0) {
                        break;
                    }
                    byteArrayOutputStream.write(bArr2, 0, read);
                }
                fileInputStream.close();
                bArr = byteArrayOutputStream.toByteArray();
            }
            if (bArr == null || bArr.length == 0) {
                HttpURLConnection httpURLConnection = (HttpURLConnection) new URL(str).openConnection();
                httpURLConnection.setConnectTimeout(10000);
                httpURLConnection.setReadTimeout(15000);
                httpURLConnection.setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36");
                InputStream inputStream = httpURLConnection.getInputStream();
                ByteArrayOutputStream byteArrayOutputStream2 = new ByteArrayOutputStream();
                byte[] bArr3 = new byte[8192];
                while (true) {
                    int read2 = inputStream.read(bArr3);
                    if (read2 <= 0) {
                        break;
                    }
                    byteArrayOutputStream2.write(bArr3, 0, read2);
                }
                inputStream.close();
                httpURLConnection.disconnect();
                bArr = byteArrayOutputStream2.toByteArray();
                if (bArr.length > 0) {
                    FileOutputStream fileOutputStream = new FileOutputStream(file);
                    fileOutputStream.write(bArr);
                    fileOutputStream.close();
                    pruneArtCache();
                }
            }
            BitmapFactory.Options options = new BitmapFactory.Options();
            int i = 1;
            options.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(bArr, 0, bArr.length, options);
            while (true) {
                if (options.outWidth / i <= 640 && options.outHeight / i <= 640) {
                    BitmapFactory.Options options2 = new BitmapFactory.Options();
                    options2.inSampleSize = i;
                    return BitmapFactory.decodeByteArray(bArr, 0, bArr.length, options2);
                }
                i *= 2;
            }
        } catch (Throwable th) {
            log("cover fail " + th);
            return null;
        }
    }

    public static void setMeta(String str, String str2) {
        PlayerService playerService = inst;
        if (playerService == null) {
            return;
        }
        if (str == null) {
            str = "";
        }
        playerService.title = str;
        if (str2 == null) {
            str2 = "";
        }
        playerService.sub = str2;
        playerService.updateNotification();
    }

    public static void cmd(Context context, String str, double d) {
        try {
            Intent intent = new Intent(context, (Class<?>) PlayerService.class);
            intent.setAction(str);
            intent.putExtra("v", d);
            context.startService(intent);
        } catch (Throwable unused) {
        }
    }

    /* JADX INFO: Access modifiers changed from: private */
    public static void fire(String str) {
        MainActivity mainActivity = MainActivity.inst;
        if (mainActivity == null) {
            return;
        }
        mainActivity.js("window.onNativeEvent&&window.onNativeEvent({type:" + JSONObject.quote(str) + "})");
    }

    /* JADX INFO: Access modifiers changed from: private */
    public static void fire2(String str, String str2, String str3) {
        MainActivity mainActivity = MainActivity.inst;
        if (mainActivity == null) {
            return;
        }
        mainActivity.js("window.onNativeEvent&&window.onNativeEvent({type:" + JSONObject.quote(str) + "," + str2 + ":" + JSONObject.quote(str3) + "})");
    }

    @Override // android.app.Service
    public void onCreate() {
        super.onCreate();
        inst = this;
        appCtx = getApplicationContext();
        this.am = (AudioManager) getSystemService("audio");
        createChannel();
        setupSession();
    }

    @Override // android.app.Service
    public void onDestroy() {
        inst = null;
        this.playToken++;
        this.advanceToken++;
        this.sleepGeneration++;
        Runnable runnable = this.sleepTask;
        if (runnable != null) {
            this.h.removeCallbacks(runnable);
        }
        releasePlayer();
        try {
            MediaSession mediaSession = this.session;
            if (mediaSession != null) {
                mediaSession.release();
            }
        } catch (Throwable unused) {
        }
        super.onDestroy();
    }

    @Override // android.app.Service
    public int onStartCommand(Intent intent, int i, int i2) {
        String str = "";
        String upperCase = intent == null ? "" : String.valueOf(intent.getAction()).toUpperCase(Locale.US);
        StringBuilder sb = new StringBuilder("cmd ");
        sb.append(upperCase);
        if (intent != null) {
            str = " pos=" + intent.getIntExtra("pos", -1) + " outro=" + intent.getIntExtra("outro", -1) + " v=" + intent.getDoubleExtra("v", -1.0d);
        }
        sb.append(str);
        log(sb.toString());
        try {
            if ("PLAY".equals(upperCase)) {
                doPlay(intent);
            } else if ("PAUSE".equals(upperCase)) {
                doPause(true);
            } else if ("RESUME".equals(upperCase)) {
                doResume();
            } else if ("TOGGLE".equals(upperCase)) {
                if (isPlaying()) {
                    doPause(true);
                } else {
                    doResume();
                }
            } else if ("SEEK".equals(upperCase)) {
                doSeek((int) intent.getDoubleExtra("v", 0.0d));
            } else if ("SPEED".equals(upperCase)) {
                doSpeed((float) intent.getDoubleExtra("v", 1.0d));
            } else if ("STOP".equals(upperCase)) {
                doStop();
            } else if ("PREV".equals(upperCase)) {
                nativeSkip(-1);
            } else if ("NEXT".equals(upperCase)) {
                nativeSkip(1);
            } else if (!"META".equals(upperCase) && "SLEEP".equals(upperCase)) {
                doSleep((long) intent.getDoubleExtra("v", 0.0d));
            }
        } catch (Throwable th) {
            this.err = String.valueOf(th);
            fire("error");
        }
        return 1;
    }

    public static File cacheFileFor(Context context, String str, String str2) {
        File file = new File(context.getCacheDir(), "audio");
        if (!file.exists()) {
            file.mkdirs();
        }
        return new File(file, staticCacheKey(str, str2) + ".dat");
    }

    /* JADX INFO: Access modifiers changed from: private */
    public File audioDir() {
        File file = new File(getCacheDir(), "audio");
        if (!file.exists()) {
            file.mkdirs();
        }
        return file;
    }

    private String cacheKey(String str, String str2) {
        StringBuilder sb = new StringBuilder();
        if (str == null) {
            str = "";
        }
        sb.append(str);
        sb.append("|");
        if (str2 == null) {
            str2 = "";
        }
        sb.append(str2);
        String sb2 = sb.toString();
        try {
            byte[] digest = MessageDigest.getInstance("MD5").digest(sb2.getBytes("UTF-8"));
            StringBuilder sb3 = new StringBuilder();
            for (int i = 0; i < 8; i++) {
                sb3.append(String.format("%02x", Byte.valueOf(digest[i])));
            }
            return sb3.toString() + ".dat";
        } catch (Throwable unused) {
            return String.valueOf(Math.abs(sb2.hashCode())) + ".dat";
        }
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void pruneAudioCache() {
        try {
            File[] listFiles = audioDir().listFiles();
            if (listFiles != null && listFiles.length > 24) {
                Arrays.sort(listFiles, new Comparator<File>() { // from class: com.minis.tingshu.PlayerService.6
                    @Override // java.util.Comparator
                    public int compare(File file, File file2) {
                        return Long.compare(file.lastModified(), file2.lastModified());
                    }
                });
                for (int i = 0; i < listFiles.length - 24; i++) {
                    listFiles[i].delete();
                    new File(listFiles[i].getPath() + ".size").delete();
                }
            }
        } catch (Throwable unused) {
        }
    }

    private void createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager notificationManager = (NotificationManager) getSystemService("notification");
            NotificationChannel notificationChannel = new NotificationChannel(CH_ID, "播放控制", 2);
            notificationChannel.setShowBadge(false);
            notificationChannel.setLockscreenVisibility(1);
            notificationManager.createNotificationChannel(notificationChannel);
        }
    }

    private void setupSession() {
        MediaSession mediaSession = new MediaSession(this, "tingshu");
        this.session = mediaSession;
        mediaSession.setFlags(3);
        this.session.setCallback(new MediaSession.Callback() { // from class: com.minis.tingshu.PlayerService.7
            @Override // android.media.session.MediaSession.Callback
            public void onPlay() {
                PlayerService.this.doResume();
            }

            @Override // android.media.session.MediaSession.Callback
            public void onPause() {
                PlayerService.this.doPause(true);
            }

            @Override // android.media.session.MediaSession.Callback
            public void onStop() {
                PlayerService.this.doStop();
            }

            @Override // android.media.session.MediaSession.Callback
            public void onSkipToNext() {
                PlayerService.this.nativeSkip(1);
            }

            @Override // android.media.session.MediaSession.Callback
            public void onSkipToPrevious() {
                PlayerService.this.nativeSkip(-1);
            }

            @Override // android.media.session.MediaSession.Callback
            public void onSeekTo(long j) {
                PlayerService.this.doSeek((int) (j / 1000));
            }
        });
        this.session.setActive(true);
    }

    private void doPlay(Intent intent) {
        String str;
        releasePlayer();
        final String stringExtra = intent.getStringExtra("url");
        this.title = intent.getStringExtra("title") == null ? "" : intent.getStringExtra("title");
        this.sub = intent.getStringExtra("sub") == null ? "" : intent.getStringExtra("sub");
        this.wantSeekSec = intent.getIntExtra("pos", 0);
        this.speed = intent.getFloatExtra("speed", 1.0f);
        this.outroSec = intent.getIntExtra("outro", 0);
        this.outroFired = false;
        this.outroArmed = true;
        String cacheKey = cacheKey(this.title, this.sub);
        if (!cacheKey.equals(this.lastKey)) {
            this.lastKey = cacheKey;
            this.preferDirect = false;
        }
        this.err = "";
        this.curUrl = stringExtra;
        StringBuilder sb = new StringBuilder("PLAY intro? wantSeek=");
        sb.append(this.wantSeekSec);
        sb.append(" outro=");
        sb.append(this.outroSec);
        sb.append(" speed=");
        sb.append(this.speed);
        sb.append(" url=");
        if (stringExtra == null || stringExtra.length() <= 48) {
            str = stringExtra;
        } else {
            str = stringExtra.substring(0, 48) + "…";
        }
        sb.append(str);
        log(sb.toString());
        this.curHeaders = new HashMap();
        String stringExtra2 = intent.getStringExtra("headers");
        if (stringExtra2 != null && stringExtra2.length() > 2) {
            try {
                JSONObject jSONObject = new JSONObject(stringExtra2);
                Iterator<String> keys = jSONObject.keys();
                while (keys.hasNext()) {
                    String next = keys.next();
                    this.curHeaders.put(next, jSONObject.getString(next));
                }
            } catch (Throwable unused) {
            }
        }
        this.prepared = false;
        BUFFERING = true;
        this.userPaused = false;
        startForeground(NID, buildNotification());
        final int i = this.playToken + 1;
        this.playToken = i;
        this.advanceToken++;
        final boolean z = !this.preferDirect && (stringExtra == null || !stringExtra.startsWith("content://"));
        final String cacheKey2 = cacheKey(this.title, this.sub);
        final HashMap hashMap = new HashMap(this.curHeaders);
        new Thread(new Runnable() { // from class: com.minis.tingshu.PlayerService.8
            @Override // java.lang.Runnable
            public void run() {
                final NetSource netSource = null;
                if (z) {
                    try {
                        NetSource netSource2 = new NetSource(stringExtra, hashMap, new File(PlayerService.this.audioDir(), cacheKey2));
                        if (netSource2.getSize() <= 0) {
                            PlayerService.log("size 探测失败，退回直连");
                            netSource2.close();
                        } else {
                            netSource = netSource2;
                        }
                    } catch (Throwable th) {
                        PlayerService.log("NetSource 创建失败: " + th);
                    }
                }
                PlayerService.this.h.post(new Runnable() { // from class: com.minis.tingshu.PlayerService.8.1
                    @Override // java.lang.Runnable
                    public void run() {
                        if (i == PlayerService.this.playToken) {
                            PlayerService.this.startPlayer(netSource);
                            return;
                        }
                        try {
                            NetSource netSource3 = netSource;
                            if (netSource3 != null) {
                                netSource3.close();
                            }
                        } catch (Throwable unused2) {
                        }
                    }
                });
            }
        }).start();
        updateSession();
        updateNotification();
    }

    /* JADX INFO: Access modifiers changed from: private */
    /* JADX WARN: Removed duplicated region for block: B:10:0x0065 A[Catch: all -> 0x00a4, TryCatch #1 {all -> 0x00a4, blocks: (B:3:0x0003, B:6:0x0024, B:10:0x0065, B:12:0x0069, B:14:0x0071, B:15:0x0081, B:17:0x0089, B:18:0x0091, B:19:0x009e, B:28:0x004d, B:32:0x0060, B:25:0x0044), top: B:2:0x0003, inners: #2 }] */
    /*
        Code decompiled incorrectly, please refer to instructions dump.
        To view partially-correct add '--show-bad-code' argument
    */
    public void startPlayer(com.minis.tingshu.NetSource r6) {
        /*
            r5 = this;
            java.lang.String r0 = "setDataSource(NetSource) 失败: "
            r1 = 0
            android.media.MediaPlayer r2 = new android.media.MediaPlayer     // Catch: java.lang.Throwable -> La4
            r2.<init>()     // Catch: java.lang.Throwable -> La4
            r5.mp = r2     // Catch: java.lang.Throwable -> La4
            android.media.AudioAttributes$Builder r3 = new android.media.AudioAttributes$Builder     // Catch: java.lang.Throwable -> La4
            r3.<init>()     // Catch: java.lang.Throwable -> La4
            r4 = 1
            android.media.AudioAttributes$Builder r3 = r3.setUsage(r4)     // Catch: java.lang.Throwable -> La4
            android.media.AudioAttributes$Builder r3 = r3.setContentType(r4)     // Catch: java.lang.Throwable -> La4
            android.media.AudioAttributes r3 = r3.build()     // Catch: java.lang.Throwable -> La4
            r2.setAudioAttributes(r3)     // Catch: java.lang.Throwable -> La4
            android.media.MediaPlayer r2 = r5.mp     // Catch: java.lang.Throwable -> L24
            r2.setWakeMode(r5, r4)     // Catch: java.lang.Throwable -> L24
        L24:
            android.media.MediaPlayer r2 = r5.mp     // Catch: java.lang.Throwable -> La4
            com.minis.tingshu.PlayerService$9 r3 = new com.minis.tingshu.PlayerService$9     // Catch: java.lang.Throwable -> La4
            r3.<init>()     // Catch: java.lang.Throwable -> La4
            r2.setOnPreparedListener(r3)     // Catch: java.lang.Throwable -> La4
            android.media.MediaPlayer r2 = r5.mp     // Catch: java.lang.Throwable -> La4
            com.minis.tingshu.PlayerService$10 r3 = new com.minis.tingshu.PlayerService$10     // Catch: java.lang.Throwable -> La4
            r3.<init>()     // Catch: java.lang.Throwable -> La4
            r2.setOnCompletionListener(r3)     // Catch: java.lang.Throwable -> La4
            android.media.MediaPlayer r2 = r5.mp     // Catch: java.lang.Throwable -> La4
            com.minis.tingshu.PlayerService$11 r3 = new com.minis.tingshu.PlayerService$11     // Catch: java.lang.Throwable -> La4
            r3.<init>()     // Catch: java.lang.Throwable -> La4
            r2.setOnErrorListener(r3)     // Catch: java.lang.Throwable -> La4
            if (r6 == 0) goto L62
            r5.src = r6     // Catch: java.lang.Throwable -> L4c
            android.media.MediaPlayer r2 = r5.mp     // Catch: java.lang.Throwable -> L4c
            r2.setDataSource(r6)     // Catch: java.lang.Throwable -> L4c
            goto L63
        L4c:
            r2 = move-exception
            java.lang.StringBuilder r3 = new java.lang.StringBuilder     // Catch: java.lang.Throwable -> La4
            r3.<init>(r0)     // Catch: java.lang.Throwable -> La4
            r3.append(r2)     // Catch: java.lang.Throwable -> La4
            java.lang.String r0 = r3.toString()     // Catch: java.lang.Throwable -> La4
            log(r0)     // Catch: java.lang.Throwable -> La4
            r6.close()     // Catch: java.lang.Throwable -> L5f
        L5f:
            r6 = 0
            r5.src = r6     // Catch: java.lang.Throwable -> La4
        L62:
            r4 = r1
        L63:
            if (r4 != 0) goto L9e
            java.lang.String r6 = r5.curUrl     // Catch: java.lang.Throwable -> La4
            if (r6 == 0) goto L81
            java.lang.String r0 = "content://"
            boolean r6 = r6.startsWith(r0)     // Catch: java.lang.Throwable -> La4
            if (r6 == 0) goto L81
            android.media.MediaPlayer r6 = r5.mp     // Catch: java.lang.Throwable -> La4
            android.content.Context r0 = r5.getApplicationContext()     // Catch: java.lang.Throwable -> La4
            java.lang.String r2 = r5.curUrl     // Catch: java.lang.Throwable -> La4
            android.net.Uri r2 = android.net.Uri.parse(r2)     // Catch: java.lang.Throwable -> La4
            r6.setDataSource(r0, r2)     // Catch: java.lang.Throwable -> La4
            goto L9e
        L81:
            java.util.Map<java.lang.String, java.lang.String> r6 = r5.curHeaders     // Catch: java.lang.Throwable -> La4
            boolean r6 = r6.isEmpty()     // Catch: java.lang.Throwable -> La4
            if (r6 == 0) goto L91
            android.media.MediaPlayer r6 = r5.mp     // Catch: java.lang.Throwable -> La4
            java.lang.String r0 = r5.curUrl     // Catch: java.lang.Throwable -> La4
            r6.setDataSource(r0)     // Catch: java.lang.Throwable -> La4
            goto L9e
        L91:
            android.media.MediaPlayer r6 = r5.mp     // Catch: java.lang.Throwable -> La4
            java.lang.String r0 = r5.curUrl     // Catch: java.lang.Throwable -> La4
            android.net.Uri r0 = android.net.Uri.parse(r0)     // Catch: java.lang.Throwable -> La4
            java.util.Map<java.lang.String, java.lang.String> r2 = r5.curHeaders     // Catch: java.lang.Throwable -> La4
            r6.setDataSource(r5, r0, r2)     // Catch: java.lang.Throwable -> La4
        L9e:
            android.media.MediaPlayer r6 = r5.mp     // Catch: java.lang.Throwable -> La4
            r6.prepareAsync()     // Catch: java.lang.Throwable -> La4
            goto Lb6
        La4:
            r6 = move-exception
            r5.prepared = r1
            java.lang.String r0 = "初始化"
            r5.reportError(r0, r1, r1)
            java.lang.String r6 = r6.getMessage()
            java.lang.String r6 = java.lang.String.valueOf(r6)
            r5.err = r6
        Lb6:
            r5.updateSession()
            r5.updateNotification()
            return
        */
        throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.PlayerService.startPlayer(com.minis.tingshu.NetSource):void");
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void startOutroWatch() {
        this.h.removeCallbacks(this.outroTick);
        this.h.removeCallbacks(this.posTick);
        saveProgress();
        if (this.outroSec > 0) {
            this.h.postDelayed(this.outroTick, 800L);
        }
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void doResume() {
        if (this.mp == null) {
            fire("needresume");
            return;
        }
        try {
            if (this.pauseAt > 0 && System.currentTimeMillis() - this.pauseAt > 10000) {
                int currentPosition = this.mp.getCurrentPosition();
                if (currentPosition > 4000) {
                    this.mp.seekTo(currentPosition - 2000);
                }
                this.wantSeekSec = 0;
                log("resume 回退 2 秒");
            }
            this.pauseAt = 0L;
            requestFocus();
            this.mp.start();
            this.userPaused = false;
            this.pausedByFocus = false;
            updateSession();
            updateNotification();
        } catch (Throwable unused) {
        }
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void doPause(boolean z) {
        try {
            MediaPlayer mediaPlayer = this.mp;
            if (mediaPlayer != null && mediaPlayer.isPlaying()) {
                this.mp.pause();
            }
        } catch (Throwable unused) {
        }
        if (z) {
            this.userPaused = true;
            this.advanceToken++;
        }
        saveProgress();
        if (z) {
            this.pauseAt = System.currentTimeMillis();
        }
        if (z) {
            abandonFocus();
        }
        updateSession();
        updateNotification();
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void doSeek(int i) {
        log("SEEK → " + i);
        this.wantSeekSec = 0;
        this.h.removeCallbacks(this.introCheck);
        try {
            MediaPlayer mediaPlayer = this.mp;
            if (mediaPlayer != null) {
                mediaPlayer.seekTo(Math.max(0, i) * 1000);
            }
        } catch (Throwable unused) {
        }
        this.h.postDelayed(new Runnable() { // from class: com.minis.tingshu.PlayerService.15
            @Override // java.lang.Runnable
            public void run() {
                try {
                    if (PlayerService.this.mp != null) {
                        PlayerService.log("  after seek pos=" + PlayerService.this.mp.getCurrentPosition());
                    }
                } catch (Throwable unused2) {
                }
            }
        }, 600L);
    }

    private void doSpeed(float f) {
        this.speed = f;
        boolean isPlaying = isPlaying();
        try {
            if (this.mp != null && this.prepared) {
                PlaybackParams playbackParams = new PlaybackParams();
                playbackParams.setSpeed(f);
                this.mp.setPlaybackParams(playbackParams);
                if (!isPlaying) {
                    this.mp.pause();
                }
            }
        } catch (Throwable unused) {
        }
        updateSession();
    }

    private void doSleep(long j) {
        final int i = this.sleepGeneration + 1;
        this.sleepGeneration = i;
        Runnable runnable = this.sleepTask;
        if (runnable != null) {
            this.h.removeCallbacks(runnable);
        }
        this.stopAfterEpisode = j == -1;
        try {
            MediaPlayer mediaPlayer = this.mp;
            if (mediaPlayer != null) {
                mediaPlayer.setVolume(1.0f, 1.0f);
            }
        } catch (Throwable unused) {
        }
        if (j <= 0) {
            return;
        }
        final int i2 = j > 40 ? 20 : 0;
        Runnable runnable2 = new Runnable() { // from class: com.minis.tingshu.PlayerService.16
            @Override // java.lang.Runnable
            public void run() {
                PlayerService.this.fadeOutAndPause(i2, i);
            }
        };
        this.sleepTask = runnable2;
        this.h.postDelayed(runnable2, Math.max(0L, j - i2) * 1000);
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void fadeOutAndPause(int i, final int i2) {
        for (int i3 = 0; i3 <= i; i3++) {
            final float f = i == 0 ? 0.0f : 1.0f - (i3 / i);
            this.h.postDelayed(new Runnable() { // from class: com.minis.tingshu.PlayerService.17
                @Override // java.lang.Runnable
                public void run() {
                    if (i2 != PlayerService.this.sleepGeneration) {
                        return;
                    }
                    try {
                        if (PlayerService.this.mp != null) {
                            MediaPlayer mediaPlayer = PlayerService.this.mp;
                            float f2 = f;
                            mediaPlayer.setVolume(f2, f2);
                        }
                    } catch (Throwable unused) {
                    }
                }
            }, i3 * 1000);
        }
        this.h.postDelayed(new Runnable() { // from class: com.minis.tingshu.PlayerService.18
            @Override // java.lang.Runnable
            public void run() {
                if (i2 != PlayerService.this.sleepGeneration) {
                    return;
                }
                PlayerService.this.doPause(true);
                try {
                    if (PlayerService.this.mp != null) {
                        PlayerService.this.mp.setVolume(1.0f, 1.0f);
                    }
                } catch (Throwable unused) {
                }
                PlayerService.fire("slept");
            }
        }, i * 1000);
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void doStop() {
        doPause(true);
        abandonFocus();
        releasePlayer();
        this.prepared = false;
        stopForeground(true);
        stopSelf();
    }

    private void releasePlayer() {
        this.h.removeCallbacks(this.outroTick);
        this.h.removeCallbacks(this.introCheck);
        this.h.removeCallbacks(this.posTick);
        saveProgress();
        try {
            MediaPlayer mediaPlayer = this.mp;
            if (mediaPlayer != null) {
                mediaPlayer.reset();
                this.mp.release();
            }
        } catch (Throwable unused) {
        }
        this.mp = null;
        try {
            NetSource netSource = this.src;
            if (netSource != null) {
                netSource.close();
                this.src = null;
            }
        } catch (Throwable unused2) {
        }
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void requestFocus() {
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                if (this.afr == null) {
                    this.afr = new AudioFocusRequest.Builder(1).setAudioAttributes(new AudioAttributes.Builder().setUsage(1).setContentType(1).build()).setOnAudioFocusChangeListener(new AudioManager.OnAudioFocusChangeListener() { // from class: com.minis.tingshu.PlayerService.19
                        @Override // android.media.AudioManager.OnAudioFocusChangeListener
                        public void onAudioFocusChange(int i) {
                            PlayerService.log("focus " + i);
                            if (i == -1) {
                                PlayerService.this.pausedByFocus = true;
                                PlayerService.this.doPause(false);
                                return;
                            }
                            if (i == -2 || i == -3) {
                                PlayerService.this.pausedByFocus = true;
                                PlayerService.this.doPause(false);
                            } else if (i == 1 && PlayerService.this.pausedByFocus) {
                                PlayerService.this.pausedByFocus = false;
                                if (PlayerService.this.userPaused) {
                                    return;
                                }
                                PlayerService.this.doResume();
                            }
                        }
                    }).build();
                }
                this.am.requestAudioFocus(this.afr);
                return;
            }
            this.am.requestAudioFocus(null, 3, 1);
        } catch (Throwable unused) {
        }
    }

    private void abandonFocus() {
        AudioFocusRequest audioFocusRequest;
        try {
            if (Build.VERSION.SDK_INT < 26 || (audioFocusRequest = this.afr) == null) {
                return;
            }
            this.am.abandonAudioFocusRequest(audioFocusRequest);
        } catch (Throwable unused) {
        }
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void updateSession() {
        int i;
        long j;
        try {
            MediaPlayer mediaPlayer = this.mp;
            if (mediaPlayer != null) {
                j = mediaPlayer.getCurrentPosition();
                i = this.prepared ? this.mp.isPlaying() ? 3 : 2 : 6;
            } else {
                i = 0;
                j = 0;
            }
            this.session.setPlaybackState(new PlaybackState.Builder().setActions(823L).setState(i, j, this.speed).build());
            MediaMetadata.Builder putString = new MediaMetadata.Builder().putString("android.media.metadata.TITLE", this.title).putString("android.media.metadata.ARTIST", this.sub).putString("android.media.metadata.ALBUM", this.sub);
            Bitmap bitmap = this.art;
            if (bitmap != null) {
                putString.putBitmap("android.media.metadata.ALBUM_ART", bitmap);
                putString.putBitmap("android.media.metadata.ART", this.art);
                putString.putBitmap("android.media.metadata.DISPLAY_ICON", this.art);
            }
            this.session.setMetadata(putString.build());
        } catch (Throwable unused) {
        }
    }

    private PendingIntent svcIntent(String str) {
        Intent intent = new Intent(this, (Class<?>) PlayerService.class);
        intent.setAction(str);
        return PendingIntent.getService(this, str.hashCode(), intent, 201326592);
    }

    private PendingIntent mainIntent() {
        Intent intent = new Intent(this, (Class<?>) MainActivity.class);
        intent.setFlags(805306368);
        return PendingIntent.getActivity(this, 9, intent, 201326592);
    }

    /* JADX WARN: Can't wrap try/catch for region: R(20:0|1|(2:2|3)|(2:5|(16:7|8|(1:10)(1:38)|11|(1:13)(1:37)|14|(2:16|17)|20|21|(1:23)(1:35)|(1:25)(1:34)|26|27|(1:29)|30|31))|40|8|(0)(0)|11|(0)(0)|14|(0)|20|21|(0)(0)|(0)(0)|26|27|(0)|30|31) */
    /* JADX WARN: Removed duplicated region for block: B:10:0x0015  */
    /* JADX WARN: Removed duplicated region for block: B:13:0x0031  */
    /* JADX WARN: Removed duplicated region for block: B:16:0x0065 A[EXC_TOP_SPLITTER, SYNTHETIC] */
    /* JADX WARN: Removed duplicated region for block: B:23:0x0083  */
    /* JADX WARN: Removed duplicated region for block: B:25:0x008c  */
    /* JADX WARN: Removed duplicated region for block: B:29:0x00d0  */
    /* JADX WARN: Removed duplicated region for block: B:34:0x008f  */
    /* JADX WARN: Removed duplicated region for block: B:35:0x0087  */
    /* JADX WARN: Removed duplicated region for block: B:37:0x0034  */
    /* JADX WARN: Removed duplicated region for block: B:38:0x001d  */
    /*
        Code decompiled incorrectly, please refer to instructions dump.
        To view partially-correct add '--show-bad-code' argument
    */
    private android.app.Notification buildNotification() {
        /*
            r9 = this;
            r0 = 1
            r1 = 0
            android.media.MediaPlayer r2 = r9.mp     // Catch: java.lang.Throwable -> Le
            if (r2 == 0) goto Le
            boolean r2 = r2.isPlaying()     // Catch: java.lang.Throwable -> Le
            if (r2 == 0) goto Le
            r2 = r0
            goto Lf
        Le:
            r2 = r1
        Lf:
            int r3 = android.os.Build.VERSION.SDK_INT
            r4 = 26
            if (r3 < r4) goto L1d
            android.app.Notification$Builder r3 = new android.app.Notification$Builder
            java.lang.String r4 = "ts_playback"
            r3.<init>(r9, r4)
            goto L22
        L1d:
            android.app.Notification$Builder r3 = new android.app.Notification$Builder
            r3.<init>(r9)
        L22:
            r4 = 2130771973(0x7f010005, float:1.7147051E38)
            android.app.Notification$Builder r4 = r3.setSmallIcon(r4)
            java.lang.String r5 = r9.title
            int r5 = r5.length()
            if (r5 != 0) goto L34
            java.lang.String r5 = "听书"
            goto L36
        L34:
            java.lang.String r5 = r9.title
        L36:
            android.app.Notification$Builder r4 = r4.setContentTitle(r5)
            java.lang.String r5 = r9.sub
            android.app.Notification$Builder r4 = r4.setContentText(r5)
            android.app.PendingIntent r5 = r9.mainIntent()
            android.app.Notification$Builder r4 = r4.setContentIntent(r5)
            android.app.Notification$Builder r4 = r4.setOngoing(r2)
            android.app.Notification$Builder r4 = r4.setOnlyAlertOnce(r0)
            android.app.Notification$Builder r4 = r4.setShowWhen(r1)
            android.app.Notification$Builder r4 = r4.setVisibility(r0)
            java.lang.String r5 = "STOP"
            android.app.PendingIntent r6 = r9.svcIntent(r5)
            r4.setDeleteIntent(r6)
            android.graphics.Bitmap r4 = r9.art
            if (r4 == 0) goto L68
            r3.setLargeIcon(r4)     // Catch: java.lang.Throwable -> L68
        L68:
            android.app.Notification$Action$Builder r4 = new android.app.Notification$Action$Builder     // Catch: java.lang.Throwable -> Lcc
            java.lang.String r6 = "上一集"
            java.lang.String r7 = "PREV"
            android.app.PendingIntent r7 = r9.svcIntent(r7)     // Catch: java.lang.Throwable -> Lcc
            r8 = 2130771972(0x7f010004, float:1.714705E38)
            r4.<init>(r8, r6, r7)     // Catch: java.lang.Throwable -> Lcc
            android.app.Notification$Action r4 = r4.build()     // Catch: java.lang.Throwable -> Lcc
            r3.addAction(r4)     // Catch: java.lang.Throwable -> Lcc
            android.app.Notification$Action$Builder r4 = new android.app.Notification$Action$Builder     // Catch: java.lang.Throwable -> Lcc
            if (r2 == 0) goto L87
            r6 = 2130771970(0x7f010002, float:1.7147045E38)
            goto L8a
        L87:
            r6 = 2130771971(0x7f010003, float:1.7147047E38)
        L8a:
            if (r2 == 0) goto L8f
            java.lang.String r2 = "暂停"
            goto L91
        L8f:
            java.lang.String r2 = "播放"
        L91:
            java.lang.String r7 = "TOGGLE"
            android.app.PendingIntent r7 = r9.svcIntent(r7)     // Catch: java.lang.Throwable -> Lcc
            r4.<init>(r6, r2, r7)     // Catch: java.lang.Throwable -> Lcc
            android.app.Notification$Action r2 = r4.build()     // Catch: java.lang.Throwable -> Lcc
            r3.addAction(r2)     // Catch: java.lang.Throwable -> Lcc
            android.app.Notification$Action$Builder r2 = new android.app.Notification$Action$Builder     // Catch: java.lang.Throwable -> Lcc
            java.lang.String r4 = "下一集"
            java.lang.String r6 = "NEXT"
            android.app.PendingIntent r6 = r9.svcIntent(r6)     // Catch: java.lang.Throwable -> Lcc
            r7 = 2130771969(0x7f010001, float:1.7147043E38)
            r2.<init>(r7, r4, r6)     // Catch: java.lang.Throwable -> Lcc
            android.app.Notification$Action r2 = r2.build()     // Catch: java.lang.Throwable -> Lcc
            r3.addAction(r2)     // Catch: java.lang.Throwable -> Lcc
            android.app.Notification$Action$Builder r2 = new android.app.Notification$Action$Builder     // Catch: java.lang.Throwable -> Lcc
            java.lang.String r4 = "关闭"
            android.app.PendingIntent r5 = r9.svcIntent(r5)     // Catch: java.lang.Throwable -> Lcc
            r6 = 2130771968(0x7f010000, float:1.7147041E38)
            r2.<init>(r6, r4, r5)     // Catch: java.lang.Throwable -> Lcc
            android.app.Notification$Action r2 = r2.build()     // Catch: java.lang.Throwable -> Lcc
            r3.addAction(r2)     // Catch: java.lang.Throwable -> Lcc
        Lcc:
            android.media.session.MediaSession r2 = r9.session
            if (r2 == 0) goto Leb
            android.app.Notification$MediaStyle r2 = new android.app.Notification$MediaStyle
            r2.<init>()
            android.media.session.MediaSession r4 = r9.session
            android.media.session.MediaSession$Token r4 = r4.getSessionToken()
            android.app.Notification$MediaStyle r2 = r2.setMediaSession(r4)
            r4 = 2
            int[] r0 = new int[]{r1, r0, r4}
            android.app.Notification$MediaStyle r0 = r2.setShowActionsInCompactView(r0)
            r3.setStyle(r0)
        Leb:
            android.app.Notification r0 = r3.build()
            return r0
        */
        throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.PlayerService.buildNotification():android.app.Notification");
    }

    /* JADX INFO: Access modifiers changed from: private */
    public void updateNotification() {
        try {
            ((NotificationManager) getSystemService("notification")).notify(NID, buildNotification());
        } catch (Throwable unused) {
        }
    }
}
