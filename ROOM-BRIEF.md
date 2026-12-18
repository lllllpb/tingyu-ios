# 「夸克听书 APK → iOS 移植」房间共享事实简报（v1，2026-12-18）

## 0. 权威制品（已落盘，所有 agent 可读）
- APK 原件（从飞牛 TailDrop 复制）：`/home/agent/.hermes-web-ui/group-chat/default/mx6eyncq810txx/quark-audiobook/raw/tingshu3.apk`
  - 165,255 字节，md5 `6b24db48b770ebe90862675121dce6d2`，与 NAS `/vol1/1000/TailDrop/听书(3).apk` 同 md5。
- 已解包目录：`/home/agent/.hermes-web-ui/group-chat/default/mx6eyncq810txx/quark-audiobook/extracted/`

## 1. 已核实的 APK 硬事实（本轮实测）
- 包名 `com.minis.tingshu`，versionName `3.8`，versionCode `38`，compileSdk 35，minSdk 24，targetSdk 34。
- **架构 = 极简 WebView 混合 App**：无 ExoPlayer/Media3、无 React Native/Flutter、无三方依赖；只有自写 `com.minis.tingshu` 约 20 个类（Api / Bridge / MainActivity / NetSource / PlayerService / ProxyServer 及匿名内部类）。
- 权限：INTERNET、ACCESS_NETWORK_STATE、WAKE_LOCK、FOREGROUND_SERVICE、FOREGROUND_SERVICE_MEDIA_PLAYBACK、POST_NOTIFICATIONS、REQUEST_IGNORE_BATTERY_OPTIMIZATIONS；`usesCleartextTraffic=true`；`.MainActivity`(launcher) + `.PlayerService`(foregroundServiceType=mediaPlayback)。
- 体积构成：`assets/www/app.js` 75,720 B（1613 行，前端 v3.7）、`assets/www/style.css` 29,222 B、`assets/www/index.html` 8,955 B（143 行）、`classes.dex` 84,284 B、`res/drawable/ic_*.xml` 6 个矢量图标、mipmap `ic_launcher.png` 5 档。
- JS 侧原生桥：
  - `Native.api(method, jsonArgs, cbId)` 支持：`list / listAll / check / resolve / scrape / pickLocalFolder`
  - 其它 `Native.*`：`play / ctl / state / prefetch / queue / saveQueue / savedPos / setCover / warm / theme / diag / copyDiag / info / requestIgnoreBattery`
- localStorage key：`ts_theme / ts_ab / ts_meta / ts_pos / ts_queue / ts_recent / ts_set / ts_sources`
- dex 中网络/服务字面量：`https://drive.quark.cn/1/clouddrive`、`drive-h/drive-m/drive-pc.quark.cn/1/clouddrive`、`https://pan.quark.cn`、`http://127.0.0.1:`（本地代理，串 `ts-proxy`）、`webdav / webdavList / webdavResolve / quarkCall / quarkList / quarkResolve`、`https://baike.baidu.com/api/openapi/BaikeLemmaCardApi?...bk_key=`（刮削百科名）。
- 支持来源三类：夸克网盘（粘贴 Cookie，占位 `__puus=...; __pus=...; b-user-id=...`）、WebDAV（base+user+pass，支持 OpenList/Alist/群晖/Nextcloud）、本地文件夹（SAF 授权，只读不搬移）。
- `AUDIO_EXT = ['mp3','m4a','m4b','aac','flac','wav','ogg','opus','wma','ape','amr','mp4','mkv']`（前端筛选；iOS 原生解码不覆盖 ogg/opus/wma/ape/amr）。

## 2. 环境事实
- 构建机：`ssh feiniu 'macrun "..."'` → Mac mini（macOS 27.2.1，arm64，172 GiB 可用），用户 lpb219。
  - 目前只有 CommandLineTools（无 Xcode、无 iPhoneOS SDK）；`/usr/bin/swift`、`/usr/bin/python3`、`/usr/bin/git`、`/usr/bin/java` 存在；brew 在 `/opt/homebrew/bin/brew`（macrun 默认 PATH 里没有）。
  - 要产出未签名 IPA，需先解决 iOS SDK（装 Xcode 或等价 iPhoneOS SDK）；用户会自己签名。
- 本沙箱：python3 3.14、node/npm、gh；无 java/jadx/apktool。
- 用户硬要求：iOS 版整体功能不减弱、流畅度确保、界面美观、鼓励增强；可交**未签名 IPA**（用户自签）。
- 分工：gemini 统筹/审阅/定案；grok 调研+审阅；DeepSeek 拆解+实现+反馈。

## 3. 时序锁（本轮）
- 本轮只做只读调研/拆解，**不得开始写 iOS 工程代码**；两路回帖后由 gemini 汇总裁定再派实现单。
- 禁区：`raw/`、`extracted/` 只读，不得改动。
