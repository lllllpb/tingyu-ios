package com.minis.tingshu;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URL;
import java.util.Collections;
import java.util.HashMap;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.Map;
import org.json.JSONObject;

/* loaded from: classes.dex */
public class ProxyServer extends Thread {
    private static final Map<String, Entry> ENTRIES = Collections.synchronizedMap(new LinkedHashMap());
    private static ProxyServer inst;
    private final int port;
    private final ServerSocket ss;

    static class Entry {
        Map<String, String> headers = new HashMap();
        JSONObject ref;
        String url;

        Entry() {
        }
    }

    private ProxyServer() throws Exception {
        ServerSocket serverSocket = new ServerSocket(0, 30, InetAddress.getByName("127.0.0.1"));
        this.ss = serverSocket;
        this.port = serverSocket.getLocalPort();
        setDaemon(true);
        setName("ts-proxy");
        start();
    }

    public static synchronized String boot() throws Exception {
        String str;
        synchronized (ProxyServer.class) {
            if (inst == null) {
                inst = new ProxyServer();
            }
            str = "http://127.0.0.1:" + inst.port;
        }
        return str;
    }

    public static String register(String str, JSONObject jSONObject, JSONObject jSONObject2) throws Exception {
        boot();
        String str2 = Long.toHexString(System.currentTimeMillis()) + Integer.toHexString(str.hashCode() & 65535);
        Entry entry = new Entry();
        entry.url = str;
        entry.ref = jSONObject2;
        if (jSONObject != null) {
            Iterator<String> keys = jSONObject.keys();
            while (keys.hasNext()) {
                String next = keys.next();
                entry.headers.put(next, jSONObject.optString(next));
            }
        }
        Map<String, Entry> map = ENTRIES;
        map.put(str2, entry);
        synchronized (map) {
            if (map.size() > 500) {
                Iterator<String> it = map.keySet().iterator();
                int size = map.size() - 500;
                while (it.hasNext()) {
                    int i = size - 1;
                    if (size <= 0) {
                        break;
                    }
                    it.next();
                    it.remove();
                    size = i;
                }
            }
        }
        return "http://127.0.0.1:" + inst.port + "/s/" + str2;
    }

    @Override // java.lang.Thread, java.lang.Runnable
    public void run() {
        while (true) {
            try {
                final Socket accept = this.ss.accept();
                Thread thread = new Thread(new Runnable() { // from class: com.minis.tingshu.ProxyServer.1
                    @Override // java.lang.Runnable
                    public void run() {
                        ProxyServer.this.handle(accept);
                    }
                });
                thread.setDaemon(true);
                thread.start();
            } catch (Throwable unused) {
                try {
                    Thread.sleep(120L);
                } catch (Throwable unused2) {
                }
            }
        }
    }

    /*  JADX ERROR: JadxRuntimeException in pass: RegionMakerVisitor
        jadx.core.utils.exceptions.JadxRuntimeException: Can't find top splitter block for handler:B:99:0x018a
        	at jadx.core.utils.BlockUtils.getTopSplitterForHandler(BlockUtils.java:1179)
        	at jadx.core.dex.visitors.regions.maker.ExcHandlersRegionMaker.collectHandlerRegions(ExcHandlersRegionMaker.java:53)
        	at jadx.core.dex.visitors.regions.maker.ExcHandlersRegionMaker.process(ExcHandlersRegionMaker.java:38)
        	at jadx.core.dex.visitors.regions.RegionMakerVisitor.visit(RegionMakerVisitor.java:27)
        */
    /* JADX INFO: Access modifiers changed from: private */
    public void handle(java.net.Socket r14) {
        /*
            Method dump skipped, instructions count: 406
            To view this dump add '--comments-level debug' option
        */
        throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.ProxyServer.handle(java.net.Socket):void");
    }

    private HttpURLConnection open(Entry entry, String str) throws Exception {
        HttpURLConnection httpURLConnection = (HttpURLConnection) new URL(entry.url).openConnection();
        httpURLConnection.setConnectTimeout(15000);
        httpURLConnection.setReadTimeout(30000);
        httpURLConnection.setInstanceFollowRedirects(true);
        httpURLConnection.setRequestProperty("Accept-Encoding", "identity");
        for (Map.Entry<String, String> entry2 : entry.headers.entrySet()) {
            String key = entry2.getKey();
            if (!"Content-Length".equalsIgnoreCase(key) && !"Range".equalsIgnoreCase(key)) {
                try {
                    httpURLConnection.setRequestProperty(key, entry2.getValue());
                } catch (Throwable unused) {
                }
            }
        }
        if (str != null) {
            httpURLConnection.setRequestProperty("Range", str);
        }
        return httpURLConnection;
    }

    private String reResolve(Entry entry) {
        try {
            if (entry.ref == null || "webdav".equals(entry.ref.optString("provider", "quark"))) {
                return null;
            }
            JSONObject jSONObject = new JSONObject();
            jSONObject.put("provider", "quark");
            jSONObject.put("cookie", entry.ref.optString("cookie"));
            jSONObject.put("id", entry.ref.optString("fid"));
            JSONObject resolve = Api.resolve(jSONObject);
            String optString = resolve.optString("url", "");
            if (optString.length() == 0) {
                return null;
            }
            entry.url = optString;
            JSONObject optJSONObject = resolve.optJSONObject("headers");
            if (optJSONObject != null) {
                Iterator<String> keys = optJSONObject.keys();
                while (keys.hasNext()) {
                    String next = keys.next();
                    entry.headers.put(next, optJSONObject.optString(next));
                }
            }
            return optString;
        } catch (Throwable unused) {
            return null;
        }
    }

    private static void sendSimple(OutputStream outputStream, int i, String str) throws Exception {
        byte[] bytes = str.getBytes("UTF-8");
        outputStream.write(("HTTP/1.1 " + i + " ERR\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: " + bytes.length + "\r\nConnection: close\r\n\r\n").getBytes("UTF-8"));
        outputStream.write(bytes);
        outputStream.flush();
    }

    private static String readLine(InputStream inputStream) throws Exception {
        int read;
        ByteArrayOutputStream byteArrayOutputStream = new ByteArrayOutputStream();
        while (true) {
            read = inputStream.read();
            if (read == -1 || read == 10) {
                break;
            }
            if (read != 13) {
                byteArrayOutputStream.write(read);
            }
        }
        if (read == -1 && byteArrayOutputStream.size() == 0) {
            return null;
        }
        return new String(byteArrayOutputStream.toByteArray(), "UTF-8");
    }
}
