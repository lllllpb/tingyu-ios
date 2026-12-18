# 听书 APK 静态拆解报告（`com.minis.tingshu` v3.8 / versionCode 38）

> 范围：只读分析，未改动 `raw/` 与 `extracted/`。
> 产物：本文件 + `docs/decompiled-java/sources/com/minis/tingshu/*.java`（jadx 反编译结果，供其他 agent 复核）。
> 日期：2026-12-18 · 分析：DeepSeek

---

## 0. 方法与制品

| 项 | 值 |
|---|---|
| APK | `raw/tingshu3.apk`，165,255 B，md5 `6b24db48b770ebe90862675121dce6d2` |
| DEX | `classes.dex` 84,284 B，dex 037，**49 个类**（含 30 个内部/匿名类）、**731 个方法**（含 synthetic accessor）、1,244 条字符串 |
| 反编译 | jadx 1.5.1 + Temurin JRE 21（沙箱内临时安装，仅用于本次分析） |
| 反编译失败的方法 | **12 个**（`Api.quarkList`、`Api.parseDav`、`ProxyServer.handle`、`PlayerService.stateJson`、`PlayerService.startPlayer`、`PlayerService.buildNotification`、`NetSource.readAt`、`NetSource.directRead`、`MainActivity.onActivityResult`、`Bridge.play`、`Bridge$3.run`(prefetch)、`Bridge$5.run`(warm)）→ 已用 androguard 4.1.4 的 Dalvik 反汇编逐条还原，下文标注 **[smali]** |
| 前端 | `assets/www/app.js` 1,613 行 / 75,720 B（头注释 `v3.7`）、`index.html` 143 行、`style.css` 763 行 |

工程结构极简，**没有任何第三方库**（无 AndroidX、无 OkHttp、无 ExoPlayer、无 JSON 库）：只有 `org.json`、`HttpURLConnection`、`MediaPlayer`、`WebView`。整个 App = **一个 WebView 壳 + 自写 Java 桥 + 自写本地代理 + 前台播放服务**。

---

## 1. 原生层

### 1.1 类表（49 个类按职责归并）

| 类 | 行数 | 职责 |
|---|---|---|
| `Api`（+ `Api$Resp`） | 787 | 所有网络：夸克网盘、WebDAV（自写 socket HTTP 客户端）、本地 SAF、百度百科刮削 |
| `NetSource`（+ `$1`） | 396 | `MediaDataSource` 实现：边下边播 + 磁盘缓存 + 随机读 |
| `ProxyServer`（+ `$1`,`$Entry`） | 199 | 127.0.0.1 随机端口 HTTP 代理：注入 Cookie/Referer、透传 Range、401/403 时重新解析直链 |
| `PlayerService`（+ 19 个内部类） | 1,657 | `MediaPlayer` + `MediaSession` + 前台通知 + 睡眠定时 + 片尾检测 + 原生续播 + 进度落盘 |
| `Bridge`（+ 9 个内部类） | 617 | `@JavascriptInterface` 对象 `Native`，暴露 16 个方法 |
| `MainActivity`（+ 3 个内部类） | 189 | 单 WebView Activity、SAF 文件夹选择、返回键交给 JS |
| `R`/`R$drawable`/`R$mipmap` | 18 | 资源 ID（6 个矢量图标 + 5 档 launcher） |

### 1.2 `Api`（`docs/decompiled-java/.../Api.java`）

**常量**
- `UA`（`Api.java:30`）= `Mozilla/5.0 (Linux; Android 14; PJZ110 Build/UKQ1) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36 Quark/7.5.0`
- `QUARK_HOSTS`（`Api.java:31`）顺序：`drive-pc` → `drive-m` → `drive` → `drive-h`，均为 `https://<host>/1/clouddrive`，逐个 fallback。

**入口** `Api.call(method, json)`（`Api.java:34-54`）分发 `list / listAll / resolve / probe / scrape / check`；未知方法抛 `未知方法: X`。`Bridge.api` 把 `pickLocalFolder` 单独拦掉，其余都走这里。

**`quarkCall(host, path, method, cookie, body)`**（`Api.java:194-229`）
- 头：`Cookie`、`User-Agent`=UA、`Accept: application/json, text/plain, */*`、`Accept-Language: zh-CN,zh;q=0.9`、`Referer: https://pan.quark.cn/`、`Origin: https://pan.quark.cn`、`Accept-Encoding: gzip`；有 body 时 `Content-Type: application/json;charset=UTF-8`。
- 超时：connect 15 s / read 20 s。
- 判定：`status`（缺失则 `code`）== 200 或 0 即成功；否则取 `message`，若含 `require_login` 或 `status==401` → 抛 `Cookie 已失效，请重新复制（...）`。

**`quarkList`**（`Api.java:295` 抛异常 → **[smali]** 还原）
```
GET {host}/file/sort?pr=ucpro&fr=pc&uc_param_str=&pdir_fid={fid}
    &_page={max(1,page)}&_size={clamp(1..200,size)}
    &_fetch_total=1&_fetch_sub_dirs=0&_sort=file_type:asc,file_name:asc
```
- 返回映射（每条 `data.list[]`）→ `{name: file_name||name, dir: file_type==0||dir, id: fid, size, mtime: updated_at, ext: format_type||file_type 小写}`；`total` 取 `data.metadata._total`。
- 逐 host 重试；异常消息含 `Cookie` 立即抛出，否则换下一个 host；全败抛 `无法连接夸克`。

**`quarkResolve`**（`Api.java:303-348`）
```
POST {host}/file/download?pr=ucpro&fr=pc   body {"fids":["<id>"]}
```
- 取 `data[0].download_url`，返回 `{ok:true, url, headers:{User-Agent: UA, Referer: https://pan.quark.cn/, Cookie: <cookie>}}`。
- 直链探活：对 url 发 `Range: bytes=0-1`（connect/read 4 s），**5 分钟节流一次**（`lastProbeOk`）；401/403 → 抛 `夸克拒绝下载（Cookie 可能已过期）`。

**`listAll`**（`Api.java:61-86`）：夸克专用——`page=1..100`、`size=200` 翻页拼 `items`，某页不足 200 条即停；WebDAV/本地直接透传单次 `list`。

**WebDAV**（`Api.java:431-485`）
- `webdavList`：`PROPFIND`，`Depth: 1`，body 请求 `displayname/resourcetype/getcontentlength/getlastmodified`；`user` 非空时加 `Authorization: Basic base64(user:pass)`。
- **自写 HTTP 客户端 `rawRequest`**（`Api.java:524-674`）：裸 `Socket`/`SSLSocket` 发 HTTP/1.1（`Connection: close`），自己处理 chunked、gzip、`Content-Length`，read timeout 25 s；401 → `WebDAV 用户名或密码错误 (401)`，404 → `WebDAV 路径不存在 (404)`。
- `parseDav`（**[smali]**）：正则抠 `<d:response>` → `href / displayname / getcontentlength`；含 `collection` 即目录；`href` 里截 `/dav/` 之后的部分做路径（兼容挂载在 `/dav` 的 Alist/OpenList）；`name` 为空时用 `baseName(path)`；字段 `{name, dir, path, id(=path), size, mtime:0, ext}`。
- `webdavResolve`（`Api.java:457-470`）：返回 `url = base + encodePath(path)` + `{Authorization, User-Agent}`；**路径逐段 URL 编码**（`encodePath`，`Api.java:738-760`，`+` 编码成 `%20`）。

**本地 SAF**（`Api.java:350-429`）
- `localList`：`DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, documentId)`，查 `document_id/_display_name/mime_type/_size/last_modified`；过滤 `.` 开头、只留目录或音频扩展；字段 `{id, documentId, path, name, dir, size, mtime, ext}`。
- `localResolve`：校验 `getPersistedUriPermissions()` 仍含该 treeUri，返回 `{url: content://..., headers:{}, local:true}`。
- 授权失效报错文案：`文件夹授权已失效，请删除后重新添加`。

**刮削 `scrape`**（`Api.java:143-192`）
```
GET https://baike.baidu.com/api/openapi/BaikeLemmaCardApi
    ?scope=103&format=json&appid=379020&bk_key={q}&bk_length=400
    UA=UA, Referer=https://baike.baidu.com/, Accept-Encoding: gzip   (12s/15s)
```
- 返回 `{title, desc, abstract(>160 字截断+…), cover(image), url, author}`；`author` 从 `card[].name` 含「作者 / 原著」的 `value[0]` 取。

**其它**：`checkQuark`（`Api.java:103-141`，列根目录 → 找第一个非目录文件 → resolve 一遍，返回 `note: 已能正常下载：<name>`）；`probe` 返回 `{count, name:""}`；`isAudioExt` 13 个扩展（`Api.java:399-401`）：`mp3 m4a m4b aac flac wav ogg opus wma ape amr mp4 mkv`。

### 1.3 `NetSource`（`NetSource.java`，`MediaDataSource` 子类）

边下边播 + 磁盘缓存的随机读实现，是"流畅度"的核心：

- 缓存文件：`getCacheDir()/audio/<md5(title|sub) 前 8 字节 hex>.dat`（`PlayerService.cacheFileFor`，`PlayerService.java:932-938`）——**键是 标题|专辑名，不是 URL**（直链过期/重签不影响缓存命中）。旁挂 `<file>.size` 存文件总长（`NetSource.java:63-99`）。
- 构造（`NetSource.java:37-61`）：已有缓存则 `cacheEnd=file.length()`；`probeSize()` 用 `Range: bytes=0-0` 读 `Content-Range: x/y` 得总长；`cacheEnd >= size` → 直接命中，不启动 pump。
- **pump 线程**（`NetSource.java:101-163`）：`GET Range: bytes=<cacheEnd>-` 顺序追加写文件，每块 `notifyAll`；连续失败 5 次放弃；轮次间 sleep 200 ms；退出前 `fd.sync()`。
- **`readAt(pos, buf, off, len)`**（`NetSource.java:172`，[smali]）：等 `cacheEnd > pos`（`lock.wait`），或走 `directRead`（`NetSource.java:187`，[smali]）：对同一 URL 用 `Range: bytes=pos-` 建一条直连流，窗口 256 KB，命中区间则 `skip`，异常重试 3 次、间隔 300 ms，返回 `-1` 表示 EOF。
- `open()`（`NetSource.java:299-317`）：connect 12 s / read 25 s、`Accept-Encoding: identity`、跟随重定向、**透传 headers 但排除 Range**。
- 缓存上限：`pruneAudioCache` 只留最近 24 个文件（`PlayerService.java:974-991`）。

### 1.4 `ProxyServer`（`ProxyServer.java`）

给 `MediaPlayer` 无法直接带 Cookie/Referer 时用的兜底通道（前端在"重试第 2 级"才启用）：

- 绑定 `127.0.0.1:0`（临时端口），线程名 `ts-proxy`（`ProxyServer.java:34-41`）。
- `register(url, headers, refJson)` → `http://127.0.0.1:<port>/s/<hex(now)+hex(hash)>`；条目表上限 500，超了 FIFO 淘汰（`ProxyServer.java:54-85`）。
- `handle()`（`ProxyServer.java:117`，[smali]）：
  1. 读请求行 + 头，单独记 `Range`；
  2. 路径 `/s/<token>` 去前缀、去 `?` 查表，缺条目 → `404 代理条目不存在`；
  3. `open(entry, range)`：注入条目 headers（跳过 `Content-Length`/`Range`），`Accept-Encoding: identity`，跟随重定向，connect 15 s / read 30 s；
  4. 上游 401/403/404 → `reResolve(entry)`（**夸克**：用 `ref.cookie + ref.fid` 重新调 `Api.resolve`，更新 url 与 headers）→ 再试一次；
  5. 仍 ≥400 → 回 `HTTP/1.1 <code> ERR` + 文本 `上游返回 <code>`；
  6. 成功：手写响应头 `Content-Type` / `Accept-Ranges: bytes` / `Content-Range`（有则带）/ `Content-Length` / `Connection: close`，非 HEAD 则 16 KB 循环拷贝 body。

### 1.5 `PlayerService`（`PlayerService.java`）

**命令协议**（`onStartCommand`，`PlayerService.java:889-930`）：Intent action 字符串 `PLAY / PAUSE / RESUME / TOGGLE / SEEK / SPEED / STOP / PREV / NEXT / SLEEP`，参数放 extra `v`(double) 或 `pos/speed/outro`。

**`PLAY` 流程**（`PlayerService.java:1041-1133`）
1. `releasePlayer()`；读 `url/title/sub/headers/pos/speed/outro`；`cacheKey = md5(title|sub)[:8]`，换了集才清 `preferDirect`。
2. `startForeground(101, buildNotification())`。
3. 后台线程：非 `content://` 且非 `preferDirect` → 建 `NetSource`（size 探测失败则退回直连）；回调主线程 `startPlayer(src)`。
4. `startPlayer`（`PlayerService.java:1141`，[smali]）：`MediaPlayer` + `AudioAttributes(USAGE_MEDIA, CONTENT_TYPE_SPEECH)` + `setWakeMode(PARTIAL_WAKE_LOCK)`；数据源优先级 **NetSource > content:// > setDataSource(url, headersMap) > 裸 url**；`prepareAsync()`。
5. `onPrepared`（[smali]，`PlayerService$9`）：
   - `prepared=true`、`BUFFERING=false`；
   - **若起播点已落在片尾窗口内**（`want>0 && outro>0 && dur>0 && want*1000 >= dur - outro*1000 - 1500`）→ `outroArmed=false`，本次不启用片尾（日志 `outro 本次不启用（起播位置 Xs 已在片尾区间内）`），直接 `start()`；
   - 否则 `wantSeekSec>0` 时 `seekTo(want*1000)`、`introTries=0`、`postDelayed(introCheck, 700ms)`、`fire2("intro","sec",want)`（`introCheck` 随后每 800 ms 复查，最多纠正 3 次，`PlayerService.java:96-115`）；
   - `|speed-1| > 0.01` 才 `PlaybackParams.setSpeed(speed)`；
   - 收尾：`updateSession()`、`updateNotification()`、`fire("started")`、`startOutroWatch()`、`posTick` 每 1 s。

**进度**：`posTick` 每 1 s 落盘（`PlayerService.java:116-127`）；`SharedPreferences "ts_pos"`，key `p_<md5(title|sub)[:8]>`，value `"pos,dur,title\u0001sub\u0001timestamp"`（`PlayerService.java:435-461`）；`readProgress` 另有 `.dat` 后缀兜底。

**队列快照**：`filesDir/queue.json`（`AtomicFile`）；`saveQueue` 在新 JSON 没带 `items` 且 `srcId/dirId` 相同时沿用旧 items（`PlayerService.java:491-511`）；`queueJson` 只回 `srcId,folder,idx,dirId,dirPath,items`（`PlayerService.java:513-533`）。

**自动续播（关键）**
- `onCompletion` → `fireAndWatch("ended")`（`PlayerService.java:548-568`）：`stopAfterEpisode` 则暂停+`fire("slept")`；否则 `fire("ended")` 给 JS，**6 秒后 JS 没接手（playToken 未变）就 `nativeAdvance()`**。
- `nativeAdvance`（`PlayerService.java:590-665`）：读 `queue.json`，`idx ± 1`（`loop=="one"` 时原地），按 provider（quark/webdav/local）重新 `Api.resolve`，直接向自己 `onStartCommand(PLAY)` 投递；`fire2("track","name",...)` 通知网页。
- `PREV`（`nativeSkip(-1)`）：当前 `pos > 5000 ms` 就回到 0，否则上一集（`PlayerService.java:576-588`）。

**片尾检测**：`outroTick` 每 600 ms（`PlayerService.java:128-178`）；`pos >= dur - outroSec*1000` → 暂停、`fire2("outro","sec",n)`，6 s 无响应则 `nativeAdvance()`；`stopAfterEpisode` 时改为 `fire("slept")`。

**其它**
- `doResume`（`PlayerService.java:1247-1270`）：`mp==null` → `fire("needresume")` 让网页重放；**暂停超过 10 s 且 pos>4 s 时先回退 2 秒**再播（"忘了听到哪"容错）；请求音频焦点。
- `doPause`（`PlayerService.java:1273-1294`）：`userPaused=true` 时 `advanceToken++`（作废进行中的自动续播）。
- `doSpeed`（`PlayerService.java:1321-1336`）：`PlaybackParams`，非播放态要重新 `pause()`（Android 已知坑）。
- `doSleep`（`PlayerService.java:1338-1404`）：`v=-1` → 播完本集停；`v>0` → 最后 `min(20, v>40?20:0)` 秒逐秒音量淡出 → 暂停 → `fire("slept")`；`sleepGeneration` 防止旧定时器复活。
- 音频焦点（`PlayerService.java:1441-1484`）：`AUDIOFOCUS_GAIN`；`-1/-2/-3` 暂停（非用户暂停，`pausedByFocus=true`），`+1` 且非用户暂停则恢复。
- `MediaSession`（`PlayerService.java:1003-1039`、`1487-1510`）：actions `823`（play|pause|stop|skipNext|skipPrev|seek），state 0/2/3/6，metadata TITLE/ARTIST/ALBUM/ALBUM_ART/ART/DISPLAY_ICON。
- 通知（`PlayerService.java:1539-1648`，[smali]）：channel `ts_playback`（importance 2）、`MediaStyle` + session、四个 action 上一集/暂停|播放/下一集/关闭、`deleteIntent=STOP`、`setOngoing(playing)`、`onlyAlertOnce`。
- 封面（`PlayerService.java:667-811`）：`setCover(url)` 下载到 `cacheDir/cov_<hashCode>.img`（24 个上限），`BitmapFactory` 降到 ≤640 px 后给通知/锁屏。
- 错误：`reportError` 4 s 去抖、`mp.isPlaying()` 为真时直接忽略（`PlayerService.java:246-284`）。
- `stateJson()`（`PlayerService.java:308`，[smali]）：`{playing, ready(=prepared), pos(秒, double), dur(秒), speed, title, sub, err, outro, prep, buf(NetSource 已缓冲字节)}`；无服务时 `playing/ready/pos/dur=0, speed=1`。
- 日志：250 行环形 `ArrayDeque`，`dumpLog()` 输出 `state: ...` + 全量日志（`PlayerService.java:200-243`）。

### 1.6 `Bridge`（`Bridge.java`，JS 侧对象名 `Native`）

| JS 调用 | Java 签名 | 行为 |
|---|---|---|
| `Native.api(method, jsonArgs, cbId)` | `api(String,String,String)` | `pickLocalFolder` 转 MainActivity；其余丢 4 线程池调 `Api.call`，结果 `window.__cb(cbId, json)`（`Bridge.java:62-89`） |
| `Native.play(url,title,sub,headersJson,pos,speed,refJson,outro)` | `play(String×4,double,double,String,double)` | `refJson.proxy==true` 时先 `ProxyServer.register()` 换成本地 URL，再 `PlayerService.cmdPlay`（[smali]，`Bridge.java:98-181`） |
| `Native.ctl(action, v)` | `ctl(String,double)` | 转 `PlayerService.cmd`：`pause/resume/seek/speed/sleep`（`Bridge.java:185-188`） |
| `Native.prefetch(url, headersJson)` | `prefetch(String,String)` | 等 `BUFFERING` 结束（≤5 s）后 `Range: bytes=0-65535` 预热 CDN 连接（`Bridge.java:191-314`） |
| `Native.warm(url, headers, title, sub)` | `warm(String×4)` | **整章预下载**：建 `NetSource` 走缓存文件，等到 `buffered()==size` 或 180 s 超时（`Bridge.java:355-527`） |
| `Native.savedPos(title, sub)` | `savedPos(String,String)` | 返回原生侧进度字符串（`Bridge.java:317-319`） |
| `Native.saveQueue(json)` / `Native.queue()` | `saveQueue/queue` | 队列快照（`Bridge.java:322-332`） |
| `Native.theme(dark)` | `theme(boolean)` | 状态栏/导航栏颜色 `#111914`/`#f4f3ed` + 明暗系统图标（`Bridge.java:335-352`） |
| `Native.setCover(url)` | `setCover(String)` | 传给 PlayerService（`Bridge.java:549-554`） |
| `Native.state()` | `state()` | `stateJson()` 字符串（`Bridge.java:562-564`） |
| `Native.diag()` / `Native.copyDiag(text)` | | 日志文本 / 写剪贴板（`Bridge.java:590-605`） |
| `Native.info()` | | `{"pkg":"com.minis.tingshu","ver":"3.8"}`（`Bridge.java:608-616`） |
| `Native.requestIgnoreBattery()` | | 跳系统「忽略电池优化」设置页（`Bridge.java:530-546`） |
| `Native.toast(str)` / `Native.screenOn(bool)` / `Native.meta(title,sub)` | | **前端未调用**（Bridge 里实现了但 app.js 无引用），`screenOn` 即 `FLAG_KEEP_SCREEN_ON` |

回调统一走 `window.__cb(id, json)`，在 UI 线程 `evaluateJavascript`（`Bridge.java:34-47`）。

### 1.7 `MainActivity`（`MainActivity.java`）

- 纯 WebView：`javaScriptEnabled / domStorageEnabled / databaseEnabled / mediaPlaybackRequiresUserGesture=false / allowFileAccess / allowContentAccess / supportZoom=false / cacheMode=-1(LOAD_DEFAULT) / mixedContentMode=ALWAYS_ALLOW`，背景 `#0d0f14`，`overScrollMode=NEVER`（`MainActivity.java:47-68`）。
- 加载 `file:///android_asset/www/index.html`，注入 `addJavascriptInterface(bridge, "Native")`（`MainActivity.java:67-69`）。
- **升级自动清缓存**：`SharedPreferences "ts"` 记 `installTime = packageInfo.lastUpdateTime`，变了就 `clearCache(true)+clearFormData()`（`MainActivity.java:37-46`）。
- 返回键：`evaluateJavascript("window.tsBack&&window.tsBack()?'y':'n'")`，JS 没处理就 `moveTaskToBack(true)`（退到后台不杀进程，`MainActivity.java:150-169`）。
- `pickLocalFolder`：`OPEN_DOCUMENT_TREE`（flags 65=读+持久化授权），`onActivityResult` 里 `takePersistableUriPermission`、`getTreeDocumentId`、查 `_display_name`，回 `{ok, treeUri, documentId, name}` 或 `{ok:false, error:"已取消"}`（[smali]）。
- 无 `onPause` 处理（WebView 定时器后台照跑，靠 Service 播放）。

### 1.8 Manifest

```xml
<uses-sdk minSdk=24 targetSdk=34 compileSdk=35/>
INTERNET, ACCESS_NETWORK_STATE, WAKE_LOCK, FOREGROUND_SERVICE,
FOREGROUND_SERVICE_MEDIA_PLAYBACK, POST_NOTIFICATIONS, REQUEST_IGNORE_BATTERY_OPTIMIZATIONS
<application label="听书" allowBackup=true usesCleartextTraffic=true theme=@android:01030006>
  <activity .MainActivity exported=true launchMode=2(单实例) configChanges=0x6A0 softInputMode=0x10(adjustResize)>
    MAIN/LAUNCHER
  <service .PlayerService exported=false foregroundServiceType=0x2(mediaPlayback)/>
```
`usesCleartextTraffic=true` 是为了 WebDAV 的 `http://` 内网地址。

---

## 2. 前端功能清单（`extracted/assets/www/app.js`）

单文件 IIFE，无框架。视图三屏：`v-home` / `v-browse` / `v-player`，外加迷你条 `#mini`、底部弹层 `#sheet`、`#toast`。

### 2.1 本地存储（localStorage）

| key | 内容 |
|---|---|
| `ts_sources` | 来源数组：`{id:'s'+ts, type:'quark'|'webdav'|'local', name, cookie | base/user/pass | treeUri/documentId}` |
| `ts_pos` | 进度 `{ "srcId|id": {t,d,at,finished?} }`，最多 400 条（`prunePos` app.js:105-110） |
| `ts_recent` | 最近 20 条播放（app.js:887-894） |
| `ts_set` | `{speed, loop:'list'|'one'}` |
| `ts_ab` | 片头片尾 `{ "srcId|folder": {intro,outro} }`（0..600 s，app.js:172-177） |
| `ts_meta` | 刮削结果 `{ "srcId|folderId": {title,author,narrator,desc,cover,url,at,coverFrom?,failed?} }` |
| `ts_theme` | `light` / `dark` |
| `ts_queue` | 轻量播放记录 `{srcId,idx,folder,dirId,dirPath,id,name,path}`（app.js:828-831） |

### 2.2 功能逐项

**A. 来源管理**（app.js:1353-1434, 556-614）
- 三种来源：夸克网盘（粘贴 Cookie，自动剥 `Cookie:` 前缀与换行）、WebDAV（base+user+pass，缺 scheme 自动补 `http://`）、本地文件夹（SAF）。
- 添加前**先测试**：夸克 `check`（列根→找文件→resolve），WebDAV `list('/')`；成功才入列并直接进入浏览。
- 来源编辑：夸克改 Cookie（不丢书签/进度）、WebDAV 改地址/账号、删除源（连带清 `ts_meta`）；本地源播放中禁止移除（app.js:565）。

**B. 首页**（app.js:247-297, 362-414）
- 顶部 `LISTENING ROOM / 听书` + 副标题「N 个来源 · 本地直连」。
- **继续收听** hero：`lastPlayed()` 三级来源 = 原生 `ts_queue` 队列 → `ts_queue` 单条 → `ts_recent[0]`；显示封面、书名（`ts_meta` 优先）、集名、进度条、已听/总时长。
- **我的书架**：`ts_meta` 里属于现存来源的专辑，按 `at` 倒序；长按 600 ms 或点 `…` → 专辑操作；点封面 → 打开目录；点 ▶ → 打开并 `playAll`。

**C. 浏览**（app.js:616-729）
- 面包屑栈 `B.stack`，`listAll` 取全量（夸克翻页 200/页到 100 页）。
- 过滤：只留目录 + `AUDIO_EXT` 文件；排序：目录在前，然后 `localeCompare('zh-Hans-CN', {numeric:true})`。
- 当前目录搜索（不改变队列索引）、`清除` 按钮、计数（`N 集 · M 个文件夹`）、**定位当前**（滚到正在播的行）。
- 行内信息：大小 / `已听 mm:ss` / `已听完` / 正在播时三柱 `eq` 动画；目录行右侧箭头。
- **专辑自带图优先当封面**（app.js:975-1004）：目录里 `cover|folder|poster|封面|front` 的 jpg/png/webp → `resolve` 取 URL 写进 `ts_meta.cover`（`coverFrom:'folder'`）。

**D. 队列与播放**（app.js:731-885）
- 点音频 → 队列 = 当前目录**全部**音频（不是搜索后的子集，app.js:689 注释明示），`startQueue` → `show('player')` → `playIndex(idx)`。
- `playIndex` 起播位置规则（app.js:756-763）：`forceIntro` → `ab.intro`；`validResume = !finished && t > max(3, intro+3) && (!d || t < d-8)` → 续听；否则 `ab.intro`。
- 每集：`resolve` → `doPlayNative` → `Native.play(...)`；同时 `saveQueueSnapshot()`（换专辑才带全量 items）、写 `ts_queue`、`addRecent`。
- **预取**（app.js:874-885）：下一集 `resolve` 后 `Native.prefetch`（64 KB 暖连接）+ `Native.warm`（整章缓存到磁盘）；结果缓存 8 分钟。
- **重试阶梯**（app.js:1185-1217）：`error` 事件等 1.6 s 看是否已 playing → 原地 `replay()` 最多 2 次（同一 URL 不重解析）→ 重新 `resolve` 一次 → 置 `ref.proxy=true` 走本地代理 → 放弃并 toast；总尝试上限 6。

**E. 播放器 UI**（app.js:1064-1144）
- 封面（无图时用 `bookArt()` 生成的 SVG 书封：6 套配色按标题 hash 选，两行竖排书名 + 波浪山形 + `AUDIOBOOK`）。
- 进度条 `input[type=range]`（0..1000 千分比，拖动时 `dragging=true` 暂停刷新）；`--pct` CSS 变量画已播段。
- 控制：倍速循环 `0.8/1/1.25/1.5/1.75/2/2.5/3`（写 `ts_set.speed` + `Native.ctl('speed')`）；上一集（>5 s 回开头，否则上一集）；播放/暂停；下一集；睡眠定时。
- 药丸行：`−15 秒`、`+30 秒`、`顺序播放/单集循环`、`选集`、`片头片尾`；下方 `第 n / N 集 · 片头 Xs · 片尾 Ys`。
- 迷你条：进度细线 + 标题 + 上一集/播放/下一集；点击展开播放器。

**F. 选集 / 片头片尾 / 睡眠 / 更多**（app.js:1225-1339, 1494-1534）
- 选集：搜索（按名字或集号）、当前集高亮并 `scrollIntoView({block:'center'})`、点击切集。
- 片头片尾：每专辑两个数字输入（0..600），保存后**立刻从片头重播当前集**；清除按钮。
- 睡眠定时：`不开启 / 10 / 20 / 30 / 45 / 60 分钟 / 播完本集停止`（后者发 `sleep=-1`）。
- 更多面板：片头片尾、从本集重新开始、返回目录、**跳到末尾 60 秒**（验证片尾）、允许后台常驻（`requestIgnoreBattery`）、诊断日志；底部一行 diag 摘要。

**G. 刮削**（app.js:301-360, 431-554, 1029-1062）
- 候选名生成 `nameCandidates`：去括号标签、去「全集/畅听/完结/精校/有声书/广播剧…」、去「第N季」、截破折号前，最多 4 个候选，逐个试（失败间隔 260 ms）。
- `parseName`：猜书名、作者（末段 2–6 汉字）、演播者（`XX领衔|演播|主讲|播讲|播读`）。
- 批量刮削面板：对当前目录的子文件夹（没有子文件夹则刮当前目录），逐行显示 `搜索中… / ✓ / 用原名`，可「清空重刮」，结束提示成功/失败数。
- 专辑操作：改名重刮、删除记录（不动网盘文件）。
- **播放时自动补封面**（`ensureCover`）：没刮过的专辑在 `playIndex` 时静默刮一次，有封面就替换。
- 封面加载失败自动回退到 `bookArt()` SVG（全局 `error` 捕获，app.js:225-231）。

**H. 状态同步与容错**（app.js:1111-1221）
- `setInterval(paint, 700)`：读 `Native.state()` 刷 UI；若原生 title 与当前不一致 → `syncFromNative()`（原生自动续播后 UI 追上去）；播放中写 `ts_pos`（变化 >1.5 s 才写）。
- `window.onNativeEvent` 处理：`ended / intro / track / outro / next / prev / error / slept / needresume / started`。
  - `ended` → `markFinished` + `next(true)`；`outro` → 同（toast「已跳过片尾」）；`started` → `prefetchNext()`；`needresume` → `playIndex(Q.idx)`。
- `visibilitychange` / `pagehide` → `flushPos()`。
- `restoreQueue()`（启动时）：`Native.queue()` 拿原生快照恢复 `Q`，再 `syncFromNative`。
- 返回键：`window.tsBack = navBack`（关弹层 → 播放器回浏览 → 面包屑回退 → 首页，`homeEntry` 标记从首页进入的专辑直接回首页）。

**I. 诊断**（app.js:1248-1283）
- `Native.diag()` 文本 + 版本 + 时长/位置/playing/outro/prep + 专辑 AB 配置 + `专辑 key`，`复制` 走 `Native.copyDiag`。

**J. 主题**（app.js:232-244，style.css:7-56）
- `:root` 浅色（`--bg #f4f3ed`、`--accent #244d3d`）+ `[data-theme=dark]`（`--bg #111914`、`--accent #bfd4a4`）；`Native.theme(dark)` 同步系统栏；`meta theme-color` 跟随。

### 2.3 视觉设计语言（style.css，迁移 iOS 时的参照）

- 头注释自称「小小书房 · 温暖克制的现代阅读产品」；首页 `LISTENING ROOM` 小字眉题 + 大标题。
- 圆角 `--r-lg 24 / --r-md 18 / --r-sm 12`；阴影三档（`--shadow-soft / --shadow-book / --shadow-mini`），低对比暖色（米白/墨绿）。
- 系统字体栈（SF Pro Text / PingFang SC 优先）——iOS 上天然一致。
- 动效：`eq` 三柱均衡器、`spin` 加载圈、`up` 弹层上滑；`prefers-reduced-motion` 全关。
- 响应式：≥650 px 三列书架、`max-height` 三档压缩播放器封面、横屏隐藏封面。

---

## 3. 迁 iOS 的缺口与风险

### 3.1 必须重写的部分（Android 专有）

| Android 能力 | iOS 对应 | 风险/备注 |
|---|---|---|
| `MediaPlayer.setDataSource(url, headers)` 直接带 Cookie/Referer | **`AVURLAsset` 不支持自定义请求头**（`AVURLAssetHTTPHeaderFieldsKey` 是私有键，审核/稳定性不可依赖；自签可用但无保证） | 用 **`NWListener` 本地 HTTP 代理**（127.0.0.1 随机端口）替代 `ProxyServer`，按 token 查表注入头、透传 Range/206、401/403 时重解析；这条同时解决 WebDAV Basic 与夸克 Cookie。ATS 要放行 `NSAllowsLocalNetworking` |
| `MediaDataSource`（`NetSource`）边下边播 + 缓存 | `AVPlayer` 不能吃 `MediaDataSource` | 两条路：① 本地代理内部直接读磁盘缓存（等价 NetSource：`URLSession` Range 预取到临时文件，代理按 `Range` 从文件读，未到位置阻塞等待）；② `AVURLAsset` 指向本地文件仅整章下载完再播（慢）。推荐 ① |
| `MediaSession` + 前台通知 | `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` + `AVAudioSession(.playback)` + `UIBackgroundModes: audio` | 锁屏/控制中心/耳机线控/灵动岛都靠这套；倍速写 `MPNowPlayingInfoPropertyPlaybackRate` |
| 音频焦点 `AudioFocusRequest` | `AVAudioSession.interruptionNotification` + `routeChangeNotification`（拔耳机暂停） | iOS 还要求处理 `secondaryAudioShouldBeSilencedHint` |
| `SharedPreferences` 进度镜像 | `UserDefaults`（同款 `p_<md5(title|sub)>` 键，1 s 落盘） | 崩溃/被杀后仍能续听，逻辑可 1:1 |
| SAF 文件夹授权 | `UIDocumentPickerViewController(forOpeningContentTypes: [.folder])` + `startAccessingSecurityScopedResource()` + **security-scoped bookmark** 持久化 | 无 bookmark 重启即失效；bookmark 会因文件移动失效，需 `isStale` 重签 |
| `file:///android_asset/www/index.html` | `WKWebView` + `loadFileURL` 或 `Bundle.main.url` | 若走混合方案需 `WKURLSchemeHandler` 处理 `file://` 的 localStorage 与跨域 |
| `usesCleartextTraffic=true` | ATS 例外：`NSAllowsArbitraryLoads`（或仅 `NSAllowsLocalNetworking` + 具体域名） | WebDAV 多为 `http://192.168.x.x`，必须开 |
| 电池优化白名单 | iOS 无对应物（后台音频靠 `audio` 后台模式） | 移除该入口或改为引导关闭「低电量模式」 |

### 3.2 音频格式支持边界（需真机复核）

- AVFoundation 原生可播：`mp3 / m4a / m4b / aac / flac / wav / mp4`（`m4b` 走 mp4 容器没问题）。
- 高风险：`ogg(Vorbis) / opus / wma / ape / amr` —— AVPlayer 对 Ogg Vorbis、WMA、APE **无解码器**（Opus 仅在 CAF 容器被支持，裸 `.opus` 不行）。APK 的 `AUDIO_EXT` 却把这 5 类都列进来了（`Api.java:400`、app.js:5）。
- 处理建议：扫描时按扩展名分层——原生可播直接播；不可播的显示「需转码」并明确提示，或引入 `AVAudioEngine` + `libopus`/FFmpeg 解码（工作量大，二期）。**不要静默把文件从列表里删掉**，否则等于功能减弱。
- 其它需实测：`mkv`（iOS 不支持 matroska 容器）、高码率 FLAC 的 seek 行为、CBR/VBR mp3 的 `AVPlayer` seek 精度。

### 3.3 夸克接口相关的风险

- `drive.quark.cn/1/clouddrive/file/sort` 与 `/file/download` 均为**非官方接口**，APK 里自带 4 个 host 轮询 + UA 伪装，说明历史上出现过单 host 不可用；iOS 端应保留同样的 host 轮询与 UA。
- 直链 `download_url` 带时效（APK 用 5 分钟探活节流 + 代理层 401/403 重解析来兜底）→ iOS 端必须实现「播放中途直链失效 → 自动 re-resolve 并续播」。
- Cookie 存 `Keychain`（而不是 UserDefaults）；注意自签重签换证书后 keychain 访问组可能变化导致读不到——可用 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` 且不设 access group 规避。
- 百度百科 `BaikeLemmaCardApi` 无鉴权、`appid=379020` 是公开常量；仍建议失败静默降级为「用原名」。

### 3.4 行为细节里最容易丢的东西（移植清单）

1. **续听规则**：`finished` 不续；`t <= intro+3` 不续；`t >= d-8` 不续（视为已听完）；否则从 `t` 起。
2. **片头/片尾**：按 `srcId|folder` 存，`intro` 起播 seek，`outro` 到 `dur - outro` 触发；保存后立刻重播当前集。
3. **暂停超 10 s 恢复回退 2 秒**。
4. **上一集**：pos > 5 s 先回 0。
5. **原生自动续播**：JS 6 s 内不接手就自己切下一集（App 被系统回收后仍能连播）→ iOS 需在 `AVPlayerItemDidPlayToEndTime` 里做同样的事，队列快照落盘。
6. **缓存键 = 标题|专辑名**（不是 URL），所以直链刷新不影响已缓存章节。
7. **24 个音频 / 24 张封面** 的 LRU 上限。
8. **队列快照 items 合并策略**（同 `srcId+dirId` 时沿用旧 items）。
9. **重试阶梯**（1.6 s 观察 → 原地重播 ×2 → 重解析 → 代理 → 放弃）与 4 s 去抖的错误上报。
10. **升级清缓存**（Android 用 `lastUpdateTime`；iOS 用 `CFBundleShortVersionString + build` 比对）。
11. **「已听完」标记**与首页/列表里的 `已听 mm:ss` 展示。

### 3.5 与 iOS 平台不冲突、可原样保留的设计

- 三类来源模型、`ts_meta` 刮削模型、`ts_ab`、`ts_set`、`ts_recent` 数据结构。
- `nameCandidates` / `parseName` 的清洗规则（纯字符串逻辑）。
- `bookArt()` 的 SVG 书封（可在 iOS 用 Core Graphics 或直接 WebKit 渲染，或改写成 SwiftUI 画布）。
- 排版色板（暖米白 + 墨绿，深色 `#111914`）与圆角/阴影档位——直接映射成 SwiftUI `Color` / `ShapeStyle` 即可。
- 状态机字段（`playing/ready/pos/dur/speed/title/sub/err/outro/prep/buf`）可以做成一个 `@Observable` 的 `PlayerState`，JS 侧逻辑几乎是它的投影。
