package com.minis.tingshu;

import android.media.MediaDataSource;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.HashMap;
import java.util.Map;

/* loaded from: classes.dex */
public class NetSource extends MediaDataSource {
    private long cacheEnd;
    private HttpURLConnection dirConn;
    private InputStream dirIn;
    private final File file;
    private final Map<String, String> headers;
    private Thread pump;
    private RandomAccessFile raf;
    private RandomAccessFile rafR;
    private final String url;
    private long size = -1;
    private volatile boolean closed = false;
    private final Object lock = new Object();
    private long dirPos = -1;

    static /* synthetic */ long access$214(NetSource netSource, long j) {
        long j2 = netSource.cacheEnd + j;
        netSource.cacheEnd = j2;
        return j2;
    }

    public NetSource(String str, Map<String, String> map, File file) throws Exception {
        this.cacheEnd = 0L;
        this.url = str;
        this.headers = map == null ? new HashMap<>() : map;
        this.file = file;
        File parentFile = file.getParentFile();
        if (parentFile != null && !parentFile.exists()) {
            parentFile.mkdirs();
        }
        if (file.exists() && file.length() > 0) {
            this.raf = new RandomAccessFile(file, "rw");
            this.cacheEnd = file.length();
        }
        probeSize();
        if (this.raf == null) {
            this.raf = new RandomAccessFile(file, "rw");
        }
        this.rafR = new RandomAccessFile(file, "rw");
        long j = this.size;
        if (j > 0 && this.cacheEnd >= j) {
            PlayerService.log("cache hit " + file.getName() + " " + this.size + "B");
            return;
        }
        startPump();
    }

    private void probeSize() {
        int lastIndexOf;
        File file = new File(this.file.getPath() + ".size");
        if (file.exists()) {
            try {
                long parseLong = Long.parseLong(readFile(file).trim());
                this.size = parseLong;
                if (parseLong > 0) {
                    return;
                }
            } catch (Throwable unused) {
            }
        }
        try {
            HttpURLConnection open = open("bytes=0-0");
            open.getResponseCode();
            String headerField = open.getHeaderField("Content-Range");
            if (headerField != null && (lastIndexOf = headerField.lastIndexOf(47)) > 0) {
                this.size = Long.parseLong(headerField.substring(lastIndexOf + 1).trim());
            }
            if (this.size <= 0) {
                long contentLengthLong = open.getContentLengthLong();
                if (contentLengthLong > 0) {
                    this.size = contentLengthLong;
                }
            }
            try {
                open.getInputStream().close();
            } catch (Throwable unused2) {
            }
            open.disconnect();
            writeFile(file, String.valueOf(this.size));
            PlayerService.log("probe size=" + this.size);
        } catch (Throwable th) {
            PlayerService.log("probe fail " + th);
        }
    }

    private void startPump() {
        Thread thread = new Thread(new Runnable() { // from class: com.minis.tingshu.NetSource.1
            @Override // java.lang.Runnable
            public void run() {
                int read;
                int i = 0;
                while (!NetSource.this.closed && (NetSource.this.size < 0 || NetSource.this.cacheEnd < NetSource.this.size)) {
                    HttpURLConnection httpURLConnection = null;
                    try {
                        httpURLConnection = NetSource.this.open("bytes=" + NetSource.this.cacheEnd + "-");
                        int responseCode = httpURLConnection.getResponseCode();
                        if (responseCode != 200 && responseCode != 206) {
                            throw new Exception("HTTP " + responseCode);
                        }
                        InputStream inputStream = httpURLConnection.getInputStream();
                        byte[] bArr = new byte[32768];
                        NetSource.this.raf.seek(NetSource.this.cacheEnd);
                        while (!NetSource.this.closed && (read = inputStream.read(bArr)) > 0) {
                            NetSource.this.raf.write(bArr, 0, read);
                            synchronized (NetSource.this.lock) {
                                NetSource.access$214(NetSource.this, read);
                                NetSource.this.lock.notifyAll();
                            }
                        }
                        try {
                            inputStream.close();
                        } catch (Throwable unused) {
                        }
                        httpURLConnection.disconnect();
                    } catch (Throwable th) {
                        if (httpURLConnection != null) {
                            try {
                                httpURLConnection.disconnect();
                            } catch (Throwable unused2) {
                            }
                        }
                        if (!NetSource.this.closed) {
                            i++;
                            if (i > 5) {
                                PlayerService.log("pump 放弃: " + th);
                                break;
                            }
                            try {
                                Thread.sleep(600L);
                            } catch (Throwable unused3) {
                            }
                        }
                    }
                    if ((NetSource.this.size <= 0 || NetSource.this.cacheEnd < NetSource.this.size) && !NetSource.this.closed) {
                        Thread.sleep(200L);
                    }
                }
                try {
                    NetSource.this.raf.getFD().sync();
                } catch (Throwable unused4) {
                }
            }
        });
        this.pump = thread;
        thread.setDaemon(true);
        this.pump.setName("net-pump");
        this.pump.start();
    }

    /* JADX WARN: Removed duplicated region for block: B:16:0x002d A[RETURN] */
    /* JADX WARN: Removed duplicated region for block: B:17:0x002e  */
    @Override // android.media.MediaDataSource
    /*
        Code decompiled incorrectly, please refer to instructions dump.
        To view partially-correct add '--show-bad-code' argument
    */
    public int readAt(long r17, byte[] r19, int r20, int r21) {
        /*
            Method dump skipped, instructions count: 266
            To view this dump add '--comments-level debug' option
        */
        throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.NetSource.readAt(long, byte[], int, int):int");
    }

    /* JADX WARN: Removed duplicated region for block: B:27:0x0088 A[Catch: all -> 0x00a8, TryCatch #1 {all -> 0x00a8, blocks: (B:7:0x0009, B:9:0x000d, B:13:0x0019, B:16:0x0022, B:19:0x0028, B:21:0x0033, B:24:0x0035, B:27:0x0088, B:29:0x0095, B:32:0x0097, B:36:0x00a0, B:37:0x00a7, B:40:0x0038, B:45:0x0064, B:46:0x007a, B:47:0x007b), top: B:6:0x0009 }] */
    /* JADX WARN: Removed duplicated region for block: B:34:0x009f A[RETURN] */
    /* JADX WARN: Removed duplicated region for block: B:36:0x00a0 A[Catch: all -> 0x00a8, TryCatch #1 {all -> 0x00a8, blocks: (B:7:0x0009, B:9:0x000d, B:13:0x0019, B:16:0x0022, B:19:0x0028, B:21:0x0033, B:24:0x0035, B:27:0x0088, B:29:0x0095, B:32:0x0097, B:36:0x00a0, B:37:0x00a7, B:40:0x0038, B:45:0x0064, B:46:0x007a, B:47:0x007b), top: B:6:0x0009 }] */
    /*
        Code decompiled incorrectly, please refer to instructions dump.
        To view partially-correct add '--show-bad-code' argument
    */
    private int directRead(long r10, byte[] r12, int r13, int r14) {
        /*
            r9 = this;
            r0 = 0
            r1 = r0
        L2:
            r2 = 3
            if (r1 >= r2) goto Lb4
            boolean r2 = r9.closed
            if (r2 != 0) goto Lb4
            java.io.InputStream r2 = r9.dirIn     // Catch: java.lang.Throwable -> La8
            if (r2 == 0) goto L38
            long r2 = r9.dirPos     // Catch: java.lang.Throwable -> La8
            r4 = 0
            int r6 = (r2 > r4 ? 1 : (r2 == r4 ? 0 : -1))
            if (r6 < 0) goto L38
            int r6 = (r10 > r2 ? 1 : (r10 == r2 ? 0 : -1))
            if (r6 < 0) goto L38
            r6 = 262144(0x40000, double:1.295163E-318)
            long r6 = r6 + r2
            int r6 = (r10 > r6 ? 1 : (r10 == r6 ? 0 : -1))
            if (r6 <= 0) goto L22
            goto L38
        L22:
            long r2 = r10 - r2
        L24:
            int r6 = (r2 > r4 ? 1 : (r2 == r4 ? 0 : -1))
            if (r6 <= 0) goto L35
            java.io.InputStream r6 = r9.dirIn     // Catch: java.lang.Throwable -> La8
            long r6 = r6.skip(r2)     // Catch: java.lang.Throwable -> La8
            int r8 = (r6 > r4 ? 1 : (r6 == r4 ? 0 : -1))
            if (r8 > 0) goto L33
            goto L35
        L33:
            long r2 = r2 - r6
            goto L24
        L35:
            r9.dirPos = r10     // Catch: java.lang.Throwable -> La8
            goto L85
        L38:
            r9.closeDirect()     // Catch: java.lang.Throwable -> La8
            java.lang.StringBuilder r2 = new java.lang.StringBuilder     // Catch: java.lang.Throwable -> La8
            r2.<init>()     // Catch: java.lang.Throwable -> La8
            java.lang.String r3 = "bytes="
            r2.append(r3)     // Catch: java.lang.Throwable -> La8
            r2.append(r10)     // Catch: java.lang.Throwable -> La8
            java.lang.String r3 = "-"
            r2.append(r3)     // Catch: java.lang.Throwable -> La8
            java.lang.String r2 = r2.toString()     // Catch: java.lang.Throwable -> La8
            java.net.HttpURLConnection r2 = r9.open(r2)     // Catch: java.lang.Throwable -> La8
            r9.dirConn = r2     // Catch: java.lang.Throwable -> La8
            int r2 = r2.getResponseCode()     // Catch: java.lang.Throwable -> La8
            r3 = 200(0xc8, float:2.8E-43)
            if (r2 == r3) goto L7b
            r3 = 206(0xce, float:2.89E-43)
            if (r2 != r3) goto L64
            goto L7b
        L64:
            java.lang.Exception r3 = new java.lang.Exception     // Catch: java.lang.Throwable -> La8
            java.lang.StringBuilder r4 = new java.lang.StringBuilder     // Catch: java.lang.Throwable -> La8
            r4.<init>()     // Catch: java.lang.Throwable -> La8
            java.lang.String r5 = "HTTP "
            r4.append(r5)     // Catch: java.lang.Throwable -> La8
            r4.append(r2)     // Catch: java.lang.Throwable -> La8
            java.lang.String r2 = r4.toString()     // Catch: java.lang.Throwable -> La8
            r3.<init>(r2)     // Catch: java.lang.Throwable -> La8
            throw r3     // Catch: java.lang.Throwable -> La8
        L7b:
            java.net.HttpURLConnection r2 = r9.dirConn     // Catch: java.lang.Throwable -> La8
            java.io.InputStream r2 = r2.getInputStream()     // Catch: java.lang.Throwable -> La8
            r9.dirIn = r2     // Catch: java.lang.Throwable -> La8
            r9.dirPos = r10     // Catch: java.lang.Throwable -> La8
        L85:
            r2 = r0
        L86:
            if (r2 >= r14) goto L97
            java.io.InputStream r3 = r9.dirIn     // Catch: java.lang.Throwable -> La8
            int r4 = r13 + r2
            int r5 = r14 - r2
            int r3 = r3.read(r12, r4, r5)     // Catch: java.lang.Throwable -> La8
            if (r3 > 0) goto L95
            goto L97
        L95:
            int r2 = r2 + r3
            goto L86
        L97:
            long r3 = r9.dirPos     // Catch: java.lang.Throwable -> La8
            long r5 = (long) r2     // Catch: java.lang.Throwable -> La8
            long r3 = r3 + r5
            r9.dirPos = r3     // Catch: java.lang.Throwable -> La8
            if (r2 <= 0) goto La0
            return r2
        La0:
            java.lang.Exception r2 = new java.lang.Exception     // Catch: java.lang.Throwable -> La8
            java.lang.String r3 = "empty"
            r2.<init>(r3)     // Catch: java.lang.Throwable -> La8
            throw r2     // Catch: java.lang.Throwable -> La8
        La8:
            r9.closeDirect()
            r2 = 300(0x12c, double:1.48E-321)
            java.lang.Thread.sleep(r2)     // Catch: java.lang.Throwable -> Lb0
        Lb0:
            int r1 = r1 + 1
            goto L2
        Lb4:
            r10 = -1
            return r10
        */
        throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.NetSource.directRead(long, byte[], int, int):int");
    }

    /* JADX INFO: Access modifiers changed from: private */
    public HttpURLConnection open(String str) throws Exception {
        HttpURLConnection httpURLConnection = (HttpURLConnection) new URL(this.url).openConnection();
        httpURLConnection.setConnectTimeout(12000);
        httpURLConnection.setReadTimeout(25000);
        httpURLConnection.setInstanceFollowRedirects(true);
        httpURLConnection.setRequestProperty("Accept-Encoding", "identity");
        for (Map.Entry<String, String> entry : this.headers.entrySet()) {
            if (!"Range".equalsIgnoreCase(entry.getKey())) {
                try {
                    httpURLConnection.setRequestProperty(entry.getKey(), entry.getValue());
                } catch (Throwable unused) {
                }
            }
        }
        if (str != null) {
            httpURLConnection.setRequestProperty("Range", str);
        }
        return httpURLConnection;
    }

    private void closeDirect() {
        try {
            InputStream inputStream = this.dirIn;
            if (inputStream != null) {
                inputStream.close();
            }
        } catch (Throwable unused) {
        }
        try {
            HttpURLConnection httpURLConnection = this.dirConn;
            if (httpURLConnection != null) {
                httpURLConnection.disconnect();
            }
        } catch (Throwable unused2) {
        }
        this.dirIn = null;
        this.dirConn = null;
        this.dirPos = -1L;
    }

    @Override // android.media.MediaDataSource
    public long getSize() {
        return this.size;
    }

    public long buffered() {
        return this.cacheEnd;
    }

    @Override // java.io.Closeable, java.lang.AutoCloseable
    public void close() {
        this.closed = true;
        synchronized (this.lock) {
            this.lock.notifyAll();
        }
        closeDirect();
        try {
            RandomAccessFile randomAccessFile = this.raf;
            if (randomAccessFile != null) {
                randomAccessFile.getFD().sync();
                this.raf.close();
            }
        } catch (Throwable unused) {
        }
        try {
            RandomAccessFile randomAccessFile2 = this.rafR;
            if (randomAccessFile2 != null) {
                randomAccessFile2.close();
            }
        } catch (Throwable unused2) {
        }
        this.raf = null;
        this.rafR = null;
    }

    private static String readFile(File file) throws Exception {
        FileInputStream fileInputStream = new FileInputStream(file);
        ByteArrayOutputStream byteArrayOutputStream = new ByteArrayOutputStream();
        byte[] bArr = new byte[4096];
        while (true) {
            int read = fileInputStream.read(bArr);
            if (read <= 0) {
                fileInputStream.close();
                return new String(byteArrayOutputStream.toByteArray(), "UTF-8");
            }
            byteArrayOutputStream.write(bArr, 0, read);
        }
    }

    private static void writeFile(File file, String str) {
        try {
            FileOutputStream fileOutputStream = new FileOutputStream(file);
            fileOutputStream.write(str.getBytes("UTF-8"));
            fileOutputStream.close();
        } catch (Throwable unused) {
        }
    }
}
