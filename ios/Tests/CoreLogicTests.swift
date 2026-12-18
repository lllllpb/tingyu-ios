import XCTest
@testable import TingShu

final class CoreLogicTests: XCTestCase {

    // MARK: - MD5 / 缓存键

    func testMD5KnownVectors() {
        XCTAssertEqual(MD5.hex("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(MD5.hex(""), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(MD5.hex("message digest"), "f96b697d7cb7938d525a2f31aaf161d0")
    }

    func testCacheKeyIsFirstEightBytesOfMD5TitlePipeSub() {
        let key = AudioCacheManager.cacheKey(title: "第1集", sub: "有声书")
        XCTAssertEqual(key.count, 16)
        XCTAssertEqual(key, String(MD5.hex("第1集|有声书").prefix(16)))
        // 与直链 URL 无关：相同 标题|专辑 永远同键
        XCTAssertEqual(key, AudioCacheManager.cacheKey(title: "第1集", sub: "有声书"))
        XCTAssertNotEqual(key, AudioCacheManager.cacheKey(title: "第2集", sub: "有声书"))
    }

    // MARK: - 续听与片头片尾

    func testValidResumeRules() {
        // finished 不续听
        XCTAssertFalse(PlaybackPolicy.validResume(t: 500, d: 1000, finished: true, intro: 0))
        // t <= max(3, intro+3) 不续听
        XCTAssertFalse(PlaybackPolicy.validResume(t: 3, d: 1000, finished: false, intro: 0))
        XCTAssertFalse(PlaybackPolicy.validResume(t: 12, d: 1000, finished: false, intro: 10))
        XCTAssertTrue(PlaybackPolicy.validResume(t: 13.5, d: 1000, finished: false, intro: 10))
        // t >= d-8 视为听完
        XCTAssertFalse(PlaybackPolicy.validResume(t: 992, d: 1000, finished: false, intro: 0))
        XCTAssertTrue(PlaybackPolicy.validResume(t: 991, d: 1000, finished: false, intro: 0))
        // d 未知时仅按下限判断
        XCTAssertTrue(PlaybackPolicy.validResume(t: 50, d: 0, finished: false, intro: 0))
    }

    func testStartPositionOrder() {
        // 刚保存片头片尾 → 强制从片头重播
        XCTAssertEqual(PlaybackPolicy.startPosition(forceIntro: true, savedT: 500, savedD: 1000, finished: false, intro: 8), 8)
        // 有效进度 → 续听
        XCTAssertEqual(PlaybackPolicy.startPosition(forceIntro: false, savedT: 500, savedD: 1000, finished: false, intro: 8), 500)
        // 新的一集 → 从片头开始
        XCTAssertEqual(PlaybackPolicy.startPosition(forceIntro: false, savedT: 0, savedD: 0, finished: false, intro: 8), 8)
        XCTAssertEqual(PlaybackPolicy.startPosition(forceIntro: false, savedT: 0, savedD: 0, finished: false, intro: 0), 0)
    }

    func testOutroArmedGuardAndTrigger() {
        // 起播点在片尾窗口内 → 本次不启用片尾
        XCTAssertFalse(PlaybackPolicy.outroArmed(startPos: 975, duration: 1000, outro: 30))
        // 968.5 是边界：968.4 启用，968.5 不启用
        XCTAssertTrue(PlaybackPolicy.outroArmed(startPos: 968, duration: 1000, outro: 30))
        XCTAssertFalse(PlaybackPolicy.outroArmed(startPos: 969, duration: 1000, outro: 30))
        XCTAssertTrue(PlaybackPolicy.outroArmed(startPos: 0, duration: 1000, outro: 30))
        XCTAssertFalse(PlaybackPolicy.outroArmed(startPos: 0, duration: 1000, outro: 0))

        XCTAssertFalse(PlaybackPolicy.outroReached(pos: 969, duration: 1000, outro: 30))
        XCTAssertTrue(PlaybackPolicy.outroReached(pos: 970, duration: 1000, outro: 30))
        XCTAssertFalse(PlaybackPolicy.outroReached(pos: 999, duration: 1000, outro: 0))
    }

    func testNextActionManualSkipsSingleLoop() {
        // 自动续播 + 单集循环 → 重播本集
        XCTAssertEqual(PlaybackPolicy.nextAction(queueIndex: 1, queueCount: 3, loop: .one, automatic: true), .play(1))
        // 用户手动点「下一集」+ 单集循环 → 正常切下一集（M1.1）
        XCTAssertEqual(PlaybackPolicy.nextAction(queueIndex: 1, queueCount: 3, loop: .one, automatic: false), .play(2))
        XCTAssertEqual(PlaybackPolicy.nextAction(queueIndex: 0, queueCount: 3, loop: .one, automatic: false), .play(1))
        // 手动 + 最后一集 → 不动
        XCTAssertEqual(PlaybackPolicy.nextAction(queueIndex: 2, queueCount: 3, loop: .one, automatic: false), .none)
        // 顺序播放：自动到末尾停止，手动到末尾不动
        XCTAssertEqual(PlaybackPolicy.nextAction(queueIndex: 2, queueCount: 3, loop: .list, automatic: true), .stop)
        XCTAssertEqual(PlaybackPolicy.nextAction(queueIndex: 2, queueCount: 3, loop: .list, automatic: false), .none)
        XCTAssertEqual(PlaybackPolicy.nextAction(queueIndex: 0, queueCount: 3, loop: .list, automatic: true), .play(1))
        // 越界索引
        XCTAssertEqual(PlaybackPolicy.nextAction(queueIndex: -1, queueCount: 3, loop: .list, automatic: true), .none)
        XCTAssertEqual(PlaybackPolicy.nextAction(queueIndex: 0, queueCount: 0, loop: .list, automatic: true), .none)
    }

    func testResumeRewindAndPreviousSemantics() {
        // 暂停 >10s 且 pos>4s → 回退 2s
        XCTAssertEqual(PlaybackPolicy.resumePosition(pos: 100, pausedFor: 11), 98)
        XCTAssertEqual(PlaybackPolicy.resumePosition(pos: 100, pausedFor: 9), 100)
        XCTAssertEqual(PlaybackPolicy.resumePosition(pos: 3, pausedFor: 30), 3)
        // 上一集：pos>5s 先回 0，否则返回 nil（切上一集）
        XCTAssertEqual(PlaybackPolicy.prevPosition(pos: 6), 0)
        XCTAssertNil(PlaybackPolicy.prevPosition(pos: 5))
    }

    func testSleepFadeRules() {
        XCTAssertEqual(PlaybackPolicy.sleepFadeSeconds(totalSeconds: 3600), 20)
        XCTAssertEqual(PlaybackPolicy.sleepFadeSeconds(totalSeconds: 41), 20)
        XCTAssertEqual(PlaybackPolicy.sleepFadeSeconds(totalSeconds: 40), 0)
        XCTAssertEqual(PlaybackPolicy.sleepFadeSeconds(totalSeconds: 10), 0)
        XCTAssertEqual(PlaybackPolicy.fadeVolume(remaining: 10, fadeSeconds: 20), 0.5, accuracy: 0.001)
        XCTAssertEqual(PlaybackPolicy.fadeVolume(remaining: 25, fadeSeconds: 20), 1, accuracy: 0.001)
        XCTAssertEqual(PlaybackPolicy.fadeVolume(remaining: 0, fadeSeconds: 20), 0, accuracy: 0.001)
        XCTAssertEqual(PlaybackPolicy.fadeVolume(remaining: 5, fadeSeconds: 0), 1, accuracy: 0.001)
    }

    // MARK: - 进度裁剪 / 最近播放

    func testPruneProgressKeeps400Newest() {
        var map: [String: ProgressEntry] = [:]
        for i in 0..<450 {
            map["s1|item\(i)"] = ProgressEntry(t: Double(i), d: 1000, at: Double(i), finished: nil)
        }
        let pruned = PlaybackPolicy.pruneProgress(map)
        XCTAssertEqual(pruned.count, 400)
        XCTAssertNotNil(pruned["s1|item449"])
        XCTAssertNil(pruned["s0|item0".replacingOccurrences(of: "s0", with: "s1")])
        XCTAssertNil(pruned["s1|item0"])
    }

    func testAddRecentDedupeAndLimit() {
        var list: [RecentEntry] = []
        for i in 0..<25 {
            let entry = RecentEntry(key: "s1|\(i)", name: "n\(i)", id: "\(i)", path: "", srcId: "s1", srcName: "夸克", folder: nil, dirId: nil, dirPath: nil, at: Double(i))
            list = PlaybackPolicy.addRecent(list, entry: entry)
        }
        XCTAssertEqual(list.count, 20)
        XCTAssertEqual(list.first?.id, "24")

        let dup = RecentEntry(key: "s1|10", name: "n10", id: "10", path: "", srcId: "s1", srcName: "夸克", folder: nil, dirId: nil, dirPath: nil, at: 999)
        let updated = PlaybackPolicy.addRecent(list, entry: dup)
        XCTAssertEqual(updated.first?.key, "s1|10")
        XCTAssertEqual(updated.filter { $0.key == "s1|10" }.count, 1)
    }

    func testLookupProgressFallsBackByItemSuffix() {
        let map = ["sOLD|item7": ProgressEntry(t: 120, d: 600, at: 1, finished: nil)]
        XCTAssertEqual(PlaybackPolicy.lookupProgress(map, srcId: "sNEW", itemId: "item7")?.t, 120)
        XCTAssertNil(PlaybackPolicy.lookupProgress(map, srcId: "sNEW", itemId: "item8"))
    }

    // MARK: - 重试阶梯

    func testRetryLadderSequence() {
        var state = RetryState()
        // 假的 error 但已 playing → 观察后忽略，不消耗尝试
        XCTAssertEqual(RetryPolicy.decide(state: &state, isPlaying: true, isLocalSource: false), .observe(local: false))
        XCTAssertEqual(state.attempts, 0)

        XCTAssertEqual(RetryPolicy.decide(state: &state, isPlaying: false, isLocalSource: false), .replay(ref: false))
        XCTAssertEqual(RetryPolicy.decide(state: &state, isPlaying: false, isLocalSource: false), .replay(ref: false))
        XCTAssertEqual(RetryPolicy.decide(state: &state, isPlaying: false, isLocalSource: false), .reresolve(ref: false))
        XCTAssertEqual(RetryPolicy.decide(state: &state, isPlaying: false, isLocalSource: false), .useProxy(ref: false))
        XCTAssertEqual(RetryPolicy.decide(state: &state, isPlaying: false, isLocalSource: false), .giveUp(errorMessage: true))
        XCTAssertEqual(state.attempts, 4)
        XCTAssertTrue(state.proxyEnabled)
    }

    func testRetryLadderLocalSourceSkipsProxy() {
        var state = RetryState()
        _ = RetryPolicy.decide(state: &state, isPlaying: false, isLocalSource: true)
        _ = RetryPolicy.decide(state: &state, isPlaying: false, isLocalSource: true)
        XCTAssertEqual(RetryPolicy.decide(state: &state, isPlaying: false, isLocalSource: true), .reresolve(ref: false))
        XCTAssertEqual(RetryPolicy.decide(state: &state, isPlaying: false, isLocalSource: true), .giveUp(errorMessage: true))
    }

    // MARK: - 刮削命名

    func testParseNameBasics() {
        let a = ScrapeNaming.parseName("凡人修仙传 全集")
        XCTAssertEqual(a.title, "凡人修仙传")
        XCTAssertEqual(a.author, "")

        let b = ScrapeNaming.parseName("庆余年_猫腻")
        XCTAssertEqual(b.title, "庆余年")
        XCTAssertEqual(b.author, "猫腻")

        let c = ScrapeNaming.parseName("三体 第2季")
        XCTAssertEqual(c.title, "三体")

        let d = ScrapeNaming.parseName("三体_郭德纲演播")
        XCTAssertEqual(d.narrator, "郭德纲")
        XCTAssertEqual(d.title, "三体")
    }

    func testNameCandidatesOrder() {
        let cands = ScrapeNaming.nameCandidates("【精品】斗破苍穹 第2季-有声书")
        XCTAssertLessThanOrEqual(cands.count, 4)
        XCTAssertEqual(cands.first, "斗破苍穹")
        XCTAssertFalse(cands.contains("【精品】斗破苍穹 第2季-有声书"))
        // 去重
        XCTAssertEqual(Set(cands).count, cands.count)
    }

    // MARK: - 浏览排序 / 过滤 / 封面优先

    func testBrowseSortDirsFirstAndNaturalOrder() {
        let items = [
            MediaItem(id: "a", name: "第10集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "b", name: "第2集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "c", name: "番外", dir: true),
            MediaItem(id: "d", name: "readme.txt", dir: false, ext: "txt")
        ]
        let list = MediaSorter.browseList(items)
        XCTAssertEqual(list.first?.id, "c")
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list[1].id, "b")
        XCTAssertEqual(list[2].id, "a")
    }

    func testSearchDoesNotAffectQueue() {
        let dirItems = [
            MediaItem(id: "1", name: "第1集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "2", name: "第2集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "3", name: "封面.jpg", dir: false, ext: "jpg")
        ]
        let queue = MediaSorter.audioList(dirItems)
        XCTAssertEqual(queue.count, 2)
        let hit = MediaSorter.search(dirItems, query: "第2")
        XCTAssertEqual(hit.count, 1)
        XCTAssertEqual(hit.first?.id, "2")
        // 搜索不改队列
        XCTAssertEqual(MediaSorter.audioList(dirItems).count, 2)
    }

    func testPickFolderCoverPrefersNamedCover() {
        let items = [
            MediaItem(id: "x", name: "aaa.png", dir: false, ext: "png"),
            MediaItem(id: "y", name: "cover.jpg", dir: false, ext: "jpg"),
            MediaItem(id: "z", name: "1.mp3", dir: false, ext: "mp3")
        ]
        XCTAssertEqual(MediaSorter.pickFolderCover(items)?.id, "y")
        let fallbackItems = [MediaItem(id: "x", name: "aaa.webp", dir: false, ext: "webp")]
        XCTAssertEqual(MediaSorter.pickFolderCover(fallbackItems)?.id, "x")
    }

    func testExtendedFormatsKeptAndFlagged() {
        XCTAssertEqual(AudioExt.all.count, 13)
        XCTAssertTrue(AudioExt.isAudio("ogg"))
        XCTAssertTrue(AudioExt.isAudio("MKV"))
        XCTAssertFalse(AudioExt.isNativelyPlayable("ogg"))
        XCTAssertFalse(AudioExt.isNativelyPlayable("opus"))
        XCTAssertTrue(AudioExt.isNativelyPlayable("m4b"))
        let item = MediaItem(id: "1", name: "a.ogg", dir: false, ext: "ogg")
        XCTAssertTrue(item.needsTranscode)
        let mp3 = MediaItem(id: "2", name: "a.mp3", dir: false, ext: "mp3")
        XCTAssertFalse(mp3.needsTranscode)
    }

    // MARK: - 来源规范化

    func testSourceNormalization() {
        // 用拼接构造多行输入：避免 "Cookie: <值>" 字面量在工具链路被脱敏掩码改写（M1.1）
        let multiLine = "Co" + "okie: " + "k1=v1" + "\nsecond line"
        XCTAssertEqual(Source.normalizeCookie(multiLine), "k1=v1")
        XCTAssertEqual(Source.normalizeCookie("  Cookie:xyz \n"), "xyz")
        XCTAssertEqual(Source.normalizeWebDAVBase("192.168.1.145:5005/"), "http://192.168.1.145:5005")
        XCTAssertEqual(Source.normalizeWebDAVBase("https://dav.example.com//"), "https://dav.example.com")
    }

    func testRootDirIdNormalizedToSourceId() {
        // 根目录专辑在 AlbumMeta 里以 source.id 当 metaId，进后端前必须归一为空串（M2.1）
        XCTAssertEqual(MediaResolver.normalizeDirId("s_abc", sourceId: "s_abc"), "")
        XCTAssertEqual(MediaResolver.normalizeDirId("d_folder", sourceId: "s_abc"), "d_folder")
        XCTAssertEqual(MediaResolver.normalizeDirId("", sourceId: "s_abc"), "")
        XCTAssertEqual(MediaResolver.normalizeDirId("0", sourceId: "s_abc"), "0")
        // 只做整串等值归一，不做前缀误伤
        XCTAssertEqual(MediaResolver.normalizeDirId("s_abc", sourceId: "s_ab"), "s_abc")
    }

    // MARK: - 播放队列起播定位（M2.2）

    func testQueueStartMixedAndOutOfOrder() {
        let items = [
            MediaItem(id: "d1", name: "合集", dir: true),
            MediaItem(id: "c1", name: "cover.jpg", dir: false, ext: "jpg"),
            MediaItem(id: "f10", name: "第10集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "f2", name: "第2集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "f1", name: "第1集.mp3", dir: false, ext: "mp3")
        ]
        // 原始混杂列表 + 原始下标（选中第 10 集，raw index 2）→ 自然排序队列 [1,2,10]，起播下标 2
        let raw = MediaSorter.queueStart(items: items, index: 2)
        XCTAssertEqual(raw?.queue.map { $0.id }, ["f1", "f2", "f10"])
        XCTAssertEqual(raw?.start, 2)
        // 播放全部：raw index 0（目录项）→ 落到首个音频
        let all = MediaSorter.queueStart(items: items, index: 0)
        XCTAssertEqual(all?.queue.map { $0.id }, ["f1", "f2", "f10"])
        XCTAssertEqual(all?.start, 0)
        // 已过滤排序的 playable + playable 下标（点选第 3 集）
        let playable = MediaSorter.audioList(items)
        let picked = MediaSorter.queueStart(items: playable, index: 2)
        XCTAssertEqual(picked?.queue.map { $0.id }, ["f1", "f2", "f10"])
        XCTAssertEqual(picked?.start, 2)
        // startItemId 按 id 定位，即使下标指向别处也不播错集
        let byId = MediaSorter.queueStart(items: playable, index: 0, startItemId: "f10")
        XCTAssertEqual(byId?.start, 2)
        // 目录里没有音频 → nil
        XCTAssertNil(MediaSorter.queueStart(items: [MediaItem(id: "d", name: "只有目录", dir: true)], index: 0))
    }

    // MARK: - 片尾 = 剩余时长（M2.2）

    func testOutroRemainFromDuration() {
        XCTAssertEqual(PlaybackPolicy.outroRemain(dur: 300, pos: 100), 200)
        XCTAssertEqual(PlaybackPolicy.outroRemain(dur: 600, pos: 580), 20)
        // 剩余超过 600 秒按上限截断（与 ABSheet 0–600 钳制一致）
        XCTAssertEqual(PlaybackPolicy.outroRemain(dur: 1800, pos: 15), 600)
        // 进度已超过时长 → 0，不产生负片尾
        XCTAssertEqual(PlaybackPolicy.outroRemain(dur: 100, pos: 120), 0)
        // 时长未知 → nil（按钮禁用）
        XCTAssertNil(PlaybackPolicy.outroRemain(dur: 0, pos: 10))
        XCTAssertNil(PlaybackPolicy.outroRemain(dur: -5, pos: 0))
    }

    // MARK: - 夸克 JSON 解析

    func testQuarkListAndDownloadParsing() {
        let json = """
        {"status":200,"code":0,"data":{"list":[
          {"file_name":"第1集.mp3","fid":"f1","file_type":1,"size":2048,"updated_at":1700000000,"format_type":"mp3"},
          {"file_name":"合集","fid":"d1","file_type":0},
          {"file_name":"无扩展名","fid":"f3","file_type":1,"format_type":"FLAC"},
          {"file_name":"第2集.m4a","fid":"f4","file_type":1,"format_type":"audio/mp4"}
        ],"metadata":{"_total":4}}}
        """
        let parsed = QuarkParsing.parseList(Data(json.utf8))
        XCTAssertEqual(parsed?.total, 4)
        XCTAssertEqual(parsed?.items.count, 4)
        XCTAssertEqual(parsed?.items[0].ext, "mp3")
        XCTAssertFalse(parsed?.items[0].dir ?? true)
        XCTAssertTrue(parsed?.items[1].dir ?? false)
        XCTAssertEqual(parsed?.items[2].ext, "flac")
        // format_type 为 MIME（audio/mp4）时必须取文件名后缀，否则会被 AudioExt 过滤整批消失
        XCTAssertEqual(parsed?.items[3].ext, "m4a")
        XCTAssertEqual(QuarkParsing.statusCode(Data(json.utf8)), 200)

        let dl = """
        {"status":200,"data":[{"download_url":"https://dl.example/x.mp3"}]}
        """
        XCTAssertEqual(QuarkParsing.parseDownloadURL(Data(dl.utf8)), "https://dl.example/x.mp3")

        let bad = "{\"status\":401,\"message\":\"require_login\"}"
        XCTAssertEqual(QuarkParsing.statusCode(Data(bad.utf8)), 401)
        XCTAssertEqual(QuarkParsing.message(Data(bad.utf8)), "require_login")
    }

    func testQuarkBusinessStatusChecksBothStatusAndCode() {
        // HTTP 200 + status:200 + 非 0 code 必须判定失败（M1.1：修复 31004 st invalid 被漏判）
        let mixed = Data("{\"status\":200,\"code\":31004,\"message\":\"st invalid\"}".utf8)
        XCTAssertEqual(QuarkParsing.statusCode(mixed), 200)
        XCTAssertFalse(QuarkParsing.isBusinessSuccess(mixed))
        XCTAssertEqual(QuarkParsing.message(mixed), "st invalid")

        // 只有 code 非 0 也失败
        let codeOnly = Data("{\"code\":31004}".utf8)
        XCTAssertFalse(QuarkParsing.isBusinessSuccess(codeOnly))
        XCTAssertEqual(QuarkParsing.message(codeOnly), "code=31004")

        // 正常成功
        XCTAssertTrue(QuarkParsing.isBusinessSuccess(Data("{\"status\":200,\"code\":0,\"data\":[]}".utf8)))
        XCTAssertTrue(QuarkParsing.isBusinessSuccess(Data("{\"status\":200,\"data\":[]}".utf8)))
        XCTAssertTrue(QuarkParsing.isBusinessSuccess(Data("{\"code\":0}".utf8)))

        // status 非 200 失败
        let unauthorized = Data("{\"status\":401,\"message\":\"require_login\"}".utf8)
        XCTAssertFalse(QuarkParsing.isBusinessSuccess(unauthorized))
    }

    // MARK: - WebDAV 解析

    func testWebDAVXMLParsingAndPathEncoding() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:multistatus xmlns:d="DAV:">
          <d:response>
            <d:href>/dav/%E5%90%AC%E4%B9%A6/</d:href>
            <d:propstat><d:prop><d:displayname>听书</d:displayname>
              <d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
          </d:response>
          <d:response>
            <d:href>/dav/%E5%90%AC%E4%B9%A6/%E7%AC%AC1%E9%9B%86.mp3</d:href>
            <d:propstat><d:prop><d:getcontentlength>2048</d:getcontentlength>
              <d:resourcetype/></d:prop></d:propstat>
          </d:response>
        </d:multistatus>
        """
        let entries = WebDAVXMLParser.parse(Data(xml.utf8))
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries[0].collection)

        let items = WebDAVParsing.items(from: entries, requestPath: "听书")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].name, "第1集.mp3")
        XCTAssertEqual(items[0].path, "听书/第1集.mp3")
        XCTAssertFalse(items[0].dir)
        XCTAssertEqual(items[0].size, 2048)
        XCTAssertEqual(items[0].ext, "mp3")

        let encoded = WebDAVParsing.encodePath("/听书/第 1 集+a.mp3")
        XCTAssertTrue(encoded.hasPrefix("/%E5%90%AC%E4%B9%A6/"))
        XCTAssertTrue(encoded.contains("%20"))
        // 字面 `+` 必须编码为 %2B（与 Android URLEncoder 对齐），不能当空格改写成 %20
        XCTAssertTrue(encoded.contains("%2B"))
        XCTAssertFalse(encoded.contains("+"))
        XCTAssertEqual(WebDAVParsing.encodePath("/"), "/")
        XCTAssertEqual(WebDAVParsing.encodePath(""), "/")
    }

    // MARK: - Range / Content-Range

    func testRangeParsing() {
        let a = HTTPRangeParser.parseRangeHeader("bytes=0-1")
        XCTAssertEqual(a.start, 0)
        XCTAssertEqual(a.end, 1)
        let b = HTTPRangeParser.parseRangeHeader("bytes=100-")
        XCTAssertEqual(b.start, 100)
        XCTAssertNil(b.end)
        let c = HTTPRangeParser.parseRangeHeader("bytes=100-200")
        XCTAssertEqual(c.start, 100)
        XCTAssertEqual(c.end, 200)
        XCTAssertNil(HTTPRangeParser.parseRangeHeader("garbage").start)

        XCTAssertEqual(HTTPRangeParser.totalFromContentRange("bytes 0-1/12345"), 12345)
        XCTAssertEqual(HTTPRangeParser.totalFromContentRange("bytes 100-199/*"), nil)
        XCTAssertEqual(HTTPRangeParser.parseContentRange("bytes */777")?.total, 777)
    }

    func testSuffixRangeAndStatusSemantics() {
        // bytes=-500（AVPlayer 读 m4a/m4b 尾部 moov）→ 解析成 (nil, 500)，必须换算为尾部 500 字节
        let suffix = HTTPRangeParser.parseRangeHeader("bytes=-500")
        XCTAssertNil(suffix.start)
        XCTAssertEqual(suffix.end, 500)
        XCTAssertEqual(
            HTTPRangeParser.resolveRange(start: suffix.start, end: suffix.end, hasRange: true, total: 10000),
            .partial(start: 9500, end: 9999)
        )

        // 无 Range 头 → 200 全量（不带 Content-Range）
        XCTAssertEqual(HTTPRangeParser.resolveRange(start: nil, end: nil, hasRange: false, total: 10000), .full)

        // 开区间 / 闭区间越界裁剪
        XCTAssertEqual(HTTPRangeParser.resolveRange(start: 100, end: nil, hasRange: true, total: 10000), .partial(start: 100, end: 9999))
        XCTAssertEqual(HTTPRangeParser.resolveRange(start: 100, end: 99999, hasRange: true, total: 10000), .partial(start: 100, end: 9999))

        // 后缀长度大于总长 → 从 0 开始
        XCTAssertEqual(HTTPRangeParser.resolveRange(start: nil, end: 20000, hasRange: true, total: 10000), .partial(start: 0, end: 9999))

        // 越界 / 倒置 / 后缀 0 → 416
        XCTAssertEqual(HTTPRangeParser.resolveRange(start: 10000, end: nil, hasRange: true, total: 10000), .unsatisfiable)
        XCTAssertEqual(HTTPRangeParser.resolveRange(start: 500, end: 100, hasRange: true, total: 10000), .unsatisfiable)
        XCTAssertEqual(HTTPRangeParser.resolveRange(start: nil, end: 0, hasRange: true, total: 10000), .unsatisfiable)

        // 语法无效的 Range 按规范忽略 → 200
        XCTAssertEqual(HTTPRangeParser.resolveRange(start: nil, end: nil, hasRange: true, total: 10000), .full)
    }

    func testProxyRequestParsing() {
        let head = "GET /s/abc123 HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-1\r\nAccept:*/*\r\n\r\n"
        let parsed = LocalCacheProxy.parseRequest(head)
        XCTAssertEqual(parsed?.method, "GET")
        XCTAssertEqual(parsed?.path, "/s/abc123")
        XCTAssertEqual(parsed?.rangeStart, 0)
        XCTAssertEqual(parsed?.rangeEnd, 1)
        XCTAssertEqual(parsed?.headers["range"], "bytes=0-1")
        XCTAssertNil(LocalCacheProxy.parseRequest("nonsense"))
    }

    func testProxyContentTypes() {
        XCTAssertEqual(LocalCacheProxy.contentType(for: "mp3"), "audio/mpeg")
        XCTAssertEqual(LocalCacheProxy.contentType(for: "M4B"), "audio/mp4")
        XCTAssertEqual(LocalCacheProxy.contentType(for: "flac"), "audio/flac")
        XCTAssertEqual(LocalCacheProxy.contentType(for: "ogg"), "audio/ogg")
    }

    // MARK: - 持久化

    func testPersistenceStoreAtomicRoundTrip() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PersistenceStore(root: root)
        let sources = [Source(id: "s1", type: .quark, name: "我的夸克")]
        XCTAssertTrue(store.save(sources, to: PersistenceStore.Name.sources))
        XCTAssertTrue(store.exists(PersistenceStore.Name.sources))
        let loaded = store.load([Source].self, from: PersistenceStore.Name.sources)
        XCTAssertEqual(loaded?.first?.id, "s1")
        XCTAssertEqual(loaded?.first?.type, .quark)
        store.remove(PersistenceStore.Name.sources)
        XCTAssertFalse(store.exists(PersistenceStore.Name.sources))
    }

    // MARK: - AppStore 业务规则（@MainActor）

    @MainActor
    func testProgressPruningAndFinish() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let persistence = PersistenceStore(root: root)
        let store = AppStore(persistence: persistence, keychain: KeychainHelper(service: "ts-test-\(UUID().uuidString)"))
        for i in 0..<420 {
            store.setProgress(srcId: "s1", itemId: "i\(i)", t: Double(i), d: 1000, title: "t\(i)", folder: "f")
        }
        XCTAssertEqual(store.pos.count, 400)
        // 同一毫秒内时间戳可能相同，选一个确实还在的键验证「听完」标记
        let key = store.pos.keys.sorted().last ?? ""
        let itemId = key.split(separator: "|").last.map(String.init) ?? ""
        store.markFinished(srcId: "s1", itemId: itemId, duration: 900)
        XCTAssertEqual(store.progress(srcId: "s1", itemId: itemId)?.finished, true)
        XCTAssertEqual(store.progress(srcId: "s1", itemId: itemId)?.t, 900)
    }

    @MainActor
    func testABConfigClampAndLookup() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-ab-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(persistence: PersistenceStore(root: root), keychain: KeychainHelper(service: "ts-test-\(UUID().uuidString)"))
        store.setAB(srcId: "s1", folder: "专辑", config: ABConfig(intro: 999, outro: -5))
        let cfg = store.abConfig(srcId: "s1", folder: "专辑")
        XCTAssertEqual(cfg.intro, 600)
        XCTAssertEqual(cfg.outro, 0)
        // 源 id 变了也能按专辑名兜底
        XCTAssertEqual(store.abConfig(srcId: "s2", folder: "专辑").intro, 600)
        // 都为 0 → 删除
        store.setAB(srcId: "s1", folder: "专辑", config: ABConfig(intro: 0, outro: 0))
        XCTAssertEqual(store.abConfig(srcId: "s1", folder: "专辑").intro, 0)
    }

    @MainActor
    func testQueueMergeKeepsItemsForSameAlbum() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-q-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(persistence: PersistenceStore(root: root), keychain: KeychainHelper(service: "ts-test-\(UUID().uuidString)"))
        let items = [MediaItem(id: "a", name: "a.mp3", dir: false, ext: "mp3"), MediaItem(id: "b", name: "b.mp3", dir: false, ext: "mp3")]
        store.saveQueue(QueueSnapshot(srcId: "s1", folder: "专辑", idx: 0, dirId: "d1", dirPath: "/专辑", items: items))
        // 新快照未带 items 且 srcId/dirId 相同 → 沿用旧 items
        store.saveQueue(QueueSnapshot(srcId: "s1", folder: "专辑", idx: 1, dirId: "d1", dirPath: "/专辑", items: []))
        XCTAssertEqual(store.queue?.items.count, 2)
        XCTAssertEqual(store.queue?.idx, 1)
        // dirId 改变 → 不沿用
        store.saveQueue(QueueSnapshot(srcId: "s1", folder: "别的", idx: 0, dirId: "d2", dirPath: "/别的", items: []))
        XCTAssertEqual(store.queue?.items.count, 0)
    }

    @MainActor
    func testFolderCoverPriorityAndMetaCleanup() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-meta-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(persistence: PersistenceStore(root: root), keychain: KeychainHelper(service: "ts-test-\(UUID().uuidString)"))
        store.addSource(Source(id: "s1", type: .webdav, name: "我的 WebDAV"))
        store.setFolderCover(srcId: "s1", srcName: "我的 WebDAV", dirId: "d1", dirName: "专辑", dirPath: "专辑", coverURL: "http://x/cover.jpg")
        XCTAssertEqual(store.albumMeta(srcId: "s1", folderId: "d1")?.coverFrom, "folder")
        // 已由目录图设置 → 不覆盖
        store.setFolderCover(srcId: "s1", srcName: "我的 WebDAV", dirId: "d1", dirName: "专辑", dirPath: "专辑", coverURL: "http://x/other.jpg")
        XCTAssertEqual(store.albumMeta(srcId: "s1", folderId: "d1")?.cover, "http://x/cover.jpg")
        // 删除来源连带清刮削记录
        store.removeSource(id: "s1")
        XCTAssertNil(store.albumMeta(srcId: "s1", folderId: "d1"))
    }

    @MainActor
    func testBackupExportImportRedactsSecretsWhenAsked() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-bak-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(persistence: PersistenceStore(root: root), keychain: KeychainHelper(service: "ts-test-\(UUID().uuidString)"))
        var src = Source(id: "s1", type: .quark, name: "夸克")
        src.cookie = "secret-cookie"
        store.addSource(src)
        store.setProgress(srcId: "s1", itemId: "i1", t: 30, d: 100, title: "t", folder: "f")
        let backup = BackupManager(store: store)

        let redacted = try backup.encode(includeSecrets: false)
        let redactedPayload = try backup.decode(redacted)
        XCTAssertNil(redactedPayload.sources.first?.cookie)
        XCTAssertFalse(redactedPayload.includeSecrets)

        let full = try backup.encode(includeSecrets: true)
        let fullPayload = try backup.decode(full)
        XCTAssertEqual(fullPayload.sources.first?.cookie, "secret-cookie")
        XCTAssertEqual(fullPayload.pos["s1|i1"]?.t, 30)

        let summary = try backup.importData(full, mode: .merge)
        XCTAssertEqual(summary.progressEntries, 1)
        XCTAssertEqual(store.progress(srcId: "s1", itemId: "i1")?.t, 30)

        let bad = Data("{\"format\":\"other\",\"schema\":1}".utf8)
        XCTAssertThrowsError(try backup.decode(bad))
    }

    // MARK: - 百度百科解析

    func testBaikeAuthorFromStringArrayValue() {
        let json = """
        {"title":"活着","abstract":"小说","image":"//img.example/c.jpg",
         "card":[{"name":"作者","value":["余华"]},{"name":"出版社","value":["作家出版社"]}]}
        """
        let parsed = BaikeScraper.parse(Data(json.utf8))
        XCTAssertEqual(parsed?.title, "活着")
        XCTAssertEqual(parsed?.author, "余华")
        XCTAssertEqual(parsed?.cover, "https://img.example/c.jpg")

        // 兼容对象数组旧格式
        let legacy = """
        {"title":"白鹿原","card":[{"name":"原著","value":[{"text":"陈忠实"}]}]}
        """
        XCTAssertEqual(BaikeScraper.parse(Data(legacy.utf8))?.author, "陈忠实")
    }

    // MARK: - 重听清除 finished / 备份替换清空队列

    @MainActor
    func testProgressClearsFinishedOnReplayAndBackupNilQueueRemovesQueue() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-relisten-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let persistence = PersistenceStore(root: root)
        let store = AppStore(persistence: persistence, keychain: KeychainHelper(service: "ts-test-\(UUID().uuidString)"))
        store.setProgress(srcId: "s1", itemId: "i1", t: 100, d: 1000, title: "t", folder: "f")
        store.markFinished(srcId: "s1", itemId: "i1", duration: 1000)
        XCTAssertEqual(store.progress(srcId: "s1", itemId: "i1")?.finished, true)
        // 重听中途写入常规进度必须清掉 finished，否则暂停后永远不能续听
        store.setProgress(srcId: "s1", itemId: "i1", t: 60, d: 1000)
        XCTAssertEqual(store.progress(srcId: "s1", itemId: "i1")?.finished, false)
        XCTAssertEqual(store.progress(srcId: "s1", itemId: "i1")?.t, 60)

        let items = [MediaItem(id: "i1", name: "i1.mp3", dir: false, ext: "mp3")]
        store.saveQueue(QueueSnapshot(srcId: "s1", folder: "f", idx: 0, dirId: "d", dirPath: "/f", items: items))
        XCTAssertTrue(persistence.exists(PersistenceStore.Name.queue))
        var payload = store.makeBackupPayload(includeSecrets: false)
        payload.queue = nil
        store.applyBackup(payload, mode: .replace)
        XCTAssertNil(store.queue)
        XCTAssertFalse(persistence.exists(PersistenceStore.Name.queue))
    }

    // MARK: - 诊断日志环形上限

    func testDiagnosticLogRingLimit() {
        let log = DiagnosticLog()
        for i in 0..<300 { log.append("line-\(i)") }
        XCTAssertEqual(log.count, 250)
        XCTAssertTrue(log.dump().contains("line-299"))
        XCTAssertFalse(log.dump().split(separator: "\n").contains { $0.hasSuffix("line-0") })
    }
}
