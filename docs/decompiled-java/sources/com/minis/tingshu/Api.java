package com.minis.tingshu;

import android.content.UriPermission;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.util.Base64;
import java.io.BufferedInputStream;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URL;
import java.net.URLDecoder;
import java.net.URLEncoder;
import java.util.HashMap;
import java.util.Iterator;
import java.util.Map;
import java.util.zip.GZIPInputStream;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;
import org.json.JSONArray;
import org.json.JSONObject;

/* loaded from: classes.dex */
public class Api {
    static final String UA = "Mozilla/5.0 (Linux; Android 14; PJZ110 Build/UKQ1) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36 Quark/7.5.0";
    static final String[] QUARK_HOSTS = {"https://drive-pc.quark.cn/1/clouddrive", "https://drive-m.quark.cn/1/clouddrive", "https://drive.quark.cn/1/clouddrive", "https://drive-h.quark.cn/1/clouddrive"};
    private static long lastProbeOk = 0;

    public static JSONObject call(String str, JSONObject jSONObject) throws Exception {
        if ("list".equals(str)) {
            return list(jSONObject);
        }
        if ("listAll".equals(str)) {
            return listAll(jSONObject);
        }
        if ("resolve".equals(str)) {
            return resolve(jSONObject);
        }
        if ("probe".equals(str)) {
            return probe(jSONObject);
        }
        if ("scrape".equals(str)) {
            return scrape(jSONObject);
        }
        if ("check".equals(str)) {
            return checkQuark(jSONObject);
        }
        throw new Exception("未知方法: " + str);
    }

    static JSONObject list(JSONObject jSONObject) throws Exception {
        String optString = jSONObject.optString("provider", "quark");
        return "webdav".equals(optString) ? webdavList(jSONObject) : "local".equals(optString) ? localList(jSONObject) : quarkList(jSONObject);
    }

    static JSONObject listAll(JSONObject jSONObject) throws Exception {
        String optString = jSONObject.optString("provider", "quark");
        if ("webdav".equals(optString)) {
            return webdavList(jSONObject);
        }
        if ("local".equals(optString)) {
            return localList(jSONObject);
        }
        JSONArray jSONArray = new JSONArray();
        for (int i = 1; i <= 100; i++) {
            JSONObject jSONObject2 = new JSONObject(jSONObject.toString());
            jSONObject2.put("page", i);
            jSONObject2.put("size", 200);
            JSONArray optJSONArray = quarkList(jSONObject2).optJSONArray("items");
            if (optJSONArray == null || optJSONArray.length() == 0) {
                break;
            }
            for (int i2 = 0; i2 < optJSONArray.length(); i2++) {
                jSONArray.put(optJSONArray.get(i2));
            }
            if (optJSONArray.length() < 200) {
                break;
            }
        }
        return ok().put("items", jSONArray).put("total", jSONArray.length());
    }

    static JSONObject resolve(JSONObject jSONObject) throws Exception {
        String optString = jSONObject.optString("provider", "quark");
        return "webdav".equals(optString) ? webdavResolve(jSONObject) : "local".equals(optString) ? localResolve(jSONObject) : quarkResolve(jSONObject);
    }

    static JSONObject probe(JSONObject jSONObject) throws Exception {
        int length;
        if ("webdav".equals(jSONObject.optString("provider", "quark"))) {
            length = webdavList(jSONObject).getJSONArray("items").length();
        } else {
            length = quarkList(jSONObject).getJSONArray("items").length();
        }
        return ok().put("count", length).put("name", "");
    }

    static JSONObject checkQuark(JSONObject jSONObject) throws Exception {
        String trim = jSONObject.optString("cookie", "").trim();
        if (trim.length() == 0) {
            throw new Exception("请先填写 Cookie");
        }
        JSONArray jSONArray = quarkList(new JSONObject().put("provider", "quark").put("cookie", trim).put("fid", "0")).getJSONArray("items");
        JSONObject jSONObject2 = null;
        JSONObject jSONObject3 = null;
        for (int i = 0; i < jSONArray.length(); i++) {
            JSONObject jSONObject4 = jSONArray.getJSONObject(i);
            if (jSONObject4.optBoolean("dir", false)) {
                if (jSONObject3 == null && !jSONObject4.optString("name", "").equals("来自：分享")) {
                    jSONObject3 = jSONObject4;
                }
            } else if (jSONObject2 == null) {
                jSONObject2 = jSONObject4;
            }
        }
        if (jSONObject2 == null && jSONObject3 != null) {
            JSONArray jSONArray2 = quarkList(new JSONObject().put("provider", "quark").put("cookie", trim).put("fid", jSONObject3.optString("id"))).getJSONArray("items");
            int i2 = 0;
            while (true) {
                if (i2 >= jSONArray2.length()) {
                    break;
                }
                JSONObject jSONObject5 = jSONArray2.getJSONObject(i2);
                if (!jSONObject5.optBoolean("dir", false)) {
                    jSONObject2 = jSONObject5;
                    break;
                }
                i2++;
            }
        }
        if (jSONObject2 == null) {
            return ok().put("note", "目录能读，但没找到可测的音频文件");
        }
        quarkResolve(new JSONObject().put("provider", "quark").put("cookie", trim).put("id", jSONObject2.optString("id")));
        return ok().put("note", "已能正常下载：" + jSONObject2.optString("name")).put("sample", jSONObject2.optString("name"));
    }

    static JSONObject scrape(JSONObject jSONObject) throws Exception {
        String str = "";
        String trim = jSONObject.optString("q", "").trim();
        if (trim.length() == 0) {
            throw new Exception("缺少关键词");
        }
        HttpURLConnection httpURLConnection = (HttpURLConnection) new URL("https://baike.baidu.com/api/openapi/BaikeLemmaCardApi?scope=103&format=json&appid=379020&bk_key=" + enc(trim) + "&bk_length=400").openConnection();
        httpURLConnection.setConnectTimeout(12000);
        httpURLConnection.setReadTimeout(15000);
        httpURLConnection.setRequestProperty("User-Agent", UA);
        httpURLConnection.setRequestProperty("Referer", "https://baike.baidu.com/");
        httpURLConnection.setRequestProperty("Accept", "application/json, text/plain, */*");
        httpURLConnection.setRequestProperty("Accept-Encoding", "gzip");
        int responseCode = httpURLConnection.getResponseCode();
        JSONObject jSONObject2 = new JSONObject(readText(responseCode >= 400 ? httpURLConnection.getErrorStream() : httpURLConnection.getInputStream(), httpURLConnection.getContentEncoding()));
        String trim2 = jSONObject2.optString("title", "").trim();
        if (trim2.length() == 0) {
            throw new Exception("没有找到条目");
        }
        JSONObject ok = ok();
        ok.put("title", trim2);
        ok.put("desc", jSONObject2.optString("desc", ""));
        String optString = jSONObject2.optString("abstract", "");
        if (optString.length() > 160) {
            optString = optString.substring(0, 160) + "…";
        }
        ok.put("abstract", optString);
        ok.put("cover", jSONObject2.optString("image", ""));
        ok.put("url", jSONObject2.optString("url", ""));
        JSONArray optJSONArray = jSONObject2.optJSONArray("card");
        if (optJSONArray != null) {
            String str2 = "";
            for (int i = 0; i < optJSONArray.length(); i++) {
                JSONObject optJSONObject = optJSONArray.optJSONObject(i);
                if (optJSONObject != null) {
                    String optString2 = optJSONObject.optString("name", "");
                    JSONArray optJSONArray2 = optJSONObject.optJSONArray("value");
                    if (optJSONArray2 != null && optJSONArray2.length() != 0) {
                        String optString3 = optJSONArray2.optString(0, "");
                        if (str2.length() == 0 && (optString2.contains("作者") || optString2.contains("原著"))) {
                            str2 = optString3;
                        }
                    }
                }
            }
            str = str2;
        }
        ok.put("author", str);
        return ok;
    }

    static JSONObject quarkCall(String str, String str2, String str3, String str4, byte[] bArr) throws Exception {
        HttpURLConnection httpURLConnection = (HttpURLConnection) new URL(str + str2).openConnection();
        httpURLConnection.setRequestMethod(str3);
        httpURLConnection.setConnectTimeout(15000);
        httpURLConnection.setReadTimeout(20000);
        httpURLConnection.setRequestProperty("Cookie", str4);
        httpURLConnection.setRequestProperty("User-Agent", UA);
        httpURLConnection.setRequestProperty("Accept", "application/json, text/plain, */*");
        httpURLConnection.setRequestProperty("Accept-Language", "zh-CN,zh;q=0.9");
        httpURLConnection.setRequestProperty("Referer", "https://pan.quark.cn/");
        httpURLConnection.setRequestProperty("Origin", "https://pan.quark.cn");
        httpURLConnection.setRequestProperty("Accept-Encoding", "gzip");
        if (bArr != null) {
            httpURLConnection.setDoOutput(true);
            httpURLConnection.setRequestProperty("Content-Type", "application/json;charset=UTF-8");
            OutputStream outputStream = httpURLConnection.getOutputStream();
            outputStream.write(bArr);
            outputStream.flush();
            outputStream.close();
        }
        int responseCode = httpURLConnection.getResponseCode();
        String readText = readText(responseCode >= 400 ? httpURLConnection.getErrorStream() : httpURLConnection.getInputStream(), httpURLConnection.getContentEncoding());
        JSONObject jSONObject = new JSONObject(readText);
        int optInt = jSONObject.optInt("status", jSONObject.optInt("code", -1));
        if (optInt == 200 || optInt == 0) {
            return jSONObject;
        }
        String optString = jSONObject.optString("message", "");
        if (optString.length() == 0) {
            optString = "status=" + optInt;
        }
        if (optString.indexOf("require_login") >= 0 || optInt == 401) {
            optString = "Cookie 已失效，请重新复制（" + optString + "）";
        }
        throw new Exception(optString);
    }

    static int probeUrl(String str, String str2, String str3) {
        HttpURLConnection httpURLConnection = null;
        try {
            HttpURLConnection httpURLConnection2 = (HttpURLConnection) new URL(str).openConnection();
            try {
                httpURLConnection2.setConnectTimeout(4000);
                httpURLConnection2.setReadTimeout(4000);
                httpURLConnection2.setRequestProperty("User-Agent", str2);
                httpURLConnection2.setRequestProperty("Referer", "https://pan.quark.cn/");
                httpURLConnection2.setRequestProperty("Cookie", str3);
                httpURLConnection2.setRequestProperty("Range", "bytes=0-1");
                int responseCode = httpURLConnection2.getResponseCode();
                if (responseCode == 206 || responseCode == 200) {
                    try {
                        httpURLConnection2.getInputStream().close();
                    } catch (Throwable unused) {
                    }
                }
                if (httpURLConnection2 != null) {
                    try {
                        httpURLConnection2.disconnect();
                    } catch (Throwable unused2) {
                    }
                }
                return responseCode;
            } catch (Throwable unused3) {
                httpURLConnection = httpURLConnection2;
                if (httpURLConnection == null) {
                    return 0;
                }
                try {
                    httpURLConnection.disconnect();
                    return 0;
                } catch (Throwable unused4) {
                    return 0;
                }
            }
        } catch (Throwable unused5) {
        }
    }

    /* JADX WARN: Can't wrap try/catch for region: R(11:19|20|(7:(4:22|23|24|(12:26|27|28|29|30|31|32|33|34|35|36|38))(1:64)|32|33|34|35|36|38)|59|27|28|29|30|31|16|17) */
    /* JADX WARN: Code restructure failed: missing block: B:56:0x0136, code lost:
    
        r0 = e;
     */
    /* JADX WARN: Code restructure failed: missing block: B:57:0x0137, code lost:
    
        r3 = r1;
        r18 = r7;
     */
    /* JADX WARN: Code restructure failed: missing block: B:58:0x013a, code lost:
    
        r19 = r10;
     */
    /* JADX WARN: Removed duplicated region for block: B:43:0x018d  */
    /* JADX WARN: Removed duplicated region for block: B:46:0x0198 A[LOOP:0: B:7:0x0070->B:46:0x0198, LOOP_END] */
    /* JADX WARN: Removed duplicated region for block: B:47:0x01a7 A[SYNTHETIC] */
    /* JADX WARN: Removed duplicated region for block: B:50:0x018f  */
    /* JADX WARN: Unreachable blocks removed: 2, instructions: 3 */
    /*
        Code decompiled incorrectly, please refer to instructions dump.
        To view partially-correct add '--show-bad-code' argument
    */
    static org.json.JSONObject quarkList(org.json.JSONObject r20) throws java.lang.Exception {
        /*
            Method dump skipped, instructions count: 438
            To view this dump add '--comments-level debug' option
        */
        throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.Api.quarkList(org.json.JSONObject):org.json.JSONObject");
    }

    static JSONObject quarkResolve(JSONObject jSONObject) throws Exception {
        String trim = jSONObject.optString("cookie", "").trim();
        String optString = jSONObject.optString("id", "");
        if (trim.length() == 0) {
            throw new Exception("缺少夸克 Cookie");
        }
        if (optString.length() == 0) {
            throw new Exception("缺少文件 id");
        }
        byte[] bytes = ("{\"fids\":[\"" + optString + "\"]}").getBytes("UTF-8");
        String str = "无法获取播放地址";
        for (String str2 : QUARK_HOSTS) {
            try {
                JSONArray optJSONArray = quarkCall(str2, "/file/download?pr=ucpro&fr=pc", "POST", trim, bytes).optJSONArray("data");
                if (optJSONArray != null && optJSONArray.length() > 0) {
                    String optString2 = optJSONArray.getJSONObject(0).optString("download_url", "");
                    if (optString2.length() > 0) {
                        JSONObject jSONObject2 = new JSONObject();
                        jSONObject2.put("User-Agent", UA);
                        jSONObject2.put("Referer", "https://pan.quark.cn/");
                        jSONObject2.put("Cookie", trim);
                        long currentTimeMillis = System.currentTimeMillis();
                        if (currentTimeMillis - lastProbeOk > 300000) {
                            int probeUrl = probeUrl(optString2, UA, trim);
                            if (probeUrl == 403 || probeUrl == 401) {
                                lastProbeOk = 0L;
                                throw new Exception("夸克拒绝下载（Cookie 可能已过期）。请在书架里更新 Cookie");
                            }
                            if (probeUrl == 200 || probeUrl == 206) {
                                lastProbeOk = currentTimeMillis;
                            }
                        }
                        return ok().put("url", optString2).put("headers", jSONObject2);
                    }
                }
                str = "夸克未返回直链";
            } catch (Exception e) {
                String message = e.getMessage();
                if ((message == null ? "" : message).indexOf("Cookie") >= 0) {
                    throw e;
                }
                str = message;
            }
        }
        throw new Exception(str);
    }

    static JSONObject localList(JSONObject jSONObject) throws Exception {
        String optString = jSONObject.optString("treeUri", "");
        String optString2 = jSONObject.optString("documentId", jSONObject.optString("fid", ""));
        if (optString.length() == 0 || optString2.length() == 0) {
            throw new Exception("本地文件夹授权已失效，请重新添加");
        }
        Uri buildChildDocumentsUriUsingTree = DocumentsContract.buildChildDocumentsUriUsingTree(Uri.parse(optString), optString2);
        JSONArray jSONArray = new JSONArray();
        Cursor cursor = null;
        try {
            try {
                Cursor query = PlayerService.appCtx.getContentResolver().query(buildChildDocumentsUriUsingTree, new String[]{"document_id", "_display_name", "mime_type", "_size", "last_modified"}, null, null, null);
                if (query == null) {
                    throw new Exception("系统没有返回文件夹内容");
                }
                int columnIndex = query.getColumnIndex("document_id");
                int columnIndex2 = query.getColumnIndex("_display_name");
                int columnIndex3 = query.getColumnIndex("mime_type");
                int columnIndex4 = query.getColumnIndex("_size");
                int columnIndex5 = query.getColumnIndex("last_modified");
                while (query.moveToNext()) {
                    String string = query.getString(columnIndex);
                    String string2 = query.getString(columnIndex2);
                    String string3 = query.getString(columnIndex3);
                    if (string != null && string2 != null && !string2.startsWith(".")) {
                        boolean equals = "vnd.android.document/directory".equals(string3);
                        String extOf = extOf(string2);
                        if (equals || isAudioExt(extOf)) {
                            JSONObject jSONObject2 = new JSONObject();
                            jSONObject2.put("id", string).put("documentId", string).put("path", string).put("name", string2).put("dir", equals).put("size", (columnIndex4 < 0 || query.isNull(columnIndex4)) ? 0L : query.getLong(columnIndex4)).put("mtime", (columnIndex5 < 0 || query.isNull(columnIndex5)) ? 0L : query.getLong(columnIndex5)).put("ext", extOf);
                            jSONArray.put(jSONObject2);
                        }
                    }
                }
                if (query != null) {
                    query.close();
                }
                return ok().put("items", jSONArray).put("total", jSONArray.length());
            } catch (SecurityException unused) {
                throw new Exception("文件夹授权已失效，请删除后重新添加");
            }
        } catch (Throwable th) {
            if (0 != 0) {
                cursor.close();
            }
            throw th;
        }
    }

    static boolean isAudioExt(String str) {
        return "mp3".equals(str) || "m4a".equals(str) || "m4b".equals(str) || "aac".equals(str) || "flac".equals(str) || "wav".equals(str) || "ogg".equals(str) || "opus".equals(str) || "wma".equals(str) || "ape".equals(str) || "amr".equals(str) || "mp4".equals(str) || "mkv".equals(str);
    }

    static JSONObject localResolve(JSONObject jSONObject) throws Exception {
        String optString = jSONObject.optString("treeUri", "");
        String optString2 = jSONObject.optString("documentId", jSONObject.optString("id", ""));
        if (optString.length() == 0 || optString2.length() == 0) {
            throw new Exception("缺少本地文件信息");
        }
        Uri buildDocumentUriUsingTree = DocumentsContract.buildDocumentUriUsingTree(Uri.parse(optString), optString2);
        boolean z = false;
        try {
            Iterator<UriPermission> it = PlayerService.appCtx.getContentResolver().getPersistedUriPermissions().iterator();
            while (true) {
                if (!it.hasNext()) {
                    break;
                }
                UriPermission next = it.next();
                if (next.getUri().equals(Uri.parse(optString)) && next.isReadPermission()) {
                    z = true;
                    break;
                }
            }
        } catch (SecurityException unused) {
        }
        if (!z) {
            throw new Exception("文件夹授权已失效，请重新添加");
        }
        return ok().put("url", buildDocumentUriUsingTree.toString()).put("headers", new JSONObject()).put("local", true);
    }

    static JSONObject webdavList(JSONObject jSONObject) throws Exception {
        String trimSlash = trimSlash(jSONObject.optString("base", ""));
        String optString = jSONObject.optString("user", "");
        String optString2 = jSONObject.optString("pass", "");
        String optString3 = jSONObject.optString("path", "/");
        if (trimSlash.length() == 0) {
            throw new Exception("缺少 WebDAV 地址");
        }
        if (optString3.length() == 0) {
            optString3 = "/";
        }
        if (!optString3.startsWith("/")) {
            optString3 = "/" + optString3;
        }
        HashMap hashMap = new HashMap();
        hashMap.put("Depth", "1");
        hashMap.put("Content-Type", "application/xml; charset=utf-8");
        if (optString.length() > 0) {
            StringBuilder sb = new StringBuilder("Basic ");
            sb.append(Base64.encodeToString((optString + ":" + optString2).getBytes("UTF-8"), 2));
            hashMap.put("Authorization", sb.toString());
        }
        JSONArray parseDav = parseDav(rawRequest(trimSlash + encodePath(optString3), "PROPFIND", hashMap, "<?xml version=\"1.0\" encoding=\"utf-8\"?><d:propfind xmlns:d=\"DAV:\"><d:prop><d:displayname/><d:resourcetype/><d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>".getBytes("UTF-8")).body, optString3);
        return ok().put("items", parseDav).put("total", parseDav.length());
    }

    static JSONObject webdavResolve(JSONObject jSONObject) throws Exception {
        String trimSlash = trimSlash(jSONObject.optString("base", ""));
        String optString = jSONObject.optString("user", "");
        String optString2 = jSONObject.optString("pass", "");
        String str = trimSlash + encodePath(jSONObject.optString("path", ""));
        JSONObject jSONObject2 = new JSONObject();
        if (optString.length() > 0) {
            StringBuilder sb = new StringBuilder("Basic ");
            sb.append(Base64.encodeToString((optString + ":" + optString2).getBytes("UTF-8"), 2));
            jSONObject2.put("Authorization", sb.toString());
        }
        jSONObject2.put("User-Agent", UA);
        return ok().put("url", str).put("headers", jSONObject2);
    }

    /* JADX WARN: Removed duplicated region for block: B:15:0x007c  */
    /* JADX WARN: Removed duplicated region for block: B:18:0x008d A[SYNTHETIC] */
    /* JADX WARN: Removed duplicated region for block: B:41:0x0025 A[SYNTHETIC] */
    /*
        Code decompiled incorrectly, please refer to instructions dump.
        To view partially-correct add '--show-bad-code' argument
    */
    static org.json.JSONArray parseDav(java.lang.String r13, java.lang.String r14) throws java.lang.Exception {
        /*
            Method dump skipped, instructions count: 279
            To view this dump add '--comments-level debug' option
        */
        throw new UnsupportedOperationException("Method not decompiled: com.minis.tingshu.Api.parseDav(java.lang.String, java.lang.String):org.json.JSONArray");
    }

    static String unxml(String str) {
        return str.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&apos;", "'").replace("&amp;", "&");
    }

    static String normPath(String str) {
        if (str == null) {
            return "";
        }
        String replace = str.replace('\\', '/');
        int indexOf = replace.indexOf(63);
        if (indexOf >= 0) {
            replace = replace.substring(0, indexOf);
        }
        while (replace.endsWith("/")) {
            replace = replace.substring(0, replace.length() - 1);
        }
        return replace;
    }

    static String baseName(String str) {
        int lastIndexOf = str.lastIndexOf(47);
        return lastIndexOf >= 0 ? str.substring(lastIndexOf + 1) : str;
    }

    static String extOf(String str) {
        int lastIndexOf = str.lastIndexOf(46);
        return lastIndexOf >= 0 ? str.substring(lastIndexOf + 1).toLowerCase() : "";
    }

    static class Resp {
        String body;
        int code;

        Resp() {
        }
    }

    static Resp rawRequest(String str, String str2, Map<String, String> map, byte[] bArr) throws Exception {
        Socket socket;
        long j;
        URL url = new URL(str);
        boolean equalsIgnoreCase = "https".equalsIgnoreCase(url.getProtocol());
        int port = url.getPort() > 0 ? url.getPort() : equalsIgnoreCase ? 443 : 80;
        if (equalsIgnoreCase) {
            SSLSocket sSLSocket = (SSLSocket) ((SSLSocketFactory) SSLSocketFactory.getDefault()).createSocket();
            sSLSocket.connect(new InetSocketAddress(url.getHost(), port), 15000);
            socket = sSLSocket;
        } else {
            Socket socket2 = new Socket();
            socket2.connect(new InetSocketAddress(url.getHost(), port), 15000);
            socket = socket2;
        }
        socket.setSoTimeout(25000);
        try {
            String file = url.getFile();
            if (file == null || file.length() == 0) {
                file = "/";
            }
            StringBuilder sb = new StringBuilder();
            sb.append(str2);
            sb.append(' ');
            sb.append(file);
            sb.append(" HTTP/1.1\r\n");
            sb.append("Host: ");
            sb.append(url.getHost());
            if (url.getPort() > 0) {
                sb.append(':');
                sb.append(url.getPort());
            }
            sb.append("\r\nConnection: close\r\n");
            sb.append("User-Agent: ");
            sb.append(UA);
            sb.append("\r\n");
            if (map != null) {
                for (Map.Entry<String, String> entry : map.entrySet()) {
                    sb.append(entry.getKey());
                    sb.append(": ");
                    sb.append(entry.getValue());
                    sb.append("\r\n");
                }
            }
            if (bArr == null) {
                bArr = new byte[0];
            }
            sb.append("Content-Length: ");
            sb.append(bArr.length);
            sb.append("\r\n\r\n");
            OutputStream outputStream = socket.getOutputStream();
            outputStream.write(sb.toString().getBytes("UTF-8"));
            if (bArr.length > 0) {
                outputStream.write(bArr);
            }
            outputStream.flush();
            BufferedInputStream bufferedInputStream = new BufferedInputStream(socket.getInputStream());
            String readLine = readLine(bufferedInputStream);
            if (readLine == null) {
                throw new Exception("服务器无响应");
            }
            String[] split = readLine.split(" ");
            Resp resp = new Resp();
            resp.code = split.length > 1 ? Integer.parseInt(split[1].trim()) : 0;
            HashMap hashMap = new HashMap();
            while (true) {
                String readLine2 = readLine(bufferedInputStream);
                if (readLine2 == null || readLine2.length() <= 0) {
                    break;
                }
                int indexOf = readLine2.indexOf(58);
                if (indexOf > 0) {
                    hashMap.put(readLine2.substring(0, indexOf).trim().toLowerCase(), readLine2.substring(indexOf + 1).trim());
                }
            }
            ByteArrayOutputStream byteArrayOutputStream = new ByteArrayOutputStream();
            String str3 = (String) hashMap.get("transfer-encoding");
            if (str3 == null || str3.toLowerCase().indexOf("chunked") < 0) {
                String str4 = (String) hashMap.get("content-length");
                if (str4 == null) {
                    byte[] bArr2 = new byte[8192];
                    while (true) {
                        int read = bufferedInputStream.read(bArr2);
                        if (read <= 0) {
                            break;
                        }
                        byteArrayOutputStream.write(bArr2, 0, read);
                    }
                } else {
                    try {
                        j = Long.parseLong(str4.trim());
                    } catch (Throwable unused) {
                        j = -1;
                    }
                    if (j >= 0) {
                        byteArrayOutputStream.write(readN(bufferedInputStream, (int) j));
                    }
                }
            } else {
                while (true) {
                    String readLine3 = readLine(bufferedInputStream);
                    if (readLine3 == null) {
                        break;
                    }
                    String trim = readLine3.trim();
                    if (trim.length() != 0) {
                        try {
                            int parseInt = Integer.parseInt(trim, 16);
                            if (parseInt == 0) {
                                break;
                            }
                            byteArrayOutputStream.write(readN(bufferedInputStream, parseInt));
                            readLine(bufferedInputStream);
                        } catch (Throwable unused2) {
                        }
                    }
                }
            }
            byte[] byteArray = byteArrayOutputStream.toByteArray();
            String str5 = (String) hashMap.get("content-encoding");
            if (str5 != null && str5.toLowerCase().indexOf("gzip") >= 0) {
                ByteArrayOutputStream byteArrayOutputStream2 = new ByteArrayOutputStream();
                GZIPInputStream gZIPInputStream = new GZIPInputStream(new ByteArrayInputStream(byteArray));
                byte[] bArr3 = new byte[8192];
                while (true) {
                    int read2 = gZIPInputStream.read(bArr3);
                    if (read2 <= 0) {
                        break;
                    }
                    byteArrayOutputStream2.write(bArr3, 0, read2);
                }
                byteArray = byteArrayOutputStream2.toByteArray();
            }
            resp.body = new String(byteArray, "UTF-8");
            if (resp.code == 401) {
                throw new Exception("WebDAV 用户名或密码错误 (401)");
            }
            if (resp.code == 404) {
                throw new Exception("WebDAV 路径不存在 (404)");
            }
            if (resp.code < 400) {
                return resp;
            }
            throw new Exception("WebDAV 返回 " + resp.code);
        } finally {
            try {
                socket.close();
            } catch (Throwable unused3) {
            }
        }
    }

    static String readLine(InputStream inputStream) throws Exception {
        int read;
        StringBuilder sb = new StringBuilder();
        while (true) {
            read = inputStream.read();
            if (read == -1 || read == 10) {
                break;
            }
            if (read != 13) {
                sb.append((char) read);
            }
        }
        if (read == -1 && sb.length() == 0) {
            return null;
        }
        return sb.toString();
    }

    static byte[] readN(InputStream inputStream, int i) throws Exception {
        byte[] bArr = new byte[i];
        int i2 = 0;
        while (i2 < i) {
            int read = inputStream.read(bArr, i2, i - i2);
            if (read <= 0) {
                break;
            }
            i2 += read;
        }
        return bArr;
    }

    static JSONObject ok() throws Exception {
        return new JSONObject().put("ok", true);
    }

    static String readText(InputStream inputStream, String str) throws Exception {
        if (inputStream == null) {
            return "";
        }
        if (str != null && str.toLowerCase().indexOf("gzip") >= 0) {
            inputStream = new GZIPInputStream(inputStream);
        }
        ByteArrayOutputStream byteArrayOutputStream = new ByteArrayOutputStream();
        byte[] bArr = new byte[8192];
        while (true) {
            int read = inputStream.read(bArr);
            if (read <= 0) {
                inputStream.close();
                return new String(byteArrayOutputStream.toByteArray(), "UTF-8");
            }
            byteArrayOutputStream.write(bArr, 0, read);
        }
    }

    static String enc(String str) {
        try {
            return URLEncoder.encode(str, "UTF-8").replace("+", "%20");
        } catch (Throwable unused) {
            return str;
        }
    }

    static String encodePath(String str) {
        if (str == null) {
            return "/";
        }
        StringBuilder sb = new StringBuilder();
        String[] split = str.split("/");
        for (int i = 0; i < split.length; i++) {
            if (i > 0) {
                sb.append('/');
            }
            if (split[i].length() != 0) {
                sb.append(enc(split[i]));
            }
        }
        String sb2 = sb.toString();
        if (!sb2.startsWith("/")) {
            sb2 = "/" + sb2;
        }
        if (!str.endsWith("/") || sb2.endsWith("/")) {
            return sb2;
        }
        return sb2 + "/";
    }

    static String trimSlash(String str) {
        String trim = str == null ? "" : str.trim();
        while (trim.endsWith("/")) {
            trim = trim.substring(0, trim.length() - 1);
        }
        return trim;
    }

    static String safeDecode(String str) {
        try {
            return URLDecoder.decode(str, "UTF-8");
        } catch (Throwable unused) {
            return str;
        }
    }

    static String cut(String str, int i) {
        if (str == null) {
            return "";
        }
        if (str.length() <= i) {
            return str;
        }
        return str.substring(0, i) + "…";
    }
}
